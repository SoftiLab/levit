import 'dart:async';

import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

void main() {
  group('async status extension', () {
    group('Reactive listener extensions and status callbacks', () {
      test('LxVarExtensions.listen creates LxWorker', () {
        final rx = 0.lx;
        var callCount = 0;

        final watch = rx.listen((value) {
          callCount++;
        });

        expect(watch, isA<LxWorker<int>>());

        rx.value = 1;
        expect(callCount, 1);

        watch.dispose();
      });

      test('LxStatusReactiveExtensions.listen with callbacks', () {
        final future = Future.value(42).lx;
        var successCalled = false;
        var waitingCalled = false;

        final watch = future.listen(
          (value) {
            successCalled = true;
            expect(value, 42);
          },
          onWaiting: () {
            waitingCalled = true;
          },
          onError: (error) {
            fail('Should not error');
          },
        );

        expect(watch, isA<LxWorker<LxStatus<int>>>());
        expect(waitingCalled, isFalse);

        // Wait for future to complete
        return Future.delayed(Duration(milliseconds: 50)).then((_) {
          expect(successCalled, isTrue);
          watch.dispose();
        });
      });

      test('LxStatusReactiveExtensions.listen with error callback', () async {
        final future = Future<int>.error('Test error').lx;
        var errorCalled = false;

        final watch = future.listen(
          (value) {
            fail('Should not succeed');
          },
          onError: (error) {
            errorCalled = true;
            expect(error, 'Test error');
          },
        );

        await Future.delayed(Duration(milliseconds: 50));
        expect(errorCalled, isTrue);
        watch.dispose();
      });
    });
  });

  group('retained status', () {
    test(
      'previous nullable success differs from absent data in every status',
      () {
        const success = LxSuccess<String?>(null);
        expect(success.hasLastValue, isTrue);
        expect(LxWaiting<String?>.fromPrevious(success).hasLastValue, isTrue);
        expect(LxIdle<String?>.fromPrevious(success).hasLastValue, isTrue);
        expect(
          LxError<String?>.fromPrevious('offline', null, success).hasLastValue,
          isTrue,
        );
        expect(
          LxWaiting<String?>(),
          isNot(const LxWaiting<String?>.retained(null)),
        );
        expect(LxIdle<String?>(), isNot(const LxIdle<String?>.retained(null)));
        expect(
          LxError<String?>('x'),
          isNot(LxError<String?>.retained('x', null)),
        );
      },
    );
    test('future replacement and failure preserve a successful null', () async {
      final source = LxFuture<String?>(Future.value(null));
      await source.wait;
      expect(source.isSuccess, isTrue);
      expect(source.value, isA<LxSuccess<String?>>());
      final next = Completer<String?>();
      source.restart(next.future);
      expect(source.isSuccess, isFalse);
      expect(source.value.hasLastValue, isTrue);
      final observed = expectLater(source.wait, throwsStateError);
      next.completeError(StateError('offline'));
      await observed;
      expect(source.isSuccess, isFalse);
      expect(source.value, isA<LxError<String?>>());
      expect(source.value.hasLastValue, isTrue);
      await source.dispose();
    });
  });

  group('lx async status wait', () {
    group('LxStatusReactiveExtensions', () {
      test(
        'wait handles consecutive LxWaiting states without throwing StateError',
        () async {
          LxStatus<int> initial = LxWaiting<int>();
          final reactive = initial.lx;

          // Start waiting
          final future = reactive.wait;

          // Emit another waiting (e.g., refresh called)
          reactive.value = LxWaiting<int>();

          // Yield to let the event loop process the await stream.firstWhere
          await Future.delayed(Duration.zero);

          // Emit success
          reactive.value = LxSuccess<int>(42);

          final res = await future;
          expect(res, equals(42));
        },
      );

      test(
        'wait immediately returns value if state is already LxSuccess',
        () async {
          LxStatus<int> initial = LxSuccess<int>(99);
          final reactive = initial.lx;

          final res = await reactive.wait;
          expect(res, equals(99));
        },
      );

      test('wait immediately throws if state is already LxError', () async {
        LxStatus<int> initial = LxError<int>(Exception('Immediate failure'));
        final reactive = initial.lx;

        expect(
          () => reactive.wait,
          throwsA(
            isA<Exception>().having(
              (e) => e.toString(),
              'msg',
              contains('Immediate failure'),
            ),
          ),
        );
      });

      test(
        'wait throws when stream closes before reaching terminal state',
        () async {
          LxStatus<int> initial = LxWaiting<int>();
          final reactive = initial.lx;

          final future = reactive.wait;

          // Close the reactive stream before emitting success or error
          reactive.dispose();

          expect(
            () => future,
            throwsA(
              isA<StateError>().having(
                (e) => e.message,
                'message',
                contains('stream closed unexpectedly'),
              ),
            ),
          );
        },
      );
    });
  });

  group('lx status when', () {
    group('LxStatus when and maybeWhen', () {
      test('dispatches all four states and falls back from idle to waiting',
          () {
        String describe(LxStatus<int> status, {bool includeIdle = true}) =>
            status.when(
              onSuccess: (value) => 'success:$value',
              onWaiting: () => 'waiting',
              onError: (error, stack) => 'error:$error:${stack != null}',
              onIdle: includeIdle ? () => 'idle' : null,
            );

        expect(describe(LxIdle<int>()), 'idle');
        expect(describe(LxIdle<int>(), includeIdle: false), 'waiting');
        expect(describe(LxWaiting<int>()), 'waiting');
        expect(describe(const LxSuccess<int>(42)), 'success:42');
        expect(
          describe(LxError<int>('boom', StackTrace.current)),
          'error:boom:true',
        );
        expect(describe(const LxError<int>('boom')), 'error:boom:false');
      });

      test('maybeWhen invokes matching branch or orElse', () {
        expect(
          const LxSuccess<int>(
            7,
          ).maybeWhen(onSuccess: (value) => value * 2, orElse: () => -1),
          14,
        );
        expect(
          LxWaiting<int>().maybeWhen(
            onSuccess: (value) => value * 2,
            orElse: () => -1,
          ),
          -1,
        );
        expect(
          LxIdle<int>().maybeWhen(onIdle: () => 'idle', orElse: () => 'other'),
          'idle',
        );
        expect(
          const LxError<int>('bad').maybeWhen(
            onError: (error, _) => 'caught:$error',
            orElse: () => 'other',
          ),
          'caught:bad',
        );
      });

      test(
        'LxReadable<LxStatus<T>> extension registers reactive dependencies',
        () {
          final status = LxVar<LxStatus<int>>(LxWaiting<int>());
          final summary = LxComputed(
            () => status.when(
              onSuccess: (value) => 'value:$value',
              onWaiting: () => 'loading',
              onError: (error, _) => 'err:$error',
              onIdle: () => 'idle',
            ),
          );
          final fallback = LxComputed(
            () => status.maybeWhen(
              onSuccess: (value) => 'ok:$value',
              orElse: () => 'pending',
            ),
          );

          expect(summary(), 'loading');
          expect(fallback(), 'pending');

          status.value = const LxSuccess<int>(99);
          expect(summary(), 'value:99');
          expect(fallback(), 'ok:99');

          status.value = const LxError<int>('failed');
          expect(summary(), 'err:failed');
          expect(fallback(), 'pending');

          status.value = LxIdle<int>();
          expect(summary(), 'idle');

          summary.dispose();
          fallback.dispose();
          status.dispose();
        },
      );
    });
  });

  group('status extension', () {
    group('LxStatusReactiveExtensions', () {
      test('works on raw LxVar<LxStatus<T>>', () {
        final statusLx = LxVar<LxStatus<int>>(LxIdle());

        // Initial state (Idle)
        expect(statusLx.isIdle, isTrue);
        expect(statusLx.isWaiting, isFalse);
        expect(statusLx.isSuccess, isFalse);
        expect(statusLx.isError, isFalse);
        expect(statusLx.valueOrNull, isNull);
        expect(statusLx.errorOrNull, isNull);

        // Transition to Waiting
        statusLx.value = LxWaiting();
        expect(statusLx.isIdle, isFalse);
        expect(statusLx.isWaiting, isTrue);
        expect(statusLx.isWaiting, isTrue);

        // Transition to Success
        statusLx.value = const LxSuccess(42);
        expect(statusLx.isWaiting, isFalse);
        expect(statusLx.isSuccess, isTrue);
        expect(statusLx.valueOrNull, 42);
        expect(statusLx.lastValue, 42);

        // Transition to Error
        final error = Exception('oops');
        statusLx.value = LxError(error, StackTrace.empty, 42);
        expect(statusLx.isSuccess, isFalse);
        expect(statusLx.isError, isTrue);
        expect(statusLx.errorOrNull, error);
        expect(statusLx.valueOrNull, isNull);
        expect(statusLx.lastValue, 42); // lastValue persists
      });

      test('works on LxFuture (via inheritance)', () async {
        final completer = Completer<String>();
        final futureLx = LxFuture(completer.future);

        expect(futureLx.isWaiting, isTrue);

        completer.complete('done');
        await Future.delayed(Duration.zero); // Cycle event loop

        expect(futureLx.isSuccess, isTrue);
        expect(futureLx.valueOrNull, 'done');
      });
    });
  });

  group('status', () {
    group('LxStatus/LxFuture', () {
      test('LxFuture.idle starts with idle status', () {
        final future = LxFuture<int>.idle(initial: 0);
        expect(future.valueOrNull, equals(0));
      });
    });
  });
}
