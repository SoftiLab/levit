import 'dart:async';

import 'package:levit_dart/levit_dart.dart';
import 'package:levit_dart/tasks.dart';
import 'package:levit_dart/utilities.dart';
import 'package:test/test.dart';

import 'task_group_acceptance_test.dart' show ReactiveTaskOwner;

class _FailProducerRelease extends LevitReactiveMiddleware {
  @override
  LevitReactiveOnDispose get onDispose => (next, source) => () {
        next();
        if (source is LxFuture) throw StateError('producer close');
      };
}

class _PlainQueryController extends LevitController {
  late final items = lxAsyncMap<String, String>(
    (key, _) async => 'plain:$key',
    name: 'plainItems',
  );
}

class _TaskQueryController extends LevitController with LevitTasksMixin {
  final started = Completer<void>();
  final release = Completer<void>();
  bool sawCancelled = false;

  late final items = lxAsyncMap<String, String>(
    (key, ctx) async {
      if (!started.isCompleted) started.complete();
      await Future.any([release.future, ctx.cancelled]);
      sawCancelled = ctx.isCancelled;
      ctx.throwIfCancelled();
      return 'task:$key';
    },
    name: 'taskItems',
  );
}

class _OwnedMapController extends LevitController {
  late final LevitAsyncMap<String, int> map;

  @override
  void onInit() {
    super.onInit();
    map = own(LevitAsyncMap<String, int>((key, _) => key.length, name: 'docs'));
  }
}

class _ThrowingDisposeMiddleware extends LevitReactiveMiddleware {
  bool shouldThrow = false;

  @override
  LevitReactiveOnDispose? get onDispose => (next, reactive) {
        return () {
          next();
          if (shouldThrow) {
            throw StateError('dispose-middleware-failure');
          }
        };
      };
}

const _private = LevitTaskMetadata(sensitive: true);

class _Owner extends LevitController with LevitTasksMixin {}

