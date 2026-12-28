import 'dart:async';

import 'package:levit_reactive/levit_reactive.dart';
import 'package:levit_reactive/spi.dart';
import 'package:test/test.dart';

class DisposeHook extends LevitReactiveMiddleware {
  DisposeHook(this.action);
  final void Function(void Function(), LxReactive) action;
  @override
  LevitReactiveOnDispose get onDispose =>
      (next, reactive) => () => action(next, reactive);
}

class ObservationHook extends LevitReactiveMiddleware
    implements LevitReactiveMetadataObserver {
  final metadata = <(String?, String?, bool)>[];
  final changes = <LevitReactiveChange<dynamic>>[];
  @override
  void onReactiveMetadata(LxReactive reactive) =>
      metadata.add((reactive.name, reactive.ownerId, reactive.isSensitive));
  @override
  LevitReactiveOnSet get onSet => (next, reactive, change) => (value) {
        changes.add(change);
        next(value);
      };
}

class ErrorMiddleware extends LevitReactiveMiddleware {
  final void Function(Object) onError;
  ErrorMiddleware(this.onError);

  @override
  void Function(Object error, StackTrace? stack, LxReactive? context)?
      get onReactiveError => (e, s, c) => onError(e);
}

class _SetCountMiddleware extends LevitReactiveMiddleware {
  int setCount = 0;

  @override
  LevitReactiveOnSet? get onSet => (next, reactive, change) {
        return (value) {
          setCount++;
          next(value);
        };
      };
}

int _depth(Zone zone) {
  var depth = 0;
  for (Zone? current = zone; current != null; current = current.parent) {
    depth++;
  }
  return depth;
}

class _NoopMiddleware extends LevitReactiveMiddleware {}

