import 'dart:async';

import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

void main() {
  test(
    'inactive LxComputed invalidates pull cache after an active computed dependency deactivates',
    () async {
      final source = 1.lx;
      final middle = LxComputed(() => source.value * 10);
      void noop() {}
      middle.addListener(noop);

      final outer = LxComputed(() => middle.value + 1);
      expect(outer.value, 11);

      middle.removeListener(noop);
      source.value = 2;

      expect(outer.value, 21);
      outer.addListener(noop);
      expect(outer.value, 21);

      outer.removeListener(noop);
      await outer.close();
      await middle.close();
      await source.close();
    },
  );

  test(
    'LxAsyncComputed settles waiters and releases exhaustLatest when listeners throw on sync or async error',
    () async {
      final trigger = 0.lx;
      var failSync = false;
      var failAsync = false;
      final computed = LxComputed.async<int>(
        () {
          final current = trigger.value;
          if (failSync) throw StateError('sync fail');
          if (failAsync) return Future<int>.error(StateError('async fail'));
          return Future<int>.value(current * 2);
        },
        concurrency: LxAsyncConcurrency.exhaustLatest,
      );

      var throwInListener = false;
      computed.addListener(() {
        if (throwInListener) throw StateError('listener boom');
      });
      expect(await computed.wait, 0);

      // Sync error with throwing listener must not wedge exhaustLatest.
      throwInListener = true;
      failSync = true;
      expect(() {
        trigger.value = 1;
      }, throwsStateError);

      throwInListener = false;
      failSync = false;
      trigger.value = 2;
      expect(await computed.wait, 4);

      // Async error with throwing listener still settles waiters.
      throwInListener = true;
      failAsync = true;
      final reported = <Object>[];
      void write(int value) => runZonedGuarded(
          () => trigger.value = value, (error, _) => reported.add(error));
      write(3);
      await expectLater(computed.wait, throwsStateError);

      failAsync = false;
      write(4);
      expect(await computed.wait, 8);
      await Future<void>.delayed(Duration.zero);

      expect(reported, [isStateError, isStateError]);
      await computed.close();
      await trigger.close();
    },
  );

  test(
    'LxAsyncComputed cancels active LxExecutionContext on deactivation and releases exhaustLatest',
    () async {
      final trigger = 0.lx;
      final cancelledSeen = Completer<void>();
      final releaseFirst = Completer<int>();
      var runCount = 0;

      final computed = LxComputed.async<int>(
        () async {
          final current = trigger.value;
          runCount++;
          final ctx = LxExecutionContext.current;
          if (ctx == null) fail('Expected active execution context');
          if (runCount == 1) {
            unawaited(ctx.cancelled.then((_) {
              if (!cancelledSeen.isCompleted) cancelledSeen.complete();
            }));
            return releaseFirst.future;
          }
          return current + 10;
        },
        concurrency: LxAsyncConcurrency.exhaustLatest,
      );

      void listener() {}
      computed.addListener(listener);
      expect(runCount, 1);

      computed.removeListener(listener);
      await cancelledSeen.future;
      releaseFirst.complete(1);
      await Future<void>.delayed(Duration.zero);

      trigger.value = 5;
      expect(await computed.wait, 15);

      await computed.close();
      await trigger.close();
    },
  );

  test(
    'LxAsyncComputed.wait removes keepAlive listener when activation throws synchronously',
    () async {
      final mw = _ThrowingSetMiddleware();
      Lx.addMiddleware(mw);
      addTearDown(() => Lx.removeMiddleware(mw));

      final computed = LxComputed.async<int>(
        () async => 1,
        initial: 0,
        emitWaitingOnRecompute: true,
      );
      expect(() => computed.wait, throwsStateError);
      expect(computed.hasListener, isFalse);
      await computed.close();
    },
  );

  test(
    'LxStream.valueStream binds lazily only when listened to and guards stale emissions on restart',
    () async {
      var listenCount = 0;
      final c1 = StreamController<int>(onListen: () => listenCount++);
      final c2 = StreamController<int>();

      final s = LxStream<int>.defer(() => c1.stream);
      final raw = s.valueStream;
      expect(listenCount, 0);

      final emitted = <int>[];
      s.addListener(() {
        if (s.status case LxSuccess<int>(:final value) when value == 1) {
          s.restart(c2.stream);
        }
      });

      final sub = raw.listen(emitted.add);
      expect(listenCount, 1);

      c1.add(1);
      await Future<void>.delayed(Duration.zero);
      expect(emitted, isEmpty);

      c2.add(2);
      await Future<void>.delayed(Duration.zero);
      expect(emitted, [2]);

      await sub.cancel();
      await s.close();
      await c1.close();
      await c2.close();
    },
  );

  test(
    'LxFuture.restart with the same Future instance delivers only the latest epoch',
    () async {
      final completer = Completer<int>();
      final lxFuture = LxFuture<int>(completer.future);
      var successEvents = 0;
      lxFuture.addListener(() {
        if (lxFuture.status is LxSuccess<int>) successEvents++;
      });

      lxFuture.restart(completer.future);
      completer.complete(7);
      await Future<void>.delayed(Duration.zero);

      expect(successEvents, 1);
      await lxFuture.close();
    },
  );

  test(
    'LxWorker ignores LxCancelledException in sync onProcessingError and handles deep sync exhaustLatest iteratively',
    () async {
      final source = 0.lx;
      final errors = <Object>[];
      final worker = LxWorker<int>.withContext(
        source,
        (value, ctx) {
          if (value == -1) throw const LxCancelledException();
          if (value > 0 && value < 300) {
            source.value = value + 1;
          }
        },
        concurrency: LxAsyncConcurrency.exhaustLatest,
        onProcessingError: (e, _) => errors.add(e),
      );

      source.value = -1;
      expect(errors, isEmpty);

      source.value = 1;
      expect(source.value, 300);

      await worker.close();
      await source.close();
    },
  );
}

final class _ThrowingSetMiddleware extends LevitReactiveMiddleware {
  @override
  LevitReactiveOnSet? get onSet => (_, __, ___) => (_) {
        throw StateError('middleware rejected set');
      };
}
