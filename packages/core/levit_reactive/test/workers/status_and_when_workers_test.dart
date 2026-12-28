import 'dart:async';

import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

class TestReactive<T> extends LxVar<T> {
  TestReactive(super.initial);
}

void main() {
  group('status worker', () {
    group('LxStatus Watchers', () {
      test('watchStatus fires onSuccess', () async {
        final f = LxFuture<int>.idle();
        int? result;

        LxWorker.watchStatus<int>(f, onSuccess: (value) => result = value);

        f.restart(Future.value(42));
        await Future.microtask(() {});
        expect(result, 42);
      });

      test('watchStatus does not fire success for other statuses', () async {
        final f = LxFuture<int>.idle();
        int? result;

        LxWorker.watchStatus<int>(f, onSuccess: (value) => result = value);

        // Transition to Waiting without leaving a dangling real-clock timer.
        final pending = Completer<int>();
        f.restart(pending.future);
        await Future.microtask(() {});
        expect(result, null);
        f.dispose();
      });

      test('watchStatus fires onError', () async {
        final f = LxFuture<int>.idle();
        Object? error;

        LxWorker.watchStatus<int>(f, onError: (e) => error = e);

        f.restart(Future.error('Run failed'));
        await Future.microtask(() {});
        expect(error, 'Run failed');
      });

      test('watchStatus fires onWaiting', () async {
        final f = LxFuture<int>.idle();
        var waiting = false;

        LxWorker.watchStatus<int>(f, onWaiting: () => waiting = true);

        final pending = Completer<int>();
        f.restart(pending.future);
        await Future.microtask(() {});
        expect(waiting, true);
        f.dispose();
      });

      test('watchStatus fires onIdle', () async {
        // Harder to test with LxFuture since it doesn't go back to idle easily
        // Use raw LxVar<LxStatus<int>>
        final s = LxVar<LxStatus<int>>(LxWaiting());
        var idle = false;

        LxWorker.watchStatus<int>(s, onIdle: () => idle = true);

        s.value = LxIdle();
        await Future.microtask(() {});
        expect(idle, true);
      });

      test('dispose cancels subscription', () async {
        final f = LxFuture<int>.idle();
        var count = 0;

        final dispose = LxWorker.watchStatus<int>(f, onSuccess: (_) => count++);

        f.restart(Future.value(1));
        await Future.microtask(() {});
        expect(count, 1);

        dispose.dispose();

        f.restart(Future.value(2));
        await Future.microtask(() {});
        expect(count, 1);
      });

      test('watchStatus fires correct callback', () async {
        final f = LxFuture<int>.idle();
        var log = <String>[];

        LxWorker.watchStatus<int>(
          f,
          onIdle: () => log.add('idle'),
          onWaiting: () => log.add('waiting'),
          onSuccess: (v) => log.add('success: $v'),
          onError: (e) => log.add('error: $e'),
        );

        // Verify transitions.

        f.restart(Future.value(1)); // waiting -> success
        await Future.microtask(() {});
        expect(log, contains('waiting'));
        expect(log.last, 'success: 1');

        log.clear();
        f.restart(Future.error('fail')); // waiting -> error
        await Future.microtask(() {});
        expect(log, contains('waiting'));
        expect(log.last, 'error: fail');
      });
      test('watchStatus dispatches waiting and success callbacks', () async {
        final lx = LxVar<LxStatus<int>>(LxIdle<int>());
        bool successCalled = false;
        bool waitingCalled = false;

        final unwatch = LxWorker.watchStatus<int>(
          lx,
          onSuccess: (v) => successCalled = true,
          onWaiting: () => waitingCalled = true,
        );

        // Transitions
        lx.value = LxWaiting<int>();
        await Future.microtask(() {});
        expect(waitingCalled, true);

        lx.value = const LxSuccess<int>(42);
        await Future.microtask(() {});
        expect(successCalled, true);

        unwatch();
      });
    });
  });

  group('when', () {
    group('watchValue', () {
      test('watching true fires when bool becomes true', () async {
        final flag = false.lx;
        var fired = false;

        LxWorker.watchValue(flag, true, () => fired = true);

        flag.setTrue();
        await Future.microtask(() {});
        expect(fired, true);
      });

      test('watching true does not fire when bool becomes false', () async {
        final flag = true.lx;
        var fired = false;

        LxWorker.watchValue(flag, true, () => fired = true);

        flag.setFalse();
        await Future.microtask(() {});
        expect(fired, false);
      });

      test('watching false fires when bool becomes false', () async {
        final flag = true.lx;
        var fired = false;

        LxWorker.watchValue(flag, false, () => fired = true);

        flag.setFalse();
        await Future.microtask(() {});
        expect(fired, true);
      });

      test('watching false does not fire when bool becomes true', () async {
        final flag = false.lx;
        var fired = false;

        LxWorker.watchValue(flag, false, () => fired = true);

        flag.setTrue();
        await Future.microtask(() {});
        expect(fired, false);
      });

      test('watchValue fires when value matches target', () async {
        final status = 'idle'.lx;
        var fired = false;

        LxWorker.watchValue(status, 'complete', () => fired = true);

        status.value = 'loading';
        await Future.microtask(() {});
        expect(fired, false);

        status.value = 'complete';
        await Future.microtask(() {});
        expect(fired, true);
      });

      test('dispose cancels subscription', () async {
        final flag = false.lx;
        var fireCount = 0;

        final dispose = LxWorker.watchValue(flag, true, () => fireCount++);

        flag.setTrue();
        await Future.microtask(() {});
        expect(fireCount, 1);

        flag.refresh();
        expect(fireCount, 2);
        await dispose.dispose();

        flag.setFalse();
        flag.setTrue();
        await Future.microtask(() {});
        expect(fireCount, 2);
      });
    });
  });

  group('transition helpers', () {
    group('LxWorker transition helpers', () {
      test('onRising fires only on false -> true transitions', () async {
        final flag = false.lx;
        var fireCount = 0;

        final worker = LxWorker.onRising(flag, () => fireCount++);

        flag.value = true;
        flag.value = false;
        flag.value = true;
        await Future<void>.delayed(Duration.zero);

        expect(fireCount, 2);
        worker.dispose();
      });

      test('onFalling fires only on true -> false transitions', () async {
        final flag = true.lx;
        var fireCount = 0;

        final worker = LxWorker.onFalling(flag, () => fireCount++);

        flag.value = false;
        flag.value = true;
        flag.value = false;
        await Future<void>.delayed(Duration.zero);

        expect(fireCount, 2);
        worker.dispose();
      });

      test('onChangeDistinct ignores duplicate notifications', () async {
        final count = 0.lx;
        final values = <int>[];

        final worker = LxWorker.onChangeDistinct(count, values.add);

        count.refresh();
        count.value = 1;
        count.refresh();
        count.value = 2;
        await Future<void>.delayed(Duration.zero);

        expect(values, [1, 2]);
        worker.dispose();
      });
    });

    group('LxWorker timing helpers', () {
      test('debounce emits only final value in burst', () async {
        final query = ''.lx;
        final values = <String>[];

        final worker = LxWorker.debounce(
          query,
          const Duration(milliseconds: 30),
          values.add,
        );

        query.value = 'a';
        query.value = 'ab';
        query.value = 'abc';

        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(values, isEmpty);

        await Future<void>.delayed(const Duration(milliseconds: 35));
        expect(values, ['abc']);
        worker.dispose();
      });

      test('debounce close cancels pending callback', () async {
        final source = 0.lx;
        var fireCount = 0;

        final worker = LxWorker.debounce(
          source,
          const Duration(milliseconds: 30),
          (_) => fireCount++,
        );

        source.value = 1;
        worker.dispose();
        await Future<void>.delayed(const Duration(milliseconds: 40));

        expect(fireCount, 0);
      });

      test(
        'throttle emits leading value then suppresses until window ends',
        () async {
          final source = 0.lx;
          final values = <int>[];

          final worker = LxWorker.throttle(
            source,
            const Duration(milliseconds: 30),
            values.add,
          );

          source.value = 1;
          source.value = 2;
          source.value = 3;
          await Future<void>.delayed(const Duration(milliseconds: 35));
          source.value = 4;
          await Future<void>.delayed(Duration.zero);

          expect(values, [1, 4]);
          worker.dispose();
        },
      );
    });
  });

  group('lx worker convenience watchers', () {
    test('value workers match boolean and integer targets', () {
      final boolRx = TestReactive<bool>(false);
      final intRx = TestReactive<int>(0);

      var trueCount = 0;
      var falseCount = 0;
      var valueCount = 0;

      LxWorker.watchValue(boolRx, true, () => trueCount++);
      LxWorker.watchValue(boolRx, false, () => falseCount++);
      LxWorker.watchValue(intRx, 5, () => valueCount++);

      boolRx.value = true;
      expect(trueCount, 1);
      boolRx.value = false;
      expect(falseCount, 1);

      intRx.value = 3;
      intRx.value = 5;
      expect(valueCount, 1);
    });
  });

  group('lx worker status watcher', () {
    test('LxStatus convenience watcher', () {
      final statusRx = TestReactive<LxStatus<int>>(LxIdle());
      String stage = '';

      LxWorker.watchStatus(
        statusRx,
        onIdle: () => stage = 'idle',
        onWaiting: () => stage = 'waiting',
        onSuccess: (v) => stage = 'success $v',
        onError: (e) => stage = 'error $e',
      );

      statusRx.value = LxWaiting();
      expect(stage, 'waiting');
      statusRx.value = LxSuccess(10);
      expect(stage, 'success 10');
      statusRx.value = LxError('fail');
      expect(stage, 'error fail');
    });
  });
}