void main() {
  group('async lifetime contract', () {
    test(
      'latest worker cancels prior context and close drains both bodies',
      () async {
        final source = 0.lx;
        final gates = [Completer<void>(), Completer<void>()];
        final contexts = <LxExecutionContext>[];
        final finished = <int>[];
        final worker =
            LxWorker<int>.withContext(source, (value, context) async {
          contexts.add(context);
          try {
            await gates[value - 1].future;
          } finally {
            finished.add(value);
          }
        });
        source.value = 1;
        source.value = 2;
        expect(contexts.first.isCancelled, isTrue);
        expect(contexts.last.isCancelled, isFalse);
        var done = false;
        final closing = worker.dispose().then((_) => done = true);
        expect(contexts.last.isCancelled, isTrue);
        source.value = 3;
        gates.last.complete();
        await Future<void>.delayed(Duration.zero);
        expect(done, isFalse);
        gates.first.complete();
        await closing;
        expect(finished, [2, 1]);
        expect(contexts, hasLength(2));
        await source.dispose();
      },
    );

    test(
      'future close waits for superseded as well as current operations',
      () async {
        final first = Completer<int>();
        final second = Completer<int>();
        final source = LxFuture(first.future);
        source.restart(second.future);
        var done = false;
        final closing = source.dispose().then((_) => done = true);
        second.complete(2);
        await Future<void>.delayed(Duration.zero);
        expect(done, isFalse);
        first.complete(1);
        await closing;
        expect(source.isDisposed, isTrue);
      },
    );

    test('worker conveniences retain asynchronous completion', () async {
      final source = false.lx;
      final gate = Completer<void>();
      final worker = LxWorker.watchValue(source, true, () => gate.future);
      source.value = true;
      var done = false;
      final closing = worker.dispose().then((_) => done = true);
      await Future<void>.value();
      expect(done, isFalse);
      gate.complete();
      await closing;
      await source.dispose();
    });

    test(
      'stream close waits for asynchronous subscription cancellation',
      () async {
        final gate = Completer<void>();
        final stream = StreamController<int>(onCancel: () => gate.future);
        final reactive = LxStream(stream.stream);
        void listener() {}
        reactive.addListener(listener);
        var done = false;
        final closing = reactive.dispose().then((_) => done = true);
        await Future<void>.value();
        expect(done, isFalse);
        gate.complete();
        await closing;
        await stream.close();
      },
    );
    test(
      'binding replacement keeps subscribers and drains every upstream cancellation',
      () async {
        final firstGate = Completer<void>();
        final secondGate = Completer<void>();
        final first = StreamController<int>(onCancel: () => firstGate.future);
        final second = StreamController<int>(onCancel: () => secondGate.future);
        final value = 0.lx;
        final seen = <int>[];
        value.stream.listen(seen.add);
        value.bind(first.stream);
        first.add(1);
        await Future<void>.delayed(Duration.zero);
        value.bind(second.stream);
        second.add(2);
        first.add(99);
        await Future<void>.delayed(Duration.zero);
        expect(seen, [1, 2]);
        var done = false;
        final closing = value.dispose().then((_) => done = true);
        secondGate.complete();
        await Future<void>.delayed(Duration.zero);
        expect(done, isFalse);
        firstGate.complete();
        await closing;
        await first.close();
        await second.close();
      },
    );
  });

  group('cleanup failure acceptance', () {
    tearDown(LevitReactiveMiddleware.clear);

    for (final before in [true, false]) {
      test(
        'middleware failure before=$before still drains the binding',
        () async {
          final gate = Completer<void>();
          final bindingError = StateError('binding');
          final middlewareError = StateError('middleware');
          final upstream = StreamController<int>(
            onCancel: () async {
              await gate.future;
              throw bindingError;
            },
          );
          final value = 0.lx..bind(upstream.stream);
          LevitReactiveMiddleware.add(
            DisposeHook((next, _) {
              if (!before) next();
              throw middlewareError;
            }),
          );
          var done = false;
          final closing = value.dispose();
          final checked = expectLater(
            closing,
            throwsA(
              isA<LxCleanupException>().having(
                (e) => e.failures.map((f) => f.error),
                'all failures',
                unorderedEquals([middlewareError, bindingError]),
              ),
            ),
          );
          unawaited(
            closing.then<void>(
              (_) => done = true,
              onError: (Object _) {
                done = true;
              },
            ),
          );
          expect(identical(closing, value.dispose()), isTrue);
          expect(value.isDisposed, isTrue);
          expect(() => value.bind(const Stream.empty()), throwsStateError);
          await Future<void>.delayed(Duration.zero);
          expect(done, isFalse);
          gate.complete();
          await checked;
          await upstream.close();
        },
      );
    }

    test(
      'async resource reports both observation and producer cleanup failures',
      () async {
        final gate = Completer<void>();
        final producerError = StateError('producer');
        final observationError = StateError('observation');
        final upstream = StreamController<int>(
          onCancel: () async {
            await gate.future;
            throw producerError;
          },
        );
        final value = LxStream(upstream.stream)..addListener(() {});
        LevitReactiveMiddleware.add(
          DisposeHook((next, _) {
            next();
            throw observationError;
          }),
        );
        final closing = value.dispose();
        final checked = expectLater(
          closing,
          throwsA(
            isA<LxCleanupException>().having(
              (e) => e.failures.map((f) => f.error),
              'all failures',
              unorderedEquals([producerError, observationError]),
            ),
          ),
        );
        gate.complete();
        await checked;
        await upstream.close();
      },
    );

    test(
      'worker rejects self-drain and cancellation remains cooperative',
      () async {
        final source = 0.lx;
        final started = Completer<void>();
        final finished = Completer<void>();
        late LxWorker<int> worker;
        worker = LxWorker.withContext(source, (_, context) async {
          context.throwIfCancelled();
          expect(() => worker.dispose(), throwsStateError);
          await expectLater(worker.drain(), throwsStateError);
          started.complete();
          await context.cancelled;
          expect(
              context.throwIfCancelled, throwsA(isA<LxCancelledException>()));
          finished.complete();
        });
        source.value++;
        await started.future;
        await worker.dispose();
        expect(finished.isCompleted, isTrue);
        expect(const LxCancelledException().toString(), contains('cancelled'));
        await source.dispose();
      },
    );

    test(
      'unbind drains errors and unobserved upstream errors reach the zone',
      () async {
        final cancellation = StateError('cancel');
        final event = StateError('event');
        final seen = <Object>[];
        final upstream = StreamController<int>(
          onCancel: () => throw cancellation,
        );
        final value = 0.lx;
        runZonedGuarded(
            () => value.bind(upstream.stream), (e, _) => seen.add(e));
        upstream.addError(event);
        await Future<void>.delayed(Duration.zero);
        expect(seen, [event]);
        await expectLater(value.unbind(), throwsA(isA<LxCleanupException>()));
        await expectLater(value.dispose(), throwsA(isA<LxCleanupException>()));
        await upstream.close();
      },
    );

    test('cleanup errors flatten, deduplicate and retain immutable detail', () {
      final error = StateError('failure');
      final failure = AsyncError(error, StackTrace.current);
      final nested = LxCleanupException([failure]);
      final all = LxCleanupException([AsyncError(nested, null), failure]);
      expect(all.failures.single.error, same(error));
      expect(all.toString(), contains('1 failures'));
      expect(() => all.failures.clear(), throwsUnsupportedError);
    });

    test(
      'future previous success preserves explicit nullable presence',
      () async {
        final future = LxFuture<int?>(
          Future.value(null),
          previous: LxSuccess(null),
        );
        expect(future.hasLastValue, isTrue);
        expect(future.value.lastValue, isNull);
        expect(LxWaiting<int>(3).lastValue, 3);
        await future.dispose();
      },
    );

    test(
      'metadata changes and explicit restore operations notify consistently',
      () async {
        final hook = ObservationHook();
        LevitReactiveMiddleware.add(hook);
        final value = 0.lx;
        value
          ..ownerId = 'owner'
          ..ownerId = 'owner'
          ..name = 'count'
          ..name = 'count'
          ..isSensitive = true
          ..isSensitive = true;
        expect(hook.metadata, [
          (null, 'owner', false),
          ('count', 'owner', false),
          ('count', 'owner', true),
        ]);
        final seen = <int>[];
        value.stream.listen(seen.add);
        value.value = 1;
        hook.changes.last.restore!(0);
        Lx.batch(value.refresh);
        hook.changes.last.restore!(2);
        await Future<void>.delayed(Duration.zero);
        expect(seen, [1, 0, 0, 2]);
        expect(value.value, 2);
        await value.dispose();
      },
    );
  });

  group('consistency', () {
    group('Design Consistency', () {
      group('LxFuture', () {
        test('requireValue returns value on success', () async {
          final f = LxFuture(Future.value(42));
          await Future.delayed(Duration(milliseconds: 10));
          expect(f.requireValue, equals(42));
        });

        test('requireValue throws on error', () async {
          final f = LxFuture(Future.error('failure'));
          await Future.delayed(Duration(milliseconds: 10));
          expect(() => f.requireValue, throwsA(equals('failure')));
        });

        test('requireValue throws when waiting', () {
          final f = LxFuture(Completer<int>().future);
          expect(() => f.requireValue, throwsStateError);
        });

        test('hasListener tracks subscriptions', () {
          final f = LxFuture(Future.value(1));
          expect(f.hasListener, isFalse);
          final sub = f.stream.listen((_) {});
          expect(f.hasListener, isTrue);
          sub.cancel();
          expect(f.hasListener, isFalse);
        });
      });

      group('LxStream', () {
        test('requireValue returns value on success', () async {
          final s = LxStream(Stream.value(42));
          s.addListener(() {}); // Activate lazy stream
          await Future.delayed(Duration(milliseconds: 10));
          expect(s.requireValue, equals(42));
        });

        test('requireValue throws on error', () async {
          final s = LxStream(Stream.error('failure'));
          s.addListener(() {}); // Activate lazy stream
          await Future.delayed(Duration(milliseconds: 10));
          expect(() => s.requireValue, throwsA(equals('failure')));
        });

        test('requireValue throws when waiting', () {
          final f = LxStream(
            Stream.empty(),
          ); // starts in LxWaiting since no initial and lazy activation not hit yet
          // Wait, LxStream starts in LxWaiting() if no initial value provided.
          expect(() => f.requireValue, throwsStateError);
        });

        test('hasListener tracks subscriptions', () {
          final s = LxStream(Stream.value(1));
          expect(s.hasListener, isFalse);
          final sub = s.stream.listen((_) {});
          // Note: s.stream returns _statusLx.stream.
          // _statusLx is an Lx. When we listen to it, its _controller gets a listener.
          expect(s.hasListener, isTrue);
          sub.cancel();
          expect(s.hasListener, isFalse);
        });
      });

      group('LxComputed.async', () {
        test('supports initial value', () async {
          final c = LxComputed.async(() async => 42, initial: 10);

          expect(c.status, isA<LxSuccess<int>>());
          expect(c.requireValue, equals(10));
          expect(c.isSuccess, isTrue);

          // After recomputation it should update
          c.addListener(() {}); // Activate
          await Future.delayed(Duration(milliseconds: 10));
          expect(c.requireValue, equals(42));
        });

        test('memoAsync also supports initial value', () async {
          final c = LxComputed.async(() async => 42, initial: 10);
          expect(c.requireValue, equals(10));
        });
      });

      group('Lx.bind', () {
        test('activates immediately if hasListener is true', () async {
          final source = 0.lx;
          final controller = StreamController<int>();

          // 1. Add manual listener first
          var listenerCalled = 0;
          source.addListener(() => listenerCalled++);
          expect(source.hasListener, isTrue);

          // 2. Bind to stream
          source.bind(controller.stream);

          // 3. Emit value - should reach the manual listener because binding is active
          controller.add(42);
          await Future.delayed(Duration.zero);

          expect(source.value, equals(42));
          expect(listenerCalled, equals(1));

          await controller.close();
        });
      });
    });
  });

  group('levit reactive edge cases', () {
    group('LevitReactive Edge Cases', () {
      test('LxListenerContext toJson and toString', () {
        const context = LxListenerContext(type: 'Test', id: 123, data: 'meta');
        expect(context.toJson(), {'type': 'Test', 'id': 123, 'data': 'meta'});
        expect(context.toString(), contains('type: Test'));
        expect(context.toString(), contains('id: 123'));
        expect(context.toString(), contains('data: meta'));
      });

      test('Recovery in _flushGlobalBatch when listener throws', () async {
        final v1 = 0.lx;
        final v2 = 0.lx;

        // Listener that throws
        v1.addListener(() {
          throw Exception('Listener failed');
        });

        // Since we removed the try-catch block for performance, this now throws.
        expect(
          () => Lx.batch(() {
            v1.value = 1;
            v2.value = 1;
          }),
          throwsException,
        );

        // Verify recover: batchedNotifiers should be clear
        // We can't check internal list directly, but if we run another batch,
        // it should be clean.
        int called = 0;
        v2.addListener(() => called++);

        Lx.batch(() {
          v2.value = 2;
        });

        expect(called, 1);
      });

      test('Error handling in _notifyListeners with Middleware', () {
        final v = 0.lx;
        Object? caughtError;

        final middleware = ErrorMiddleware((e) => caughtError = e);
        Lx.addMiddleware(middleware);

        try {
          v.addListener(() => throw Exception('Sync Error'));
          v.value = 1;
          expect(caughtError, isA<Exception>());
        } finally {
          Lx.removeMiddleware(middleware);
        }
      });

      test('Error handling with multiple listeners (Fast Path throws)', () {
        final v = 0.lx;
        v.addListener(() {}); // Add first
        v.addListener(
          () => throw Exception('Multi Error'),
        ); // Add second to trigger loop

        expect(() => v.value = 1, throwsException);
      });

      test('Error handling in _notifyListeners (Fast Path throws)', () {
        final v = 0.lx;
        v.addListener(() => throw 'Silent Error');
        expect(() => v.value = 1, throwsA('Silent Error'));
      });
    });
  });

  group('memory leak', () {
    group('Lx lazy subscription lifecycle', () {
      test('LxVar invokes onListen and onCancel around stream subscription',
          () async {
        bool active = false;
        final lx = LxVar(
          0,
          onListen: () => active = true,
          onCancel: () => active = false,
        );
        expect(active, isFalse);

        final sub = lx.stream.listen((_) {});
        expect(active, isTrue);

        await sub.cancel();
        await Future.microtask(() {});
        expect(active, isFalse);
        await lx.dispose();
      });

      test('LxComputed stays lazy and unsubscribes when last listener leaves',
          () async {
        final controller = StreamController<int>();
        addTearDown(() => unawaited(controller.close()));
        final dep = LxStream(controller.stream, initial: 0);
        addTearDown(() => unawaited(dep.dispose()));

        expect(controller.hasListener, isFalse);

        final computed = LxComputed(() => (dep.valueOrNull ?? 0) * 2);
        addTearDown(() => unawaited(computed.dispose()));
        await Future.microtask(() {});

        expect(controller.hasListener, isFalse);
        expect(computed.value, 0);

        final sub = computed.stream.listen((_) {});
        await Future.microtask(() {});
        expect(controller.hasListener, isTrue);

        await sub.cancel();
        await Future<void>.delayed(Duration.zero);
        expect(controller.hasListener, isFalse);
      });

      test(
          'LxAsyncComputed stays lazy and unsubscribes when last listener leaves',
          () async {
        final controller = StreamController<int>();
        addTearDown(() => unawaited(controller.close()));
        final dep = LxStream(controller.stream, initial: 0);
        addTearDown(() => unawaited(dep.dispose()));

        final computed =
            LxComputed.async(() async => (dep.valueOrNull ?? 0) * 2);
        addTearDown(() => unawaited(computed.dispose()));
        await Future.microtask(() {});

        expect(controller.hasListener, isFalse);

        final sub = computed.stream.listen((_) {});
        await Future.microtask(() {});
        expect(controller.hasListener, isTrue);

        await sub.cancel();
        await Future<void>.delayed(Duration.zero);
        expect(controller.hasListener, isFalse);
      });
    });
  });

  group('propagation depth order', () {
    group('Propagation order by graph depth', () {
      test('every dependent of a shared source is notified once per update',
          () {
        final source = 0.lx;
        final dependents = [
          for (var i = 0; i < 300; i++) LxComputed(() => source.value + i),
        ];
        final deliveries = List.filled(dependents.length, 0);
        for (var i = 0; i < dependents.length; i++) {
          final index = i;
          dependents[i].addListener(() {
            expect(dependents[index].value, source.value + index);
            deliveries[index]++;
          });
        }

        source.value = 1;
        source.value = 2;

        expect(deliveries, everyElement(2));
        for (final dependent in dependents) {
          dependent.dispose();
        }
      });

      test('a batch updates many derived values once each', () {
        final sources = [for (var i = 0; i < 50; i++) 0.lx];
        final derived = [
          for (final source in sources) LxComputed(() => source.value * 2),
        ];
        final total = LxComputed(
          () => derived.fold<int>(0, (sum, value) => sum + value.value),
        );
        final totals = <int>[];
        total.addListener(() => totals.add(total.value));

        Lx.batch(() {
          for (final source in sources) {
            source.value = 1;
          }
        });

        expect(totals, [100]);
        total.dispose();
      });

      test('a value whose inputs grow deeper during an update stays consistent',
          () {
        final source = 0.lx;
        final first = LxComputed(() => source.value + 1);
        final second = LxComputed(() => first.value + 1);
        second.addListener(() {});
        // Reads `second` only once `source` is positive, which makes it deeper.
        final switching = LxComputed(
          () => source.value > 0 ? second.value * 10 : source.value,
        );
        final trigger = LxComputed(() => source.value);
        trigger.addListener(() => switching.value);
        final seen = <int>[];
        switching.addListener(() => seen.add(switching.value));

        source.value = 1;
        expect(switching.value, 30);
        expect(seen.last, 30);

        source.value = 2;
        expect(seen.last, 40);

        for (final value in [switching, trigger, second, first]) {
          value.dispose();
        }
      });

      test('a very deep chain updates and later shallow updates still work',
          () {
        final root = 0.lx;
        LxComputed<int> current = LxComputed(() => root.value);
        final chain = [current];
        for (var i = 0; i < 1100; i++) {
          final previous = current;
          current = LxComputed(() => previous.value + 1);
          chain.add(current);
        }
        // Observing every link makes each one a real step in the graph depth.
        for (final link in chain) {
          link.addListener(() {});
        }
        final leafValues = <int>[];
        final leaf = current;
        leaf.addListener(() => leafValues.add(leaf.value));

        root.value = 5;
        root.value = 6;
        expect(leaf.graphDepth, greaterThan(1024));
        expect(leafValues.last, 1106);

        final shallow = 0.lx;
        final doubled = LxComputed(() => shallow.value * 2);
        final doubledValues = <int>[];
        doubled.addListener(() => doubledValues.add(doubled.value));
        shallow.value = 3;
        expect(doubledValues, [6]);

        doubled.dispose();
        for (final link in chain.reversed) {
          link.dispose();
        }
      });

      test('a throwing listener does not silence values queued behind it', () {
        final source = 0.lx;
        final first = LxComputed(() => source.value + 1);
        final second = LxComputed(() => source.value + 2);
        var fail = true;
        first.addListener(() {
          if (fail) throw StateError('listener failed');
        });
        final secondValues = <int>[];
        second.addListener(() => secondValues.add(second.value));

        expect(() => source.value = 1, throwsStateError);
        expect(secondValues, [3]);

        // Both values keep notifying on later updates.
        fail = false;
        source.value = 2;
        expect(secondValues, [3, 4]);

        first.dispose();
        second.dispose();
      });
    });
  });

  group('reactive lifecycle edge cases', () {
    test('inspecting the cached slot leaves a lazy computed dirty', () {
      final input = 1.lx;
      final derived = LxComputed(() => 2 * input());
      addTearDown(input.dispose);
      addTearDown(derived.dispose);
      derived.addListener(() {});
      input.value = 3;
      expect(LxSpi.cachedValue(derived), 2);
      expect(derived(), 6);
      expect(LxSpi.cachedValue(derived), 6);
    });

    test('LxComputed init failure does not corrupt dependency tracking', () {
      final a = LxVar(1);
      expect(
        () =>
            LxComputed<int>(() => throw StateError('invalid value ${a.value}')),
        throwsStateError,
      );

      final b = LxVar(1);
      final computed = LxComputed(() => b.value + 1, eager: true);
      int notifyCount = 0;
      computed.addListener(() => notifyCount++);

      b.value = 2;
      expect(computed.value, 3);
      expect(notifyCount, 1);
    });

    test('LxFuture does not emit after close', () async {
      final errors = <Object>[];
      await runZonedGuarded(
        () async {
          final completer = Completer<int>();
          final lx = LxFuture<int>(completer.future);
          lx.dispose();
          completer.complete(1);
          await Future<void>.delayed(Duration.zero);
        },
        (e, st) {
          errors.add(e);
        },
      );

      expect(errors, isEmpty);
    });

    test('LxAsyncComputed does not emit after close', () async {
      final errors = <Object>[];
      await runZonedGuarded(
        () async {
          final completer = Completer<int>();
          final computed = LxComputed.async<int>(() => completer.future);
          computed.addListener(() {});
          computed.dispose();
          completer.complete(1);
          await Future<void>.delayed(Duration.zero);
        },
        (e, st) {
          errors.add(e);
        },
      );

      expect(errors, isEmpty);
    });

    test('bind(Stream) goes through middleware onSet', () async {
      final middleware = _SetCountMiddleware();
      Lx.addMiddleware(middleware);
      addTearDown(() => Lx.removeMiddleware(middleware));

      final controller = StreamController<int>.broadcast();
      addTearDown(() async => controller.close());

      final count = LxInt(0);
      count.bind(controller.stream);
      void noop() {}
      count.addListener(noop);

      controller.add(42);
      await Future<void>.delayed(Duration.zero);

      expect(count.value, 42);
      expect(middleware.setCount, greaterThan(0));
      count.removeListener(noop);
      count.dispose();
    });

    test('computed graphDepth follows dependency depth', () {
      final source = 0.lx;
      final level1 = LxComputed(() => source.value + 1);

      void noop1() {}
      level1.addListener(noop1);

      final level2 = LxComputed(() => level1.value + 1);
      void noop2() {}
      level2.addListener(noop2);

      expect(source.graphDepth, 0);
      expect(level1.graphDepth, 1);
      expect(level2.graphDepth, 2);

      level2.removeListener(noop2);
      level1.removeListener(noop1);
      level2.dispose();
      level1.dispose();
      source.dispose();
    });
  });

  group('recursion', () {
    test('Deep recursion in batch does not overflow stack (Iterative Flush)',
        () {
      // This test verifies that cascading updates within a batch are handled iteratively.
      // If the implementation used recursion for each flush pass, this would stack overflow.

      const depth = 5000; // Deep enough to likely overflow stack if recursive
      final notifiers = List.generate(depth, (i) => 0.lx);

      // Chain: 0 -> 1 -> 2 ... -> depth-1
      for (var i = 0; i < depth - 1; i++) {
        notifiers[i].addListener(() {
          // Trigger next update
          notifiers[i + 1].value++;
        });
      }

      // Trigger the chain inside a batch
      // The batch will collect the first change (0).
      // On flush, 0 will notify, causing 1 to change.
      // 1's change will be added to _batchedNotifiers (since we are still in batch mode during flush).
      // The flush loop must pick up 1 and continue without recursing the function call.
      Lx.batch(() {
        notifiers[0].value++;
      });

      expect(notifiers.last.value, 1);
    });

    test('LxFuture.wait throws clear error when idle', () async {
      final futureRx = LxFuture<int>.idle();
      try {
        await futureRx.wait;
        fail('Should have thrown StateError');
      } catch (e) {
        expect(e, isA<StateError>());
        expect(e.toString(), contains('Call restart()'));
      }
    });
  });

  group('self triggering chain', () {
// Long enough to overflow the stack if each run nested its own zone.
    const runs = 20000;

    group('Work that triggers its own next run', () {
      test('a worker keeps its zone depth', () async {
        final tick = 0.lx;
        final unrelated = 1.lx;
        final depths = <int>{};
        final done = Completer<void>();
        final worker = LxWorker(tick, (int value) async {
          depths.add(_depth(Zone.current));
          await null;
          expect(LxComputed(() => unrelated.value).value, 1);
          value < runs ? tick.value++ : done.complete();
        });

        tick.value++;
        await done.future;

        expect(depths, hasLength(1));
        await worker.dispose();
      });

      test('an async computed keeps its zone depth', () async {
        final tick = 0.lx;
        final depths = <int>{};
        final done = Completer<void>();
        final computed = LxComputed.async(() async {
          final value = tick.value;
          depths.add(_depth(Zone.current));
          await null;
          value < runs ? tick.value++ : done.complete();
        });
        computed.addListener(() {});

        await done.future;

        expect(depths, hasLength(1));
        await computed.dispose();
      });

      test('a worker writing in async batches keeps its zone depth', () async {
        final tick = 0.lx;
        final depths = <int>{};
        final done = Completer<void>();
        final worker = LxWorker(tick, (int value) async {
          depths.add(_depth(Zone.current));
          if (value == runs) return done.complete();
          await Lx.batchAsync(() async {
            await null;
            tick.value++;
          });
        });

        tick.value++;
        await done.future;

        expect(depths, hasLength(1));
        await worker.dispose();
      });
    });

    group('A run started inside another run', () {
      test('inherits application zone values and error handling', () async {
        final key = Object();
        final first = 0.lx;
        final second = 0.lx;
        final errors = <Object>[];
        final values = <Object?>[];
        final done = Completer<void>();
        final workers = [
          LxWorker(first, (int _) async {
            await null;
            runZoned(() => second.value++, zoneValues: {key: 'inner'});
          }),
          LxWorker(second, (int _) async {
            await null;
            values.add(Zone.current[key]);
            done.complete();
            throw 'reported';
          }),
        ];

        runZonedGuarded(() => first.value++, (error, _) => errors.add(error));
        await done.future;
        await pumpEventQueue();

        expect(values, ['inner']);
        expect(errors, ['reported']);
        for (final worker in workers) {
          await worker.dispose();
        }
      });

      test('keeps the tracking and batch of the run around it', () async {
        final tracked = 0.lx;
        final computed = LxComputed.async(() async {
          await Lx.batchAsync(() async {
            await null;
            tracked();
          });
          return 0;
        });
        computed.addListener(() {});
        await pumpEventQueue();

        expect(tracked.hasListener, isTrue);
        await computed.dispose();
      });

      test('cannot close a producer that is still waiting for it', () async {
        final outer = 0.lx;
        final inner = 0.lx;
        Object? error;
        late final LxWorker<int> outerWorker;
        final innerWorker = LxWorker(inner, (int _) async {
          await null;
          try {
            await outerWorker.dispose();
          } catch (e) {
            error = e;
          }
        });
        final release = Completer<void>();
        outerWorker = LxWorker(outer, (int _) async {
          inner.value++;
          await release.future;
        });

        outer.value++;
        await pumpEventQueue();
        expect(error, isStateError);

        release.complete();
        await innerWorker.dispose();
        await outerWorker.dispose();
      });

      test('does not count a finished run as still executing', () async {
        final outer = 0.lx;
        final executing = <bool>[];
        late final LxWorker<int> worker;
        final done = Completer<void>();
        worker = LxWorker(outer, (int _) async {
          Timer.run(() {
            executing.add(LxSpi.isExecuting(worker));
            done.complete();
          });
          executing.add(LxSpi.isExecuting(worker));
        });

        outer.value++;
        await done.future;

        expect(executing, [true, false]);
        await worker.dispose();
      });
    });

    group('A zone forked for a runtime owner', () {
      test('replaces the Levit zone it starts in and keeps its values', () {
        final application = Zone.current.fork();
        final first = LxSpi.forkZone(application, {#first: 1, #shared: 1});
        final second = LxSpi.forkZone(first, {#second: 2, #shared: 2});

        expect(second.parent, same(application));
        expect([second[#first], second[#second], second[#shared]], [1, 2, 2]);
      });

      test('stays inside a zone that the application opened', () {
        final first = LxSpi.forkZone(Zone.current, {#first: 1});
        final application = first.fork(zoneValues: {#application: true});
        final second = LxSpi.forkZone(application, {#second: 2});

        expect(second.parent, same(application));
        expect([second[#first], second[#application]], [1, true]);
      });

      test('is left out of the application zone', () {
        final application = Zone.current.fork();
        final owner = LxSpi.forkZone(application, {#owner: 1});

        expect(owner.run(() => LxSpi.applicationZone), same(application));
        expect(
          application.run(() => LxSpi.applicationZone),
          same(application),
        );
      });
    });
  });

  group('untracked and owned construction', () {
    tearDown(Lx.clearMiddlewares);

    group('Untracked reads, owned construction, and cleanup errors', () {
      test(
        'Lx.untracked reads directly outside observers and suppresses sync tracking inside LxComputed',
        () async {
          final source = 10.lx;
          final trigger = 0.lx;
          expect(Lx.untracked(() => source.value), 10);

          var builds = 0;
          final derived = LxComputed(() {
            builds++;
            return trigger.value + Lx.untracked(() => source.value);
          });
          void listener() {}
          derived.addListener(listener);

          expect(derived.value, 10);
          expect(builds, 1);

          source.value = 20;
          expect(derived.value, 10);
          expect(builds, 1);

          trigger.value = 1;
          expect(derived.value, 21);
          expect(builds, 2);

          derived.removeListener(listener);
          await derived.dispose();
          await trigger.dispose();
          await source.dispose();
        },
      );

      test(
        'LxSpi.deferAutoLink forwards nested non-returned captures to outermost createOwned',
        () async {
          final standalone = 0.lx;
          expect(LxSpi.isConstructingOwned, isFalse);
          expect(LxSpi.deferAutoLink(standalone, () {}), isFalse);

          final captured = <LxReactive>[];
          late LxVar<int> nestedSide;
          late LxVar<int> innerReturned;
          final outerReturned = LxSpi.createOwned(() {
            expect(LxSpi.isConstructingOwned, isTrue);
            innerReturned = LxSpi.createOwned(() {
              nestedSide = 1.lx;
              expect(
                LxSpi.deferAutoLink(nestedSide, () => captured.add(nestedSide)),
                isTrue,
              );
              final direct = 2.lx;
              expect(
                LxSpi.deferAutoLink(direct, () => captured.add(direct)),
                isTrue,
              );
              return direct;
            });
            return 3.lx;
          });

          expect(captured, equals([nestedSide]));

          expect(LxSpi.isDrainedSync(standalone), isTrue);
          expect(LxSpi.closeSyncOrAsync(standalone), isNull);
          await standalone.dispose();

          final asyncReactive = LxFuture<int>(Future<int>.value(9));
          final asyncClose = LxSpi.closeSyncOrAsync(asyncReactive);
          expect(asyncClose, isA<Future<void>>());
          await asyncClose;

          await nestedSide.dispose();
          await innerReturned.dispose();
          await outerReturned.dispose();
        },
      );

      test(
        'Lx.removeMiddleware clears token registration when removed by instance',
        () {
          final middleware = _NoopMiddleware();
          const token = 'sync-token';

          Lx.addMiddleware(middleware, token: token);
          expect(Lx.containsMiddlewareToken(token), isTrue);

          expect(Lx.removeMiddleware(middleware), isTrue);
          expect(Lx.containsMiddlewareToken(token), isFalse);
        },
      );

      test(
        'LxVar.close captures synchronous onCancel errors into LxCleanupException',
        () async {
          final variable = LxVar<int>(
            0,
            onCancel: () => throw StateError('sync-cancel-boom'),
          );
          void listener() {}
          variable.addListener(listener);

          await expectLater(
            variable.dispose(),
            throwsA(
              isA<LxCleanupException>().having(
                (e) => e.failures.single.error,
                'sync error',
                isA<StateError>(),
              ),
            ),
          );
        },
      );
    });
  });
}
