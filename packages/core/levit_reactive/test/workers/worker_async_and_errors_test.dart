import 'dart:async';

import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

class _ErrorTrapMiddleware extends LevitReactiveMiddleware {
  final void Function(Object) onError;
  _ErrorTrapMiddleware(this.onError);

  @override
  void Function(Object, StackTrace?, LxReactive?)? get onReactiveError =>
      (e, s, c) => onError(e);
}

class TestReactive<T> extends LxVar<T> {
  TestReactive(super.initial);
}

class TestRejectMiddleware extends LevitReactiveMiddleware {
  @override
  LevitReactiveOnSet? get onSet => (next, reactive, change) => (value) {};
  @override
  LevitReactiveOnBatch? get onBatch =>
      (next, change) => () => throw StateError('Batch rejected');
}

class TestSimpleMiddleware extends LevitReactiveMiddleware {
  final List<LevitReactiveChange> changes = [];
  @override
  LevitReactiveOnSet? get onSet => (next, reactive, change) => (value) {
        next(value);
        changes.add(change);
      };
}

void main() {
  group('processing error', () {
    group('Watcher onProcessingError', () {
      test('catches sync errors via watch', () {
        final s = 0.lx;
        dynamic caughtError;

        LxWorker(
          s,
          (v) {
            if (v == 1) throw 'Sync Error';
          },
          onProcessingError: (e, s) {
            caughtError = e;
          },
        );

        s.value = 1;
        expect(caughtError, 'Sync Error');
      });

      test('traps sync errors if handler missing (via global middleware)', () {
        final s = 0.lx;
        dynamic capturedError;

        // Register temporary middleware to trap the error
        final middleware = _ErrorTrapMiddleware((e) => capturedError = e);
        LevitReactiveMiddleware.add(middleware);
        addTearDown(() => LevitReactiveMiddleware.remove(middleware));

        LxWorker(s, (v) => throw 'Fail');

        // Should not throw, but be trapped
        expect(() => s.value = 1, returnsNormally);
        expect(capturedError, equals('Fail'));
      });

      test('catches async errors via watch', () async {
        final s = 0.lx;
        final completer = Completer<dynamic>();

        LxWorker(
          s,
          (v) async {
            await Future.delayed(Duration.zero);
            throw 'Async Error';
          },
          onProcessingError: (e, s) {
            if (!completer.isCompleted) completer.complete(e);
          },
        );

        s.value = 1;
        expect(await completer.future, 'Async Error');
      });

      test('catches sync errors via watching true', () {
        final s = false.lx;
        dynamic caughtError;

        LxWorker.watchValue(
          s,
          true,
          () => throw 'True Error',
          onProcessingError: (e, s) => caughtError = e,
        );

        s.setTrue();
        expect(caughtError, 'True Error');
      });

      test('catches async errors via watchStatus', () async {
        final s = LxVar<LxStatus<int>>(LxWaiting());
        final completer = Completer<dynamic>();

        LxWorker.watchStatus<int>(
          s,
          onSuccess: (v) async {
            throw 'Success Async Error';
          },
          onProcessingError: (e, s) {
            completer.complete(e);
          },
        );

        s.value = LxSuccess(10);
        expect(await completer.future, 'Success Async Error');
      });
    });
  });

  group('worker failure isolation', () {
    late List<Object> uncaught;
    setUp(() => uncaught = []);

    Future<void> settle() => Future<void>.delayed(Duration.zero);

    Future<void> guarded(Future<void> Function() body) {
      final done = Completer<void>();
      runZonedGuarded(
          () => body().then(done.complete, onError: done.completeError),
          (error, _) => uncaught.add(error));
      return done.future;
    }

    group('A monitored worker whose statistics listener fails', () {
      for (final concurrency in LxAsyncConcurrency.values) {
        test('keeps running synchronous callbacks (${concurrency.name})', () {
          final source = 0.lx;
          final runs = <int>[];
          final worker = LxWorker(source, runs.add,
              enableMonitoring: true, concurrency: concurrency);
          void fail() => throw StateError('statistics');
          worker.addListener(fail);

          expect(() => source.value = 1, throwsStateError);
          worker.removeListener(fail);
          source.value = 2;
          source.value = 3;

          expect(runs, [1, 2, 3]);
          expect(worker.value.runCount, 3);
          expect(worker.value.error, isNull);
        });
      }

      test('keeps running asynchronous callbacks and its trailing value',
          () async {
        await guarded(() async {
          final source = 0.lx;
          final runs = <int>[];
          final worker = LxWorker<int>(source, (value) async {
            await null;
            runs.add(value);
          },
              enableMonitoring: true,
              concurrency: LxAsyncConcurrency.exhaustLatest);
          worker.addListener(() {
            if (worker.value.runCount == 1) throw StateError('finished');
          });

          source.value = 1;
          source.value = 2;
          await settle();
          expect(runs, [1, 2]);
          await worker.close();
        });
        // The first run fails its listener on completion. The trailing run fails
        // it again while its count is still 1.
        expect(uncaught, everyElement(isStateError));
        expect(uncaught, hasLength(2));
      });

      test('passes a failure to start an asynchronous run to the writer',
          () async {
        final source = 0.lx;
        final runs = <int>[];
        final worker = LxWorker<int>(source, (value) async => runs.add(value),
            enableMonitoring: true,
            concurrency: LxAsyncConcurrency.exhaustLatest);
        void fail() => throw StateError('started');
        worker.addListener(fail);

        expect(() => source.value = 1, throwsStateError);
        worker.removeListener(fail);
        await settle();
        source.value = 2;
        await settle();

        expect(runs, [1, 2]);
        await worker.close();
      });
    });

    test('the writer gets the first failure and the trailing value still runs',
        () async {
      await guarded(() async {
        final source = 0.lx;
        final runs = <int>[];
        final worker = LxWorker<int>(source, (value) {
          runs.add(value);
          if (value == 1) source.value = 2;
          throw StateError('run $value');
        }, concurrency: LxAsyncConcurrency.exhaustLatest);

        expect(
            () => source.value = 1,
            throwsA(isA<StateError>()
                .having((error) => error.message, 'message', 'run 1')));
        expect(runs, [1, 2]);
        await worker.close();
      });
      expect(uncaught.map((error) => (error as StateError).message), ['run 2']);
    });

    test('an error handler that fails after an async callback is reported',
        () async {
      await guarded(() async {
        final source = 0.lx;
        final worker = LxWorker<int>(
            source, (_) async => throw StateError('callback'),
            onProcessingError: (_, __) => throw ArgumentError('handler'));
        source.value = 1;
        await settle();
        expect(uncaught, [isArgumentError]);
        await worker.close();
      });
    });

    test('an error handler that fails during close joins the cleanup failure',
        () async {
      await guarded(() async {
        final source = 0.lx;
        final release = Completer<void>();
        final worker = LxWorker<int>(source, (_) async {
          await release.future;
          throw StateError('callback');
        }, onProcessingError: (_, __) => throw ArgumentError('handler'));
        source.value = 1;
        final closing = worker.close();
        release.complete();
        await expectLater(closing, throwsA(isA<LxCleanupException>()));
      });
      expect(uncaught, isEmpty);
    });
  });

  group('lx worker async', () {
    setUp(() => Lx.enableWatchMonitoring = true);
    tearDown(() => Lx.enableWatchMonitoring = false);
    test('LxWorker handles async callbacks', () async {
      final reactive = TestReactive<int>(0);
      bool callbackRun = false;

      final watch = LxWorker(reactive, (val) async {
        await Future.delayed(Duration(milliseconds: 10));
        callbackRun = true;
      });

      reactive.value = 1;
      await Future.delayed(Duration(milliseconds: 100));

      expect(watch.value.isAsync, true);
      expect(watch.value.isProcessing, false);
      expect(watch.value.runCount, 1);
      expect(callbackRun, isTrue);
    });
  });

  group('lx worker async error', () {
    setUp(() => Lx.enableWatchMonitoring = true);
    tearDown(() => Lx.enableWatchMonitoring = false);
    test('LxWorker handles async callback error', () async {
      final reactive = TestReactive<int>(0);
      Object? capturedError;

      final watch = LxWorker(reactive, (val) async {
        await Future.delayed(Duration(milliseconds: 10));
        throw 'Async Error';
      }, onProcessingError: (e, s) => capturedError = e);

      reactive.value = 1;
      await Future.delayed(Duration(milliseconds: 50));

      expect(watch.value.runCount, 1);
      expect(capturedError, 'Async Error');
      expect(watch.value.error, 'Async Error');
    });
  });

  group('lx worker sync error', () {
    setUp(() => Lx.enableWatchMonitoring = true);
    tearDown(() => Lx.enableWatchMonitoring = false);
    test('LxWorker handles synchronous error', () {
      final reactive = TestReactive<int>(0);
      final watch = LxWorker(reactive, (val) => throw 'Sync Error');

      try {
        reactive.value = 1;
      } catch (e) {
        expect(e, 'Sync Error');
      }

      expect(watch.value.runCount, 1);
      expect(watch.value.error, 'Sync Error');
    });

    test('LxWorker uses stream listener when onError is supplied', () async {
      final reactive = TestReactive<int>(0);
      final values = <int>[];
      final watch = LxWorker(reactive, values.add, onError: (_, __) {});

      final emitted = expectLater(reactive.stream, emits(1));
      reactive.value = 1;
      await emitted;

      expect(values, [1]);
      watch.close();
    });
  });

  group('worker exception', () {
    group('LxWorker async exception handling', () {
      test(
        'debounce catches async exceptions and routes to onProcessingError',
        () async {
          final source = 0.lx;
          Object? caughtError;

          LxWorker.debounce(
            source,
            const Duration(milliseconds: 10),
            (value) {
              throw Exception('Debounce async error');
            },
            onProcessingError: (e, st) {
              caughtError = e;
            },
          );

          source.value = 1;

          // Wait for debounce timer + execution
          await Future.delayed(const Duration(milliseconds: 50));

          expect(caughtError, isNotNull);
          expect(caughtError.toString(), contains('Debounce async error'));
        },
      );

      test(
        'throttle catches async exceptions and routes to onProcessingError',
        () async {
          final source = 0.lx;
          Object? caughtError;

          LxWorker.throttle(
            source,
            const Duration(milliseconds: 10),
            (value) {
              throw Exception('Throttle async error');
            },
            onProcessingError: (e, st) {
              caughtError = e;
            },
          );

          source.value = 1;

          // Throttle executes immediately
          expect(caughtError, isNotNull);
          expect(caughtError.toString(), contains('Throttle async error'));
        },
      );

      test(
        'debounce catches async exceptions and routes to global handler if no onProcessingError',
        () async {
          final source = 0.lx;
          Object? caughtError;

          runZonedGuarded(
            () {
              LxWorker.debounce(source, const Duration(milliseconds: 10), (
                value,
              ) {
                throw Exception('Debounce async global error');
              });
              source.value = 1;
            },
            (e, st) {
              caughtError = e;
            },
          );

          // Wait for debounce timer + execution
          await Future.delayed(const Duration(milliseconds: 50));

          expect(caughtError, isNotNull);
          expect(
              caughtError.toString(), contains('Debounce async global error'));
        },
      );

      test(
        'throttle catches async exceptions and routes to global handler if no onProcessingError',
        () async {
          final source = 0.lx;
          Object? caughtError;

          runZonedGuarded(
            () {
              LxWorker.throttle(source, const Duration(milliseconds: 10), (
                value,
              ) {
                throw Exception('Throttle async global error');
              });
              source.value = 2; // Trigger throttle
            },
            (e, st) {
              caughtError = e;
            },
          );

          // Wait a bit to ensure it runs
          await Future.delayed(const Duration(milliseconds: 10));

          expect(caughtError, isNotNull);
          expect(
              caughtError.toString(), contains('Throttle async global error'));
        },
      );
    });
  });

  group('lx worker stat', () {
    test('LxWorkerStat equality and toString', () {
      final stat1 =
          LxWorkerStat(runCount: 1, lastDuration: Duration(seconds: 1));
      expect(stat1.runCount, 1);
      expect(stat1.toString(), contains('runCount: 1'));
    });
  });

  group('lx worker stat copy with', () {
    test(
      'copyWith applies worker count, duration, error, and processing fields',
      () {
        const stat = LxWorkerStat(runCount: 0);

        final s1 = stat.copyWith(runCount: 1);
        expect(s1.runCount, 1);
        expect(s1.toString(), contains('runCount: 1'));

        final s2 = stat.copyWith(
          lastDuration: Duration(seconds: 1),
          totalDuration: Duration(seconds: 1),
          lastRun: DateTime(2023),
          error: 'Err',
          isAsync: true,
          isProcessing: true,
        );

        expect(s2.lastDuration.inSeconds, 1);
        expect(s2.isAsync, true);
        expect(s2.error, 'Err');
      },
    );
  });

  group('lx worker stream listener', () {
    test('LxWorker stream listener', () async {
      final rx = 0.lx;
      var count = 0;
      final watch = LxWorker(rx, (v) => count++);

      rx.value = 1;
      await Future.delayed(Duration.zero);
      expect(count, 1);

      watch.close();
    });
  });
}
