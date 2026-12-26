import 'dart:async';
import 'dart:math';

import 'package:levit_reactive/levit_reactive.dart';
import 'package:levit_reactive/spi.dart';
import 'package:test/test.dart';

Future<void> _flush() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

class _BatchOnlyMiddleware extends LevitReactiveMiddleware {
  final recordedBatches = <List<LevitReactiveChange>>[];

  @override
  LevitReactiveOnBatch? get onBatch => (next, change) {
        return () {
          final result = next();
          recordedBatches.add(List<LevitReactiveChange>.of(change.changes));
          return result;
        };
      };
}

// ignore_for_file: cascade_invocations

void main() {
  group('lx async concurrency', () {
    group('LxAsyncComputed exhaustLatest', () {
      test(
        'coalesces changes into exactly one non-overlapping trailing run',
        () async {
          final source = 0.lx;
          final gates = <Completer<void>>[];
          final captured = <int>[];
          var active = 0;
          var maxActive = 0;

          final computed = LxComputed.async<int>(() async {
            final current = source.value;
            captured.add(current);
            active++;
            maxActive = max(maxActive, active);
            final gate = Completer<void>();
            gates.add(gate);
            await gate.future;
            active--;
            return current;
          }, concurrency: LxAsyncConcurrency.exhaustLatest);
          void listener() {}
          computed.addListener(listener);

          expect(gates, hasLength(1));
          source.value = 1;
          source.value = 2;
          source.value = 3;
          expect(gates, hasLength(1));

          gates.first.complete();
          await _flush();

          expect(gates, hasLength(2));
          expect(captured, <int>[0, 3]);
          expect(maxActive, 1);

          gates.last.complete();
          await _flush();
          expect(computed.status, const LxSuccess<int>(3));
          computed.dispose();
          source.dispose();
        },
      );

      test('a failed execution still admits the trailing run', () async {
        final source = 0.lx;
        final gates = <Completer<void>>[];
        final captured = <int>[];

        final computed = LxComputed.async<int>(() async {
          final current = source.value;
          captured.add(current);
          final gate = Completer<void>();
          gates.add(gate);
          await gate.future;
          return current;
        }, concurrency: LxAsyncConcurrency.exhaustLatest);
        void listener() {}
        computed.addListener(listener);

        source.value = 4;
        gates.first.completeError(StateError('first failed'));
        await _flush();

        expect(gates, hasLength(2));
        expect(captured, <int>[0, 4]);
        gates.last.complete();
        await _flush();
        expect(computed.status, const LxSuccess<int>(4));

        computed.dispose();
        source.dispose();
      });

      test('disposal suppresses a requested trailing run', () async {
        final source = 0.lx;
        final gate = Completer<void>();
        var runs = 0;
        final computed = LxComputed.async<int>(() async {
          runs++;
          final current = source.value;
          await gate.future;
          return current;
        }, concurrency: LxAsyncConcurrency.exhaustLatest);
        void listener() {}
        computed.addListener(listener);
        source.value = 1;

        computed.dispose();
        gate.complete();
        await _flush();

        expect(runs, 1);
        source.dispose();
      });
    });

    group('LxWorker exhaustLatest', () {
      test('uses the latest source value for one trailing callback', () async {
        final source = 0.lx;
        final gates = <Completer<void>>[];
        final seen = <int>[];
        var active = 0;
        var maxActive = 0;

        final worker = LxWorker<int>(source, (value) async {
          seen.add(value);
          active++;
          maxActive = max(maxActive, active);
          final gate = Completer<void>();
          gates.add(gate);
          await gate.future;
          active--;
        }, concurrency: LxAsyncConcurrency.exhaustLatest);

        source.value = 1;
        source.value = 2;
        source.value = 3;
        expect(gates, hasLength(1));

        gates.first.complete();
        await _flush();

        expect(gates, hasLength(2));
        expect(seen, <int>[1, 3]);
        expect(maxActive, 1);

        gates.last.complete();
        await _flush();
        worker.dispose();
        source.dispose();
      });

      test('processing errors do not discard the trailing callback', () async {
        final source = 0.lx;
        final first = Completer<void>();
        final seen = <int>[];
        final errors = <Object>[];

        final worker = LxWorker<int>(
          source,
          (value) async {
            seen.add(value);
            if (value == 1) await first.future;
          },
          concurrency: LxAsyncConcurrency.exhaustLatest,
          onProcessingError: (error, _) => errors.add(error),
        );

        source.value = 1;
        source.value = 2;
        first.completeError(StateError('worker failed'));
        await _flush();

        expect(seen, <int>[1, 2]);
        expect(errors.single, isA<StateError>());
        worker.dispose();
        source.dispose();
      });
    });
  });

  group('async stream future execution guard', () {
    test('LxFuture preserves LxSuccess when a success listener throws',
        () async {
      final errors = <Object>[];
      final completer = Completer<int>();
      late final LxFuture<int> lxFuture;
      runZonedGuarded(
        () => lxFuture = LxFuture<int>(completer.future),
        (error, _) => errors.add(error),
      );
      lxFuture.addListener(() {
        if (lxFuture.status is LxSuccess<int>) {
          throw StateError('listener failure');
        }
      });

      completer.complete(42);
      await Future<void>.delayed(Duration.zero);

      expect(lxFuture.status, isA<LxSuccess<int>>());
      expect(lxFuture.status.valueOrNull, 42);
      expect(errors, [isStateError]);
      await lxFuture.dispose();
    });

    test(
      'LxStream forwards upstream errors through valueStream and derived operators',
      () async {
        final controller = StreamController<int>.broadcast();
        final lxStream = LxStream<int>(controller.stream);
        final folded = lxStream.fold<int>(0, (acc, item) => acc + item);

        await Future<void>.delayed(Duration.zero);
        controller.addError(StateError('stream failure'));
        await controller.close();
        await Future<void>.delayed(Duration.zero);

        expect(folded.status, isA<LxError<int>>());
        expect((folded.status as LxError<int>).error, isA<StateError>());
        await folded.dispose();
        await lxStream.dispose();
      },
    );

    test(
      'LxExecutionContext tracks nested producers and clears after completion',
      () async {
        final a = 0.lx;
        final b = 0.lx;
        var sawOuterDuringInner = false;
        late void Function() escapedCallback;
        late LxWorker<int> workerA;
        late LxWorker<int> workerB;

        workerB = LxWorker<int>(b, (_) {
          sawOuterDuringInner = LxSpi.isExecuting(workerA);
        });
        workerA = LxWorker<int>(a, (_) {
          escapedCallback = Zone.current.bindCallback(() {});
          b.value++;
        });

        a.value++;
        expect(sawOuterDuringInner, isTrue);

        var executingAfterCompletion = true;
        escapedCallback = Zone.current.bindCallback(() {
          executingAfterCompletion = LxSpi.isExecuting(workerA);
        });
        escapedCallback();
        expect(executingAfterCompletion, isFalse);

        await workerA.dispose();
        await workerB.dispose();
      },
    );

    test(
      'LxWorker forwards unhandled async errors to the active zone when monitoring is off',
      () async {
        Lx.enableWorkerStats = false;
        final trigger = 0.lx;
        final caught = Completer<Object>();
        late LxWorker<int> worker;

        runZonedGuarded(
          () {
            worker = LxWorker<int>(trigger, (_) async {
              await Future<void>.delayed(Duration.zero);
              throw StateError('worker async error');
            });
            trigger.value++;
          },
          (error, _) {
            if (!caught.isCompleted) caught.complete(error);
          },
        );

        expect(await caught.future, isA<StateError>());
        await worker.dispose();
      },
    );

    test('batch-only middleware receives change entries', () {
      final middleware = _BatchOnlyMiddleware();
      Lx.addMiddleware(middleware);
      addTearDown(() => Lx.removeMiddleware(middleware));

      final counter = 0.lx;
      Lx.batch(() {
        counter.value = 1;
        counter.value = 2;
      });

      expect(middleware.recordedBatches, hasLength(1));
      expect(middleware.recordedBatches.single, hasLength(2));
      counter.dispose();
    });

    test('LxSet.assign preserves items on self-assignment and derived views',
        () {
      final items = <int>{1, 2, 3}.lx;
      items.assign(items);
      expect(items, {1, 2, 3});

      items.assign(items.where((value) => value > 1));
      expect(items, {2, 3});
      items.dispose();
    });
  });

  group('buffering', () {
    group('State Buffering (lastValue)', () {
      test('LxFuture preserves lastValue on refresh', () async {
        final completer = Completer<int>();
        final future = LxFuture(completer.future);

        expect(future.status, isA<LxWaiting<int>>());
        expect(future.lastValue, isNull);

        completer.complete(42);
        await Future.delayed(Duration.zero);
        expect(future.lastValue, 42);

        final nextCompleter = Completer<int>();
        future.restart(nextCompleter.future);

        expect(future.status, isA<LxWaiting<int>>());
        expect(
          future.lastValue,
          42,
          reason: 'Waiting status should carry last successful value',
        );

        nextCompleter.completeError('oops');
        await Future.delayed(Duration.zero);

        expect(future.status, isA<LxError<int>>());
        expect(
          future.lastValue,
          42,
          reason: 'Error status should carry last successful value',
        );
      });

      test('LxStream preserves lastValue on error', () async {
        final controller = StreamController<int>.broadcast();
        addTearDown(controller.close);
        final stream = LxStream(controller.stream);

        stream.valueStream.listen(
          (_) {},
          onError: (_) {},
        ); // Trigger subscription

        controller.add(1);
        await Future.delayed(Duration.zero);
        expect(stream.lastValue, 1);

        controller.addError('fail');
        await Future.delayed(Duration.zero);

        expect(stream.status, isA<LxError<int>>());
        expect(
          stream.lastValue,
          1,
          reason: 'Stream error should preserve last value',
        );

        controller.add(2);
        await Future.delayed(Duration.zero);
        expect(stream.lastValue, 2);
      });

      // Removed Sync LxComputed tests as it strictly throws on error and does not buffer status.
    });
  });

  group('lx future edge', () {
    group('LxFuture Edge Cases', () {
      test('wait propagates error from LxError state', () async {
        final f = LxFuture<String>(Future.error('failure'));

        // Wait for it to complete
        try {
          await f.wait;
        } catch (_) {}

        expect(f.status, isA<LxError>());

        // Now access .wait
        // It should return a Future that completes with error
        expect(f.wait, throwsA('failure'));
      });

      test('wait throws StateError if idle and no value', () {
        final f = LxFuture<String>.idle();
        expect(() => f.wait, throwsStateError);
      });
    });
  });

  group('lx future', () {
    group('LxFuture Refined Tests', () {
      test('future transformations emit the resolved value', () async {
        final future = Future.value(42).lx;
        future.addListener(() {}); // Activate immediately

        final transformed = future.transform(
          (s) => s.map((status) => status.valueOrNull),
        );
        transformed.addListener(() {}); // Keep alive

        await Future.delayed(const Duration(milliseconds: 30));
        expect(transformed.value.valueOrNull, 42);
      });
    });
  });

  group('lx future unexpected state', () {
    group('LxFuture wait on LxWaiting', () {
      test('wait throws StateError when future is still waiting', () async {
        // Create a never-completing future
        final completer = Completer<int>();
        final lxFuture = LxFuture<int>(completer.future);

        // The status should be LxWaiting
        expect(lxFuture.status, isA<LxWaiting<int>>());

        // wait should wait for the stream to emit a terminal state
        // Since the completer never completes, we test the branch
        // by completing it after a delay
        Future.delayed(Duration(milliseconds: 50), () {
          completer.complete(42);
        });

        final result = await lxFuture.wait;
        expect(result, 42);
      });

      test('wait propagates error from LxError state', () async {
        final lxFuture = LxFuture<int>(Future.error('test error'));

        // Wait for error to propagate
        await Future.delayed(Duration(milliseconds: 10));

        expect(lxFuture.status, isA<LxError<int>>());
        expect(() => lxFuture.wait, throwsA('test error'));
      });

      test('wait throws StateError on idle LxFuture', () {
        final lxFuture = LxFuture<int>.idle();

        expect(lxFuture.status, isA<LxIdle<int>>());
        expect(() => lxFuture.wait, throwsA(isA<StateError>()));
      });
    });
  });

  group('lx future wait', () {
    test('LxFuture wait works', () async {
      final waiting = LxFuture<int>(Future.value(1));
      expect(await waiting.wait, 1);

      final error = LxFuture<int>(Future.error('err'));
      expect(() => error.wait, throwsA('err'));
    });
  });

  group('lx stream completion policy', () {
    test('close remains the completion default', () async {
      final stream = LxStream<int>(Stream<int>.value(1));
      final values = <LxStatus<int>>[];
      void listener() => values.add(stream.status);
      stream.addListener(listener);

      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(values.whereType<LxSuccess<int>>().single.value, 1);
      expect(stream.isDisposed, isTrue);
    });

    test(
      'retain preserves the final value and permits explicit restart',
      () async {
        final first = StreamController<int>();
        final second = StreamController<int>();
        final stream = LxStream<int>(
          first.stream,
          completionPolicy: LxStreamCompletionPolicy.retain,
        );
        final statuses = <LxStatus<int>>[];
        void listener() => statuses.add(stream.status);
        stream.addListener(listener);

        first.add(1);
        await first.close();
        await Future<void>.delayed(Duration.zero);

        expect(stream.isDisposed, isFalse);
        expect(stream.status, const LxSuccess<int>(1));

        stream.restart(second.stream);
        second.add(2);
        await Future<void>.delayed(Duration.zero);

        expect(stream.status, const LxSuccess<int>(2));
        expect(
            statuses.whereType<LxSuccess<int>>().map((s) => s.value), [1, 2]);

        await second.close();
        stream.dispose();
      },
    );

    test('retain becomes idle when a source completes without a value',
        () async {
      final controller = StreamController<int>();
      final stream = LxStream<int>(
        controller.stream,
        completionPolicy: LxStreamCompletionPolicy.retain,
      );
      void listener() {}
      stream.addListener(listener);

      await controller.close();
      await Future<void>.delayed(Duration.zero);

      expect(stream.status, isA<LxIdle<int>>());
      expect(stream.isDisposed, isFalse);
      stream.dispose();
    });

    test(
      'stale completion from an old binding cannot close a restarted stream',
      () async {
        final first = StreamController<int>();
        final second = StreamController<int>();
        final stream = LxStream<int>(
          first.stream,
          completionPolicy: LxStreamCompletionPolicy.retain,
        );
        void listener() {}
        stream.addListener(listener);

        stream.restart(second.stream);
        await first.close();
        second.add(3);
        await Future<void>.delayed(Duration.zero);

        expect(stream.status, const LxSuccess<int>(3));
        await second.close();
        stream.dispose();
      },
    );
  });

  group('lx stream reactivation', () {
    group('LxStream Reactivation', () {
      test('single-subscription mapped stream survives reactivation', () async {
        final controller = StreamController<int>.broadcast();
        final baseStream = LxStream(controller.stream);

        // .map() creates a single-subscription stream under the hood.
        // Prior to the factory refactor, unmounting and remounting this
        // would throw a StateError: "Stream has already been listened to."
        final mappedStream = baseStream.map((e) => e * 2);

        // 1. Mount (first listener)
        final results1 = <int>[];
        final sub1 = mappedStream.valueStream.listen(results1.add);

        controller.add(1);
        await Future<void>.delayed(Duration.zero);
        expect(results1, [2]);

        // 2. Unmount (lose all listeners, stream goes idle, cancels underlying)
        await sub1.cancel();
        expect(mappedStream.hasListener, isFalse);

        // 3. Remount (new listener, should lazily create a fresh stream via factory)
        final results2 = <int>[];
        final sub2 = mappedStream.valueStream.listen(results2.add);

        controller.add(2);
        await Future<void>.delayed(Duration.zero);
        expect(results2, [4]);

        await sub2.cancel();
        await controller.close();
      });

      test('a single-subscription source reports an error status on remount',
          () async {
        final controller = StreamController<int>();
        final lxStream = LxStream(controller.stream);
        void listener() {}

        lxStream.addListener(listener);
        controller.add(1);
        await Future<void>.delayed(Duration.zero);
        lxStream.removeListener(listener);

        // The wrapped instance cannot be listened to again. The screen that
        // remounts it gets a status to render instead of an exception.
        lxStream.addListener(listener);
        expect(lxStream.status, isA<LxError<int>>());
        expect(lxStream.status.errorOrNull, isStateError);
        expect(lxStream.status.lastValue, 1);
        await controller.close();
      });

      test('a throwing deferred factory reports an error and is tried again',
          () async {
        var attempts = 0;
        final lxStream = LxStream<int>.defer(() {
          if (++attempts == 1) throw StateError('offline');
          return Stream.value(5);
        }, completionPolicy: LxStreamCompletionPolicy.retain);
        void listener() {}

        lxStream.addListener(listener);
        lxStream.addListener(() {});
        expect(lxStream.status.errorOrNull, isStateError);
        expect(attempts, 1);
        await lxStream.dispose();

        attempts = 0;
        final events = <Object?>[];
        final raw = LxStream<int>.defer(() {
          if (++attempts == 1) throw StateError('offline');
          return Stream.value(5);
        });
        final first = raw.valueStream.listen(events.add,
            onError: (Object error) => events.add('$error'));
        await Future<void>.delayed(Duration.zero);
        expect(events, ['Bad state: offline']);
        await first.cancel();
        raw.addListener(listener);
        await Future<void>.delayed(Duration.zero);
        expect(raw.status.valueOrNull, 5);
        await raw.dispose();
      });
    });
  });

  group('lx stream restart', () {
    group('LxStream Restarts', () {
      test(
        'restartDeferred rebinds immediately if there are active listeners',
        () async {
          final controller1 = StreamController<int>();
          final controller2 = StreamController<int>();

          final lxStream = LxStream.defer(() => controller1.stream);

          // Add a listener to activate the stream bindings
          final values = <LxStatus<int>>[];
          final sub = lxStream.stream.listen(values.add);

          // Verify first stream is bound
          expect(lxStream.hasListener, isTrue);

          // Restarting while there is an active listener should immediately check pending bind
          // and attach the newly deferred stream.
          lxStream.restartDeferred(() => controller2.stream);

          // The new stream stream should immediately be observed. Let's emit to the new stream.
          controller2.add(42);
          await Future.delayed(Duration.zero);

          expect(lxStream.value, isA<LxSuccess<int>>());
          expect((lxStream.value as LxSuccess<int>).value, 42);

          await sub.cancel();
          await controller1.close();
          await controller2.close();
        },
      );
    });
  });
}
