import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:levit_dart/levit_dart.dart';
import 'package:levit_dart/tasks.dart';
import 'package:test/test.dart';

class _Search extends LevitController with LevitTasksMixin {}

int _depth(Zone zone) {
  var depth = 0;
  for (Zone? current = zone; current != null; current = current.parent) {
    depth++;
  }
  return depth;
}

class _Cache implements LevitTaskCacheProvider {
  final writing = Completer<void>();
  final release = Completer<void>();
  final values = <String, Map<String, dynamic>>{};
  @override
  Future<Map<String, dynamic>?> read(String key) async => values[key];
  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }

  @override
  Future<void> write(String key, Map<String, dynamic> data) async {
    if (!writing.isCompleted) {
      writing.complete();
      await release.future;
    }
    values[key] = data;
  }
}

class _Plain extends LevitController with LevitTasksMixin {
  _Plain([this.onTaskError]);
  @override
  final void Function(Object, StackTrace)? onTaskError;
}

class _Reactive extends LevitController with LevitTasksMixin {}

Never _fail(LevitTaskContext _) => throw StateError('failed');

Future<List<Object>> _uncaught(Future<void> Function() body) async {
  final errors = <Object>[];
  final done = Completer<void>();
  runZonedGuarded(() async {
    await body();
    await Future<void>.delayed(const Duration(milliseconds: 5));
    done.complete();
  }, (error, _) => errors.add(error));
  await done.future;
  return errors;
}