void main() {
  group('async map', () {
    test(
      'stream reports retained waiting, replacement error, recovery and closure',
      () async {
        var fail = false;
        final m = LevitAsyncMap<int, int?>(
          (_, __) => null,
          cachePolicy: (_) {
            if (fail) throw StateError('admission');
            return null;
          },
        );
        await m.fetch(1);
        final view = m.entry(1);
        expect(view.id, greaterThanOrEqualTo(0));
        final seen = <LxStatus<int?>>[];
        final sub = view.stream.listen(seen.add);
        fail = true;
        await expectLater(m.refresh(1), throwsStateError);
        await Future<void>.delayed(Duration.zero);
        expect(seen.whereType<LxWaiting<int?>>().first.hasLastValue, true);
        expect(seen.last, isA<LxError<int?>>());
        fail = false;
        await m.refresh(1);
        await sub.cancel();
        expect(view.isActive, false);
        await m.close();
        expect(await view.stream.isEmpty, true);
      },
    );
    test(
      'drain during failed producer retirement reports the failure after cleanup',
      () async {
        final map = LevitAsyncMap<int, int>((key, _) => key, name: 'test');
        await map.fetch(1);
        final hook = _FailProducerRelease();
        Levit.addStateMiddleware(hook);
        try {
          final checking = expectLater(
            map.refresh(1),
            throwsA(isA<LxCleanupException>()),
          );
          final draining = expectLater(
            map.drain(),
            throwsA(isA<LevitDisposalException>()),
          );
          await checking;
          await draining;
        } finally {
          Levit.removeStateMiddleware(hook);
          await map.close();
        }
      },
    );
    test(
      'explicit eviction drains pending refresh and closes the old view',
      () async {
        final release = Completer<void>(), started = Completer<void>();
        var generation = 0;
        final m = LevitAsyncMap<int, int>((k, context) async {
          if (++generation == 1) {
            started.complete();
            try {
              await context.cancelled;
            } finally {
              await release.future;
            }
          }
          return k;
        });
        final check = expectLater(
          m.refresh(1),
          throwsA(isA<LevitTaskCancelledException>()),
        );
        final old = m.peek(1);
        await started.future;
        var finished = false;
        final retiring = m.evict(1).then((_) => finished = true);
        expect(old?.isClosed, isTrue);
        expect(m.peek(1), isNull);
        expect(await m.fetch(1), 1);
        expect(finished, false);
        release.complete();
        await check;
        await retiring;
        expect(() => old?.value, throwsStateError);
        await m.close();
      },
    );
    test(
      'initial admission failure reaches caller and entry, then later fetch retries',
      () async {
        var plans = 0;
        final m = LevitAsyncMap<int, int>(
          (k, _) => k,
          cachePolicy: (_) {
            if (++plans == 1) throw StateError('cache configuration');
            return null;
          },
        );
        await expectLater(m.fetch(4), throwsStateError);
        expect(m[4], isA<LxError<int>>());
        expect(plans, 1);
        expect(await m.fetch(4), 4);
        await m.close();
      },
    );

    test('reads and refreshes deduplicate; fetch respects freshness', () async {
      var now = DateTime(2026);
      var calls = 0;
      final results = <Completer<int>>[];
      final query = LevitAsyncMap<String, int>((key, context) {
        calls++;
        final pending = Completer<int>();
        results.add(pending);
        return pending.future;
      }, now: () => now);
      final handle = query.entry('search');
      expect(identical(handle, query.entry('search')), isTrue);
      final first = query.fetch('search');
      final refresh = query.refresh('search');
      expect(identical(refresh, query.refresh('search')), isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(calls, 1);
      results.single.complete(10);
      expect(await first, 10);
      await refresh;
      expect(await query.fetch('search'), 10);
      expect(calls, 1);
      now = now.add(const Duration(minutes: 1));
      final stale = query.fetch('search');
      await Future<void>.delayed(Duration.zero);
      expect(calls, 2);
      expect(handle.value, isA<LxWaiting<int>>());
      expect(handle.value.lastValue, 10);
      results.last.complete(20);
      expect(await stale, 20);
      expect(identical(query.entry('search'), handle), isTrue);
      await query.dispose();
    });

    test(
      'nullable retained data reaches waiting and error then recovers',
      () async {
        var calls = 0;
        final next = Completer<String?>();
        final query = LevitAsyncMap<String, String?>((key, context) {
          calls++;
          if (calls == 1) return null;
          if (calls == 2) return next.future;
          return 'recovered';
        });
        final handle = query.entry('q');
        expect(await query.fetch('q'), isNull);
        final observed = <LxStatus<String?>>[];
        void listener() => observed.add(handle.value);
        handle.addListener(listener);
        final refreshing = query.refresh('q');
        await Future<void>.delayed(Duration.zero);
        expect(handle.value, isA<LxWaiting<String?>>());
        expect(handle.value.hasLastValue, isTrue);
        expect(handle.value.lastValue, isNull);
        final failure = expectLater(refreshing, throwsStateError);
        next.completeError(StateError('offline'));
        await failure;
        expect(handle.value, isA<LxError<String?>>());
        expect(handle.value.hasLastValue, isTrue);
        expect(handle.value.lastValue, isNull);
        await query.refresh('q');
        expect(handle.value.lastValue, 'recovered');
        expect(observed.whereType<LxWaiting<String?>>(), isNotEmpty);
        handle.removeListener(listener);
        await query.dispose();
      },
    );

    test('retry uses task policy and publishes one successful result',
        () async {
      var tries = 0;
      final query = LevitAsyncMap<int, int>(
        (key, _) {
          if (++tries < 3) throw const FormatException('transient');
          return key * 2;
        },
        retryPolicy: LevitRetryPolicy(
          shouldRetry: (error, _) => error is FormatException,
          maxRetries: 2,
          initialDelay: Duration.zero,
          maxDelay: Duration.zero,
          jitter: 0,
        ),
      );
      expect(await query.fetch(4), 8);
      expect(tries, 3);
      await query.dispose();
    });

    test('closure cancels then drains the producer finally', () async {
      final started = Completer<void>();
      final release = Completer<void>();
      var finallyDone = false;
      final query = LevitAsyncMap<int, int>((key, context) async {
        started.complete();
        try {
          await context.cancelled;
          return 42;
        } finally {
          await release.future;
          finallyDone = true;
        }
      });
      final handle = query.entry(1);
      await started.future;
      final fetch = expectLater(
        query.fetch(1),
        throwsA(
          anyOf(
              isA<LevitTaskCancelledException>(), isA<LxCancelledException>()),
        ),
      );
      var closed = false;
      final cleanup = query.dispose().then((_) => closed = true);
      await Future<void>.delayed(Duration.zero);
      expect(closed, isFalse);
      expect(finallyDone, isFalse);
      release.complete();
      await cleanup;
      await fetch;
      expect(finallyDone, isTrue);
      expect(handle.isClosed, isTrue);
    });

    test(
      'borrowed engine stays open and query cleanup failures propagate',
      () async {
        final engine = LevitTaskEngine(maxConcurrent: 2);
        final start = Completer<void>();
        final query = LevitAsyncMap<int, int>((key, context) async {
          start.complete();
          try {
            await context.cancelled;
            return 1;
          } finally {
            // Intentionally throws in finally to verify cleanup error propagation.
            // ignore: throw_in_finally
            throw StateError('failed cleanup');
          }
        }, engine: engine);
        query.entry(1);
        await start.future;
        await expectLater(
          query.dispose(),
          throwsA(isA<LevitDisposalException>()),
        );
        expect(await engine.schedule((_) => 2), 2);
        await expectLater(
          engine.dispose(),
          throwsA(isA<LevitDisposalException>()),
        );
      },
    );

    test(
      'LRU cancels inactive requests and active handles stay pinned',
      () async {
        final engine = LevitTaskEngine(maxConcurrent: 4);
        final cancelled = <int>[];
        final query = LevitAsyncMap<int, int>(
          (key, context) async {
            await context.cancelled;
            cancelled.add(key);
            return key;
          },
          engine: engine,
          maxInactiveEntries: 1,
        );
        final pinned = query.entry(1);
        void listener() {}
        pinned.addListener(listener);
        final evicted = query.entry(2);
        query.entry(3);
        await Future<void>.delayed(Duration.zero);
        expect(query.length, 2);
        expect(evicted.isClosed, isTrue);
        expect(pinned.isClosed, isFalse);
        expect(() => query.evict(1), throwsStateError);
        pinned.removeListener(listener);
        await query.dispose();
        expect(cancelled, contains(1));
        await engine.dispose();
      },
    );

    test('query task cannot close or refresh its own map', () async {
      final gate = Completer<void>();
      late LevitAsyncMap<int, int> query;
      query = LevitAsyncMap((key, context) async {
        await gate.future;
        expect(() => query.dispose(), throwsStateError);
        expect(() => query.refresh(key), throwsStateError);
        return 1;
      });
      final result = query.fetch(1);
      gate.complete();
      expect(await result, 1);
      await query.dispose();
    });
  });

  group('async map cleanup acceptance', () {
    test(
      'query refresh creates missing entries and invalidation respects observers',
      () async {
        var generation = 0;
        final query = LevitAsyncMap<int, int>((_, __) => ++generation);
        expect(query.peek(1), isNull);
        await query.refresh(1);
        final handle =
            query.peek(1) ?? fail('Expected refresh to create entry 1');
        expect(query.keys, [1]);
        expect(await query.invalidate(2), isFalse);
        void listener() {}
        handle.addListener(listener);
        expect(await query.invalidate(1), isTrue);
        expect(handle.value.lastValue, 2);
        handle.removeListener(listener);
        expect(await query.invalidate(1), isTrue);
        expect(handle.isClosed, isTrue);
        await query.dispose();
        expect(query.isClosing, isTrue);
        expect(query.isDisposed, isTrue);
        await expectLater(query.invalidate(1), throwsStateError);
      },
    );

    test('query resource rejects disposal from its task', () async {
      final gate = Completer<void>();
      late LevitAsyncMap<int, int> query;
      query = LevitAsyncMap((key, _) async {
        await gate.future;
        expect(() => query.evict(key), throwsStateError);
        return key;
      });
      final result = query.fetch(3);
      gate.complete();
      expect(await result, 3);
      await query.drain();
      await query.dispose();
    });

    test(
      'owned query engine drains failing finally blocks and reports cleanup',
      () async {
        final started = Completer<void>();
        final release = Completer<void>();
        final failure = StateError('query finally');
        final query = LevitAsyncMap<int, int>((_, context) async {
          started.complete();
          try {
            await context.cancelled;
            return 1;
          } finally {
            await release.future;
            // Intentionally throws in finally to verify disposal error propagation.
            // ignore: throw_in_finally
            throw failure;
          }
        });
        final refresh = query.refresh(1);
        final checkedRefresh = expectLater(
          refresh,
          throwsA(isA<LevitTaskCancelledException>()),
        );
        await started.future;
        var closed = false;
        final closing = query.dispose();
        final checkedClose = expectLater(
          closing,
          throwsA(isA<LevitDisposalException>()),
        );
        unawaited(
          closing.then<void>(
            (_) => closed = true,
            onError: (Object _) {
              closed = true;
            },
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(closed, isFalse);
        release.complete();
        await checkedRefresh;
        await checkedClose;
        expect(query.isDisposed, isTrue);
      },
    );

    test(
      'query drain waits for refresh settlement without closing borrowed engine',
      () async {
        final engine = LevitTaskEngine(maxConcurrent: 1);
        final gate = Completer<int>();
        final query = LevitAsyncMap<int, int>(
          (_, __) => gate.future,
          engine: engine,
        );
        final refreshing = query.refresh(1);
        var drained = false;
        final draining = query.drain().then((_) => drained = true);
        await Future<void>.delayed(Duration.zero);
        expect(drained, isFalse);
        gate.complete(9);
        await draining;
        await refreshing;
        expect(query.entry(1).value.lastValue, 9);
        await query.dispose();
        expect(await engine.schedule((_) => 10), 10);
        await engine.dispose();
      },
    );

    test(
      'typed task selectors retain a successful null while waiting and failing',
      () async {
        final owner = ReactiveTaskOwner();
        final error = StateError('later failure');
        for (final status in <LxStatus<Object?>>[
          LxWaiting<Object?>.retained(null),
          LxError<Object?>.retained(error, null),
        ]) {
          owner.tasks['nullable'] = LevitTaskDetails(status: status);
          final selected = owner.taskStatus<String?>('nullable');
          expect(selected.hasLastValue, isTrue);
          expect(selected.lastValue, isNull);
          if (status is LxError) {
            expect((selected as LxError).error, same(error));
          }
        }
        await owner.onClose();
      },
    );
  });

  group('async map owner shorthand', () {
    group('lxAsyncMap owner shorthands', () {
      test('creates an owned LevitAsyncMap on a plain controller', () async {
        final scope = Levit.createScope('plain-async-map');
        final controller = scope.put(_PlainQueryController.new);

        expect(await controller.items.fetch('a'), 'plain:a');
        expect(controller.items.name, 'plainItems');

        await scope.dispose();
        expect(() => controller.items.fetch('b'), throwsStateError);
      });

      test(
        'shares taskEngine automatically on LevitTasksMixin controllers',
        () async {
          final scope = Levit.createScope('task-async-map');
          final controller = scope.put(_TaskQueryController.new);

          final pending = controller.items.fetch('a');
          pending.ignore();
          await controller.started.future;
          expect(controller.taskEngine.runningCount, 1);

          await scope.dispose();
          expect(controller.sawCancelled, isTrue);
        },
      );

      test('creates an owned LevitAsyncMap via LevitRef', () async {
        final store = LevitStore(
          (ref) => ref.lxAsyncMap<int, String>(
            (id, _) async => 'item:$id',
            name: 'storeItems',
          ),
        );
        final scope = Levit.createScope('store-async-map');
        final map = store.findIn(scope);

        expect(await map.fetch(3), 'item:3');
        expect(map.name, 'storeItems');

        await scope.dispose();
        expect(() => map.fetch(4), throwsStateError);
      });
    });
  });

  group('async map ownership and error aggregation', () {
    group(
      'LevitAsyncMap ownership propagation and retirement error aggregation',
      () {
        test(
          'propagates ownerId from controller-owned map to created entry state',
          () async {
            Levit.enableAutoLinking();
            final scope = Levit.createScope('owned_async_map');
            final controller = scope.put(() => _OwnedMapController());

            final value = await controller.map.fetch('abc');
            expect(value, 3);

            await scope.dispose();
            expect(controller.map.isDisposed, isTrue);
          },
        );

        test(
          'aggregates in-flight refresh drain failures and state disposal failures on evict',
          () async {
            final map = LevitAsyncMap<String, int>((key, ctx) async => 42);

            // Complete initial load so refresh replaces the completed producer.
            expect(await map.fetch('k'), 42);
            final initialEntry = map.peek('k');

            final middleware = _ThrowingDisposeMiddleware();
            const token = 'async-map-dispose-mw';
            Levit.addStateMiddleware(middleware, token: token);
            addTearDown(() => Levit.removeStateMiddlewareByToken(token));

            middleware.shouldThrow = true;
            final refreshing = map.refresh('k');
            refreshing.ignore();
            final evicting = map.evict('k');

            await expectLater(evicting, throwsA(isA<LxCleanupException>()));
            middleware.shouldThrow = false;

            expect(initialEntry?.isClosed, isTrue);
            await expectLater(
              map.close(),
              throwsA(isA<LevitDisposalException>()),
            );
          },
        );
      },
    );
  });

  group('async map retention', () {
    test(
      'invalidation refreshes active entries and evicts inactive handles',
      () async {
        var builds = 0;
        final family = LevitAsyncMap<int, int>((_, __) => ++builds);
        final active = family.entry(1);
        void listener() {}
        active.addListener(listener);
        final inactive = family.entry(2);
        expect(() => family.evict(1), throwsStateError);
        await Future.wait([family.fetch(1), family.fetch(2)]);
        expect(await family.invalidate(1), isTrue);
        expect(active.value.lastValue, 3);
        expect(await family.invalidate(2), isTrue);
        expect(inactive.isClosed, isTrue);
        expect(family.containsKey(2), isFalse);
        expect(await family.invalidate(99), isFalse);
        active.removeListener(listener);
        await family.close();
      },
    );

    test(
      'LRU bounds inactive entries while active entries stay pinned',
      () async {
        final family = LevitAsyncMap<int, int>(
          (key, _) => key,
          maxInactiveEntries: 2,
        );
        final pinned = family.entry(-1);
        pinned.addListener(() {});
        final oldest = family.entry(1);
        final second = family.entry(2);
        family.entry(1); // Touch makes key 2 least recently used.
        family.entry(3);
        expect(second.isClosed, isTrue);
        expect(oldest.isClosed, isFalse);
        expect(pinned.isClosed, isFalse);
        expect(family.length, 3);
        await family.close();
      },
    );

    test(
      'inactive grace eviction closes handles without evicting a newly active entry',
      () async {
        final family = LevitAsyncMap<int, int>(
          (key, _) => key,
          gracePeriod: Duration.zero,
        );
        final inactive = family.entry(1);
        final active = family.entry(2);
        void listener() {}
        active.addListener(listener);
        await Future<void>.delayed(Duration.zero);
        expect(inactive.isClosed, isTrue);
        expect(active.isClosed, isFalse);
        active.removeListener(listener);
        await Future<void>.delayed(Duration.zero);
        expect(active.isClosed, isTrue);
        await family.close();
      },
    );

    test(
      'zero grace protects an admitted fetch until the caller receives data',
      () async {
        final started = Completer<void>();
        final finish = Completer<int>();
        final map = LevitAsyncMap<int, int>((_, __) {
          started.complete();
          return finish.future;
        }, gracePeriod: Duration.zero);
        final fetch = map.fetch(1);
        await started.future;
        await Future<void>.delayed(Duration.zero);
        expect(map.peek(1), isNotNull);
        finish.complete(5);
        expect(await fetch, 5);
        await Future<void>.delayed(Duration.zero);
        expect(map.peek(1), isNull);
        await map.close();
      },
    );
    test(
      'retention configuration, key privacy, noncreating lookups and invalidateAll',
      () async {
        expect(
          () => LevitAsyncMap<int, int>((k, _) => k, maxInactiveEntries: 0),
          throwsRangeError,
        );
        expect(
          () => LevitAsyncMap<int, int>(
            (k, _) => k,
            gracePeriod: const Duration(seconds: -1),
          ),
          throwsArgumentError,
        );
        final map = LevitAsyncMap<int, int>(
          (k, _) => k,
          name: 'numbers',
          debugKey: (_) => throw StateError('private'),
        );
        await map.refresh(1);
        final entry = map.entry(1);
        expect(map.peek(2), isNull);
        expect(map.keys, [1]);
        expect(await map.evict(2), false);
        await map.invalidateAll();
        expect(entry.isClosed, true);
        expect(() => entry.addListener(() {}), throwsStateError);
        expect(() => entry.value, throwsStateError);
        await map.close();
      },
    );

    test(
      'shared grace timer retires multiple due inactive entries and entry reports isReplacing during refresh',
      () async {
        var calls = 0;
        final map = LevitAsyncMap<int, int>((key, _) async {
          if (key == 10) {
            calls++;
            return calls * 10;
          }
          return key;
        }, gracePeriod: Duration.zero);

        final inactiveA = map.entry(1);
        final inactiveB = map.entry(2);
        await Future<void>.delayed(Duration.zero);
        expect(inactiveA.isClosed, isTrue);
        expect(inactiveB.isClosed, isTrue);

        final replacingEntry = map.entry(10);
        var sawReplacing = false;
        void listener() {
          if (replacingEntry.isReplacing) sawReplacing = true;
        }

        replacingEntry.addListener(listener);
        expect(await map.fetch(10), 10);

        await map.refresh(10);
        expect(sawReplacing, isTrue);
        expect(replacingEntry.isReplacing, isFalse);
        expect(replacingEntry.value.lastValue, 20);

        replacingEntry.removeListener(listener);
        await map.close();
      },
    );
  });

  group('async map task metadata', () {
    late List<Map<String, Object?>> events;

    setUp(() {
      events = [];
      LevitTaskTelemetry.attach(
        emit: ({required namespace, required name, required attributes}) =>
            events.add(attributes),
      );
    });
    tearDown(LevitTaskTelemetry.detach);

    /// Transitions this test's map emitted, in order.
    List<String?> transitions() =>
        [for (final e in events) e['transition'] as String?];

    void expectAllSensitive() {
      expect(events, isNotEmpty);
      for (final event in events) {
        expect(event['taskSensitive'], isTrue, reason: '$event');
      }
    }

    group('LevitAsyncMap metadata', () {
      test('marks the initial fetch and a refresh as sensitive', () async {
        final map = LevitAsyncMap<String, int>(
          (key, _) => key.length,
          metadata: _private,
        );
        addTearDown(map.dispose);

        expect(await map.fetch('private-key'), 11);
        expectAllSensitive();
        events.clear();

        await map.refresh('private-key');
        expectAllSensitive();
      });

      test('marks every retry attempt as sensitive', () async {
        var tries = 0;
        final map = LevitAsyncMap<int, int>(
          (key, _) {
            if (++tries < 3) throw const FormatException('transient');
            return key;
          },
          metadata: _private,
          retryPolicy: LevitRetryPolicy(
            shouldRetry: (error, _) => error is FormatException,
            maxRetries: 2,
            initialDelay: Duration.zero,
            maxDelay: Duration.zero,
            jitter: 0,
          ),
        );
        addTearDown(map.dispose);

        expect(await map.fetch(4), 4);
        expect(tries, 3);
        expect(events.map((e) => e['attempt']).toSet(), containsAll([0, 1, 2]));
        expectAllSensitive();
      });

      test('marks a load cancelled by closing the map as sensitive', () async {
        final started = Completer<void>();
        final map = LevitAsyncMap<int, int>(
          (key, ctx) async {
            started.complete();
            await ctx.cancelled;
            ctx.throwIfCancelled();
            return key;
          },
          metadata: _private,
        );
        final load = map.fetch(1).then<Object?>((v) => v, onError: (Object e) {
          return e;
        });
        await started.future;
        await map.dispose();
        expect(await load, isA<LevitTaskCancelledException>());
        // The terminal event for the abandoned load is also marked.
        expect(transitions(), ['queued', 'started', 'skipped']);
        expectAllSensitive();
      });

      test('uses opaque identifiers and keeps raw keys out of telemetry',
          () async {
        final engine =
            LevitTaskEngine(maxConcurrent: 1, ownerPath: 'staff-owner');
        final map = LevitAsyncMap<String, int>(
          (key, _) => key.length,
          engine: engine,
          name: 'admissions',
          metadata: _private,
        );
        addTearDown(engine.dispose);
        addTearDown(map.dispose);

        await map.fetch('student-42');
        expectAllSensitive();
        for (final event in events) {
          expect(event['ownerPath'], isNot('staff-owner'));
          for (final value in event.values) {
            expect('$value', isNot(contains('student-42')));
          }
        }
      });

      test('leaves telemetry unchanged when metadata is omitted', () async {
        final map = LevitAsyncMap<int, int>((key, _) => key);
        addTearDown(map.dispose);

        await map.fetch(1);
        expect(events, isNotEmpty);
        expect(events.any((e) => e.containsKey('taskSensitive')), isFalse);
      });

      test('controller and ref helpers forward metadata', () async {
        final scope = LevitScope.root('metadata-test');
        addTearDown(scope.dispose);
        final owner = scope.put<_Owner>(_Owner.new);
        final viaController = owner.lxAsyncMap<int, int>(
          (key, _) => key,
          metadata: _private,
        );
        expect(viaController.metadata, same(_private));
        await viaController.fetch(1);
        expectAllSensitive();

        final store = LevitStore<LevitAsyncMap<int, int>>(
          (ref) =>
              ref.lxAsyncMap<int, int>((key, _) => key, metadata: _private),
        );
        final viaRef = scope.run(() => store.find());
        expect(viaRef.metadata, same(_private));
      });
    });
  });
}