void main() {
  test('cancelling a queued sibling preserves promotion and join order',
      () async {
    final engine = LevitTaskEngine(maxConcurrent: 2);
    final release = Completer<int>();
    final started = Completer<void>();
    final order = <int>[];
    final first = engine.schedule<int>((_) {
      started.complete();
      return release.future;
    }, id: 'write');
    await started.future;

    LevitTaskExecution<int> enqueue(int value) => engine.submit<int>((_) {
          order.add(value);
          return value;
        }, id: 'write', conflictPolicy: LevitTaskPolicy.enqueue);
    final second = enqueue(2);
    final third = enqueue(3);
    final last = enqueue(4);
    final joined = engine.schedule<int>((_) => fail('must join the tail'),
        id: 'write', conflictPolicy: LevitTaskPolicy.join);
    third.cancel();
    expect(await third.outcome, isA<LevitTaskCancelled<int>>());
    expect(order, isEmpty);
    expect(engine.pendingCount, 2);

    release.complete(1);
    expect(await Future.wait([first, second.result, last.result, joined]),
        [1, 2, 4, 4]);
    expect(order, [2, 4]);
    expect(await engine.schedule((_) => 5, id: 'write'), 5);
    await engine.dispose();
  });

  test('restart preserves same-key work admitted by a cancellation callback',
      () async {
    final engine = LevitTaskEngine(maxConcurrent: 1);
    final release = Completer<void>();
    final blocker = engine.schedule<void>((_) => release.future);
    final order = <String>[];
    late Future<void> callback;
    final queued = engine.submit<void>(
      (_) => fail('superseded work must stay cancelled'),
      id: 'save',
      onCancel: () {
        callback =
            engine.schedule<void>((_) => order.add('callback'), id: 'save');
      },
    );
    final replacement = engine.schedule<void>(
      (_) => order.add('replacement'),
      id: 'save',
      conflictPolicy: LevitTaskPolicy.restart,
    );
    expect(await queued.outcome, isA<LevitTaskSuperseded<void>>());
    release.complete();
    await Future.wait([blocker, callback, replacement]);
    expect(order, ['callback', 'replacement']);
    await engine.dispose();
  });

  group('cancelled task slot release', () {
    /// Fills every slot of [engine] with running work that ignores cancellation.
    List<Completer<void>> occupy(FakeAsync clock, LevitTaskEngine engine) {
      final gates = [
        for (var i = 0; i < engine.maxConcurrent; i++) Completer<void>(),
      ];
      for (final (i, gate) in gates.indexed) {
        engine.schedule<void>((_) => gate.future, id: 'work-$i').ignore();
      }
      clock.flushMicrotasks();
      return gates;
    }

    group('Cancelled work that does not stop', () {
      test('lets the newest search start after superseded ones hang', () {
        fakeAsync((clock) {
          final controller = _Search()..onInit();
          controller.taskEngine.cancellationGrace = const Duration(seconds: 1);
          for (var i = 0; i < 8; i++) {
            controller
                .runLatestOrNull('search', (_) => Completer<int>().future)
                .ignore();
            clock.flushMicrotasks();
          }
          int? result;
          controller.runLatest('search', (_) async => 42).then((value) {
            result = value;
          });

          clock.elapse(const Duration(milliseconds: 999));
          expect(result, isNull);
          clock.elapse(const Duration(milliseconds: 1));
          expect(result, 42);
        });
      });

      test('releases its slot when it is cancelled while others wait', () {
        fakeAsync((clock) {
          final engine = LevitTaskEngine(
              maxConcurrent: 2, cancellationGrace: const Duration(seconds: 1));
          occupy(clock, engine);
          var started = 0;
          for (var i = 0; i < 2; i++) {
            engine.schedule<void>((_) => started++);
          }
          clock.elapse(const Duration(minutes: 1));
          expect(started, 0);

          engine.cancel('work-0');
          clock.elapse(const Duration(seconds: 1));

          expect(started, 2);
          expect(engine.runningCount, 2);
        });
      });

      test('keeps its slot while nothing waits, without a timer', () {
        fakeAsync((clock) {
          final engine = LevitTaskEngine(
              maxConcurrent: 1, cancellationGrace: const Duration(seconds: 1));
          occupy(clock, engine);
          engine.cancelAll();
          clock.flushMicrotasks();

          expect(clock.pendingTimers, isEmpty);
        });
      });

      test('ends without affecting the work that took its slot', () {
        fakeAsync((clock) {
          final engine = LevitTaskEngine(
              maxConcurrent: 1, cancellationGrace: const Duration(seconds: 1));
          final old = occupy(clock, engine).single;
          engine.cancel('work-0');
          final gate = Completer<void>();
          engine.schedule<void>((_) => gate.future);
          clock.elapse(const Duration(seconds: 1));
          expect(engine.runningCount, 2);

          old.complete();
          clock.flushMicrotasks();
          expect(engine.runningCount, 1);

          var started = false;
          engine.schedule<void>((_) => started = true);
          clock.elapse(const Duration(minutes: 1));
          expect(started, isFalse, reason: 'the only slot is in use');

          gate.complete();
          clock.flushMicrotasks();
          expect(started, isTrue);
        });
      });

      test('that stops in time never overlaps its replacement', () {
        fakeAsync((clock) {
          final engine = LevitTaskEngine(
              maxConcurrent: 1, cancellationGrace: const Duration(seconds: 1));
          final old = occupy(clock, engine).single;
          final events = <String>[];
          old.future.then((_) => events.add('old ended'));
          engine.schedule<void>(
            (_) => events.add('new started'),
            id: 'work-0',
            conflictPolicy: LevitTaskPolicy.restart,
          );

          clock.elapse(const Duration(milliseconds: 900));
          old.complete();
          clock.flushMicrotasks();

          expect(events, ['old ended', 'new started']);
          clock.elapse(const Duration(seconds: 1));
          expect(clock.pendingTimers, isEmpty);
        });
      });

      test('holds the slot by default until a grace period is configured', () {
        fakeAsync((clock) {
          final engine = LevitTaskEngine(maxConcurrent: 1);
          occupy(clock, engine);
          engine.cancelAll();
          var started = false;
          engine.schedule<void>((_) => started = true);
          clock.elapse(const Duration(hours: 1));
          expect(started, isFalse);

          engine.cancellationGrace = const Duration(seconds: 5);
          clock.elapse(const Duration(seconds: 5));
          expect(started, isTrue);
        });
      });

      test('is still awaited when the engine closes', () {
        fakeAsync((clock) {
          final engine = LevitTaskEngine(maxConcurrent: 1);
          final old = occupy(clock, engine).single;
          engine.cancelAll();
          engine.schedule<void>((_) {}).ignore();
          var closed = false;
          engine.dispose().then((_) => closed = true);
          clock.elapse(const Duration(minutes: 1));
          expect(closed, isFalse);
          expect(clock.pendingTimers, isEmpty);

          old.complete();
          clock.flushMicrotasks();
          expect(closed, isTrue);
        });
      });
    });

    test('a negative cancellation grace is rejected', () {
      const negative = Duration(seconds: -1);
      expect(
        () => LevitTaskEngine(maxConcurrent: 1, cancellationGrace: negative),
        throwsArgumentError,
      );
      final engine = LevitTaskEngine(maxConcurrent: 1);
      expect(() => engine.cancellationGrace = negative, throwsArgumentError);
      expect(engine.cancellationGrace, isNull);
    });
  });

  group('follow up task submission', () {
    const limit = Duration(seconds: 3);
    late LevitTaskEngine engine;
    setUp(() => engine = LevitTaskEngine(maxConcurrent: 1));
    tearDown(() => engine.dispose());

    test('every lifecycle callback of a leaf can submit follow-up work',
        () async {
      final ran = <String>[];
      final followUps = <Future<void>>[];
      void followUp(String name) => followUps
          .add(engine.schedule<void>((_) => ran.add(name), id: 'after $name'));

      await engine.schedule<void>(
        (context) => context.reportProgress(0.5),
        onStart: () => followUp('start'),
        onProgress: (_) => followUp('progress'),
        onSuccess: (_) => followUp('success'),
        onEvent: (event) {
          if (event.type == LevitTaskEventType.finished) followUp('event');
        },
      );
      await expectLater(
        engine.schedule<void>((_) => throw StateError('offline'),
            onError: (_, __) => followUp('error')),
        throwsA(isA<StateError>()
            .having((error) => error.message, 'message', 'offline')),
      );
      await Future.wait(followUps).timeout(limit);

      expect(ran, ['start', 'progress', 'success', 'event', 'error']);
    });

    test('a write inside a leaf can start tasks through its observers',
        () async {
      final query = ''.lx;
      final ran = <String>[];
      final started = <Future<void>>[];
      void start(String name) => started.add(engine.schedule<void>((_) {
            ran.add(name);
          }));
      query.addListener(() => start('listener'));
      final worker = LxWorker(query, (_) async {
        await Future<void>.delayed(Duration.zero);
        start('worker');
      });
      final results = LxAsyncComputed(() {
        final current = query.value;
        return engine.schedule((_) {
          ran.add('computed');
          return current;
        });
      });
      results.addListener(() {});
      await results.wait;
      ran.clear();

      await engine.schedule<void>((_) async {
        query.value = 'a';
        Levit.batch(() => query.value = 'b');
        await Future<void>.delayed(const Duration(milliseconds: 5));
      });
      await Future.wait(started).timeout(limit);
      await results.wait.timeout(limit);

      expect(ran.toSet(), {'listener', 'worker', 'computed'});
      expect(ran.where((name) => name == 'listener'), hasLength(2));
      await worker.dispose();
      await results.dispose();
    });

    test('the body of a leaf still cannot wait on its own slot', () async {
      final value = 0.lx;
      value.addListener(() {});
      await engine.schedule<void>((_) async {
        value.value++;
        expect(() => engine.schedule((_) => 1), throwsStateError);
        await Future<void>.delayed(Duration.zero);
        expect(() => engine.submit((_) => 1), throwsStateError);
        Levit.batch(
            () => expect(() => engine.submit((_) => 1), throwsStateError));
      });
    });

    test('callbacks and listeners can submit follow-up work after an await',
        () async {
      final ran = <String>[];
      final followUps = <Future<void>>[];
      Future<void> later(String name) async {
        await Future<void>.delayed(Duration.zero);
        followUps.add(engine.schedule<void>((_) => ran.add(name)));
      }

      final value = 0.lx;
      value.addListener(() => later('listener'));
      await engine.schedule<void>(
        (_) async {
          value.value++;
          await Future<void>.delayed(const Duration(milliseconds: 10));
        },
        onStart: () => later('start'),
        onSuccess: (_) => later('success'),
      );
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await Future.wait(followUps).timeout(limit);

      expect(ran.toSet(), {'listener', 'start', 'success'});
    });

    test('a follow-up task still cannot wait on its own slot', () async {
      late Future<void> followUp;
      await engine.schedule<void>(
        (_) {},
        onStart: () => followUp = engine.schedule<void>((_) async {
          await Future<void>.delayed(Duration.zero);
          expect(() => engine.submit((_) => 1), throwsStateError);
        }),
      );
      await followUp.timeout(limit);
    });
  });

  group('self scheduling task', () {
// Long enough to overflow the stack if each task nested its own zones.
    const runs = 20000;

    test('cancellation and group completion follow a fake clock', () {
      fakeAsync((clock) {
        final engine = LevitTaskEngine(maxConcurrent: 1);
        final events = <String>[];
        final group = LevitTaskGroup(engine: engine);
        group.run((group) async {
          await group.schedule((context) async {
            await context.cancelled;
            events.add('cancelled');
          });
        }).ignore();
        group.done.then((_) => events.add('done'));

        clock.flushMicrotasks();
        group.cancel();
        clock.flushMicrotasks();

        expect(events, ['cancelled', 'done']);
      });
    });

    group('Tasks that schedule their own successor', () {
      late LevitTaskEngine engine;
      setUp(() => engine = LevitTaskEngine(maxConcurrent: 1));
      tearDown(() => engine.dispose());

      test('from onSuccess keep their zone depth', () async {
        final depths = <int>{};
        final done = Completer<void>();
        var completed = 0;
        void next() {
          engine.schedule((_) async => depths.add(_depth(Zone.current)),
              onSuccess: (_) => ++completed < runs ? next() : done.complete());
        }

        next();
        await done.future;

        // The first task starts outside any other one.
        expect(depths, hasLength(lessThanOrEqualTo(2)));
      });

      test('through a worker they feed keep their zone depth', () async {
        final tick = 0.lx;
        final depths = <int>{};
        final done = Completer<void>();
        final worker = LxWorker(tick, (int value) async {
          depths.add(_depth(Zone.current));
          if (value == runs) return done.complete();
          await engine.schedule((_) async {
            await null;
            tick.value++;
          });
        });

        tick.value++;
        await done.future;

        expect(depths, hasLength(lessThanOrEqualTo(2)));
        await worker.dispose();
      });

      test('through a worker bound to a scope keep their zone depth', () async {
        final scope = LevitScope.root('jobs');
        final tick = 0.lx;
        final depths = <int>{};
        final done = Completer<void>();
        final worker = LxWorker(tick, (int value) async {
          depths.add(_depth(Zone.current));
          if (value == runs) return done.complete();
          await scope.run(() async {
            await null;
            tick.value++;
          });
        });

        tick.value++;
        await done.future;

        expect(depths, hasLength(lessThanOrEqualTo(2)));
        await worker.dispose();
        await scope.dispose();
      });
    });
  });

  group('task engine priority upgrade and tree', () {
    group('Task priority promotion and taskTree pending counts', () {
      test(
        'taskTree reports queued pendingCount and coalesceLatest upgrades promoted head priority',
        () async {
          final engine = LevitTaskEngine(maxConcurrent: 1);
          final firstGate = Completer<void>();
          final blockerGate = Completer<void>();
          final order = <String>[];

          final first = engine.submit<void>((_) async {
            order.add('first');
            await firstGate.future;
          }, id: 'work');

          final blocker = engine.submit<void>(
            (_) async {
              order.add('blocker');
              await blockerGate.future;
            },
            id: 'blocker',
            priority: LevitTaskPriority.high,
          );

          final coalescedLow = engine.submit<void>(
            (_) async {
              order.add('low-body');
            },
            id: 'work',
            priority: LevitTaskPriority.low,
            conflictPolicy: LevitTaskPolicy.coalesceLatest,
          );

          final snapshot = engine.taskTree.value;
          expect(snapshot.runningCount, 1);
          expect(snapshot.pendingCount, 2);

          // Complete `first`: `blocker` takes the single slot, and `coalescedLow`
          // is promoted to the queued head of `work` in the low-priority queue.
          firstGate.complete();
          await first.result;
          await Future<void>.delayed(Duration.zero);

          final otherNormal = engine.submit<void>(
            (_) async {
              order.add('normal');
            },
            id: 'other',
            priority: LevitTaskPriority.normal,
          );

          // Upgrade the promoted queued head from low to high via coalesceLatest.
          final coalescedHigh = engine.submit<void>(
            (_) async {
              order.add('high-body');
            },
            id: 'work',
            priority: LevitTaskPriority.high,
            conflictPolicy: LevitTaskPolicy.coalesceLatest,
          );

          blockerGate.complete();
          await Future.wait([
            blocker.result,
            coalescedLow.result,
            coalescedHigh.result,
            otherNormal.result,
          ]);

          expect(order, containsAllInOrder(['first', 'blocker', 'high-body']));
          expect(order.indexOf('high-body'), lessThan(order.indexOf('normal')));
          await engine.dispose();
        },
      );
    });
  });

  group('task hot path contract', () {
    test(
      'closing scopes retain self-disposal guards while owned work drains',
      () async {
        final scope = LevitScope.root('draining');
        final engine = scope.put(() => LevitTaskEngine(maxConcurrent: 1));
        final started = Completer<void>();
        final release = Completer<void>();
        var rejected = false;
        final work = engine.submit((_) async {
          started.complete();
          await release.future;
          expect(scope.isClosing, isTrue);
          try {
            scope.assertCanDispose();
          } on StateError {
            rejected = true;
          }
          return 1;
        });
        await started.future;
        final closing = scope.dispose();
        release.complete();
        await work.outcome;
        await closing;
        expect(
          rejected,
          isTrue,
          reason: 'Retiring owned work must still guard its scope.',
        );
      },
    );

    test(
      'late cancellation observation and group task identities stay isolated',
      () async {
        final engine = LevitTaskEngine(maxConcurrent: 3);
        final group = LevitTaskGroup(engine: engine);
        final release = Completer<void>();
        final root = engine.submit((_) => release.future, id: 'same');
        final child = group.schedule((_) => release.future, id: 'same');
        final shaped = engine.submit((_) => 7, id: '${group.id}:same');
        expect(await shaped.result, 7);
        expect(engine.runningCount, 2);
        release.complete();
        await root.result;
        await child;
        group.cancel();
        final cancelled = group.cancelled;
        expect(group.cancelled, same(cancelled));
        await cancelled;
        expect(
          group.cancellationReason!.kind,
          LevitTaskCancellationKind.requested,
        );
        await group.dispose();
        await engine.dispose();
      },
    );

    test(
      'late outcome listeners preserve null, failure and cancellation',
      () async {
        final engine = LevitTaskEngine(maxConcurrent: 1);
        final success = engine.submit<int?>((_) => null);
        final error = StateError('failed');
        final failure = engine.submit<int>((_) => throw error);
        final cancelled = engine.submit<int>((_) => 4)..cancel();
        // No result/outcome listeners until after completion. Errors must remain
        // observable later without escaping as uncaught zone errors in the meantime.
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect((await success.outcome as LevitTaskSuccess<int?>).value, isNull);
        expect(
          (await failure.outcome as LevitTaskFailure<int>).error,
          same(error),
        );
        expect(await cancelled.outcome, isA<LevitTaskCancelled<int>>());
        expect(failure.outcome, same(failure.outcome));
        await expectLater(failure.result, throwsA(same(error)));
        await engine.dispose();
      },
    );

    test(
      'uncached work still starts after admission and observes cancellation',
      () async {
        final engine = LevitTaskEngine(maxConcurrent: 1);
        var ran = false;
        final work = engine.submit<int>((_) {
          ran = true;
          return 1;
        });
        expect(ran, isFalse);
        work.cancel();
        expect(await work.outcome, isA<LevitTaskCancelled<int>>());
        expect(ran, isFalse);
        await engine.dispose();
      },
    );

    test(
      'nested foreign-engine groups preserve both current group and outer guard',
      () async {
        final outer = LevitTaskEngine(maxConcurrent: 1);
        final inner = LevitTaskEngine(maxConcurrent: 1);
        await outer.schedule((_) async {
          final parent = LevitTaskGroup.current;
          final group = LevitTaskGroup(engine: inner);
          expect(
            await group.run((current) async {
              expect(LevitTaskGroup.current, same(current));
              expect(outer.assertCanDispose, throwsStateError);
              await Future<void>.value();
              expect(LevitTaskGroup.current, same(current));
              expect(outer.assertCanDispose, throwsStateError);
              return current.schedule((context) async {
                expect(LevitTaskGroup.current, same(current));
                expect(inner.assertCanDispose, throwsStateError);
                await Future<void>.value();
                expect(LevitTaskGroup.current, same(current));
                expect(inner.assertCanDispose, throwsStateError);
                return 9;
              });
            }),
            9,
          );
          expect(LevitTaskGroup.current, same(parent));
          expect(outer.assertCanDispose, throwsStateError);
        });
        expect(LevitTaskGroup.current, isNull);
        await outer.dispose();
        await inner.dispose();
      },
    );
  });

  group('task pending accounting', () {
    test(
      'pending counts remain exact through replacement, cancellation and drain',
      () async {
        final engine = LevitTaskEngine(maxConcurrent: 1, maxPending: 3);
        final release = Completer<void>();
        final active = engine.submit((_) => release.future, id: 'active');
        final queued = engine.submit((_) => 1, id: 'queued');
        final joined = engine.submit(
          (_) => 2,
          id: 'queued',
          conflictPolicy: LevitTaskPolicy.join,
        );
        final tail = engine.submit(
          (_) => 3,
          id: 'active',
          conflictPolicy: LevitTaskPolicy.coalesceLatest,
        );
        final replacement = engine.submit(
          (_) => 4,
          id: 'active',
          conflictPolicy: LevitTaskPolicy.coalesceLatest,
        );
        expect(engine.pendingCount, 2);
        expect(tail.executionId, replacement.executionId);
        queued.cancel();
        expect(engine.pendingCount, 1);
        expect(await joined.outcome, isA<LevitTaskCancelled<int>>());
        final restarted = engine.submit(
          (_) => 5,
          id: 'active',
          conflictPolicy: LevitTaskPolicy.restart,
        );
        expect(engine.pendingCount, 1);
        expect(await tail.outcome, isA<LevitTaskSuperseded<int>>());
        release.complete();
        await active.outcome;
        expect(await restarted.result, 5);
        expect(engine.pendingCount, 0);
        final secondRelease = Completer<void>();
        final second = engine.submit((_) => secondRelease.future);
        final remaining = engine.submit((_) => 6);
        expect(engine.pendingCount, 1);
        final closing = engine.dispose();
        expect(engine.pendingCount, 0);
        expect(await remaining.outcome, isA<LevitTaskCancelled<int>>());
        secondRelease.complete();
        await second.outcome;
        await closing;
        expect(engine.pendingCount, 0);
        expect(engine.runningCount, 0);
      },
    );
  });

  group('task submission lifetime', () {
    test('queued and coalesced tasks use the submitting scope across awaits',
        () async {
      final root = Levit.createScope('app');
      addTearDown(root.dispose);
      final a = root.createScope('a')..put(() => 'a');
      final b = root.createScope('b')..put(() => 'b');
      final engine = LevitTaskEngine(maxConcurrent: 1);
      addTearDown(engine.dispose);
      final gate = Completer<void>();
      final first =
          a.run(() => engine.schedule((_) => gate.future, id: 'read'));
      final tail = a.run(() => engine.schedule((_) => 'stale',
          id: 'read', conflictPolicy: LevitTaskPolicy.coalesceLatest));
      final latest = b.run(() => engine.schedule((_) async {
            await Future<void>.value();
            return Levit.find<String>();
          }, id: 'read', conflictPolicy: LevitTaskPolicy.coalesceLatest));
      final attempts = <String>[];
      final queued = b.run(() => engine.schedule((_) {
            attempts.add(Levit.find<String>());
            if (attempts.length == 1) throw StateError('retry');
            return Levit.find<String>();
          },
              retryPolicy: LevitRetryPolicy(
                shouldRetry: (_, __) => true,
                initialDelay: Duration.zero,
                maxRetries: 1,
              )));
      await a.dispose();
      gate.complete();
      await first;
      expect(await Future.wait([tail, latest, queued]), ['b', 'b', 'b']);
      expect(attempts, ['b', 'b']);
    });

    test('queued cancellation observers run in the submitting scope', () async {
      final owner = Levit.createScope('owner')..put(() => 'owner');
      addTearDown(owner.dispose);
      final engine = LevitTaskEngine(maxConcurrent: 1);
      addTearDown(engine.dispose);
      final gate = Completer<void>();
      final first = engine.schedule((_) => gate.future);
      final seen = <String>[];
      final queued = owner.run(() => engine.submit(
            (_) => 42,
            onCancel: () => seen.add(Levit.find<String>()),
            onEvent: (event) {
              if (event.phase == LevitTaskPhase.completed) {
                seen.add(Levit.find<String>());
              }
            },
          ));
      queued.cancel();
      gate.complete();
      await expectLater(
          queued.result, throwsA(isA<LevitTaskCancelledException>()));
      await first;
      expect(seen, ['owner', 'owner']);
    });

    test('tree listeners cannot strand slots during admission or completion',
        () async {
      final engine = LevitTaskEngine(maxConcurrent: 1);
      engine.taskTree.addListener(() => throw StateError('observer'));
      expect(await engine.schedule((_) => 1), 1);
      expect(await engine.schedule((_) => 2), 2);
      expect(engine.runningCount, 0);
      expect(engine.pendingCount, 0);
      await engine.dispose();
    });

    test(
        'same engine leaf submission fails promptly without occupying another slot',
        () async {
      final engine = LevitTaskEngine(maxConcurrent: 1);
      addTearDown(engine.dispose);
      await engine.schedule((_) async {
        await Future<void>.value();
        expect(() => engine.schedule((_) => 42), throwsStateError);
      });
      expect(engine.pendingCount, 0);
      expect(
          await engine.rootGroup.runGroup((group) => group.schedule((_) => 42)),
          42);
    });

    for (final slots in [1, 2]) {
      test(
          'superseded writes leave the newest cached value with $slots workers',
          () async {
        final cache = _Cache();
        final engine =
            LevitTaskEngine(maxConcurrent: slots, cacheProvider: cache);
        addTearDown(engine.dispose);
        final policy = LevitTaskCachePolicy<String>(
            ttl: const Duration(minutes: 1),
            toJson: (v) => {'v': v},
            fromJson: (m) => m['v'] as String);
        final old =
            engine.submit((_) => 'old', id: 'profile', cachePolicy: policy);
        await cache.writing.future;
        final superseded = expectLater(
            old.result, throwsA(isA<LevitTaskSupersededException>()));
        final replacement = engine.schedule((_) => 'new',
            id: 'profile',
            conflictPolicy: LevitTaskPolicy.restart,
            cachePolicy: policy);
        try {
          if (slots == 2) expect(await replacement, 'new');
        } finally {
          cache.release.complete();
        }
        await superseded;
        expect(await replacement, 'new');
        expect(
            await engine.schedule((_) => fail('cache miss'),
                id: 'profile', cachePolicy: policy),
            'new');
      });
    }
  });

  group('unobserved task failure', () {
    late LevitTaskEngine engine;
    setUp(() => engine = LevitTaskEngine(maxConcurrent: 2));
    tearDown(() => engine.dispose());

    test('a failure that nobody observes reaches the zone', () async {
      final errors = await _uncaught(() async {
        unawaited(engine.schedule<void>(_fail));
        unawaited(engine.rootGroup.schedule<void>(_fail));
      });
      expect(errors, [isStateError, isStateError]);
    });

    test('controller tasks report it with or without reactive state', () async {
      final scope = Levit.createScope('owner');
      addTearDown(scope.dispose);
      final plain = scope.put(_Plain.new);
      final reactive = scope.put(_Reactive.new);
      final errors = await _uncaught(() async {
        unawaited(plain.runTask<void>(_fail));
        unawaited(reactive.runTask<void>(_fail, id: 'load'));
      });
      expect(errors, [isStateError, isStateError]);
      expect(reactive.taskStatus<void>('load'), isA<LxError<void>>());
    });

    test('every way of observing or handling it keeps the zone quiet',
        () async {
      final handled = <Object>[];
      final scope = Levit.createScope('owner');
      addTearDown(scope.dispose);
      final plain =
          scope.put(() => _Plain((error, _) => handled.add('controller')));
      final reactive = scope.put(_Reactive.new);
      final errors = await _uncaught(() async {
        await expectLater(engine.schedule<void>(_fail), throwsStateError);
        engine.schedule<int>(_fail).ignore();
        expect(await engine.schedule<int>(_fail).catchError((_) => 1), 1);
        expect(
            await engine
                .schedule<int>(_fail)
                .timeout(const Duration(seconds: 1))
                .onError((_, __) => 2),
            2);
        await expectLater(
            engine.schedule<int>(_fail).asStream(), emitsError(isStateError));
        await expectLater(
            engine.schedule<int>(_fail).whenComplete(() {}), throwsStateError);
        expect(await engine.submit<void>(_fail).outcome,
            isA<LevitTaskFailure<void>>());
        engine.submit<void>(_fail);
        unawaited(engine.schedule<void>(_fail,
            onError: (error, _) => handled.add('task')));
        unawaited(plain.runTask<void>(_fail));
        unawaited(reactive.runTask<void>(_fail,
            onError: (error, _) => handled.add('reactive')));
      });
      expect(errors, isEmpty);
      expect(handled, unorderedEquals(['task', 'controller', 'reactive']));
    });

    test('an error thrown by the handler is not lost', () async {
      final errors = await _uncaught(() async {
        unawaited(engine.schedule<void>(_fail,
            onError: (_, __) => throw ArgumentError('handler')));
      });
      expect(errors, [isArgumentError]);
    });

    test('joined callers report one failure once', () async {
      final errors = await _uncaught(() async {
        for (var i = 0; i < 3; i++) {
          unawaited(engine.schedule<void>((_) async {
            await Future<void>.delayed(Duration.zero);
            throw StateError('failed');
          }, id: 'join', conflictPolicy: LevitTaskPolicy.join));
        }
      });
      expect(errors, hasLength(1));
    });

    test('cancelled, superseded and dropped work stays quiet', () async {
      final errors = await _uncaught(() async {
        Future<void> wait(LevitTaskContext context) => context.cancelled;
        unawaited(engine.schedule(wait, id: 'search'));
        unawaited(engine.schedule(wait,
            id: 'search', conflictPolicy: LevitTaskPolicy.restart));
        unawaited(engine.schedule(wait,
            id: 'search', conflictPolicy: LevitTaskPolicy.drop));
        engine.cancelAll();
      });
      expect(errors, isEmpty);
    });

    test('a child group reports its failures through its own result', () async {
      final errors = await _uncaught(() async {
        await expectLater(
          engine.rootGroup.runGroup((group) {
            unawaited(group.schedule<void>(_fail));
          }),
          throwsA(isA<LevitTaskGroupException>()),
        );
      });
      expect(errors, isEmpty);
    });
  });
}
