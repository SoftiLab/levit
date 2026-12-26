import 'dart:async';

import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

Future<void> _flush() async {
  await Future<void>.delayed(Duration.zero);
  await Future.microtask(() {});
}

void main() {
  group('LxAsyncComputed core behavior and memoization', () {
    test('computes initial value asynchronously via Completer', () async {
      final count = 10.lx;
      final gate = Completer<int>();
      final doubled = LxComputed.async(() async {
        final v = count.value;
        return (await gate.future) + v * 2;
      });
      addTearDown(doubled.dispose);

      expect(doubled.status, isA<LxWaiting<int>>());
      expect(doubled.isWaiting, isTrue);
      expect(doubled.isWaiting, isTrue);

      final sub = doubled.stream.listen((_) {});
      addTearDown(sub.cancel);
      expect(doubled.value, isA<LxWaiting<int>>());

      gate.complete(0);
      await _flush();

      expect(doubled.isSuccess, isTrue);
      expect(doubled.requireValue, 20);
      expect(doubled.valueOrNull, 20);
      expect(doubled.toString(), contains('LxComputed.async'));
    });

    test(
        'recomputes when dependency changes and preserves stale value unless emitWaitingOnRecompute',
        () async {
      final source = 10.lx;
      var gate = Completer<void>();
      var computeCount = 0;

      final c = LxComputed.async(() async {
        final val = source.value;
        computeCount++;
        await gate.future;
        return val * 2;
      });
      addTearDown(c.dispose);

      final sub = c.stream.listen((_) {});
      addTearDown(sub.cancel);

      gate.complete();
      await _flush();
      expect(c.requireValue, 20);
      expect(computeCount, 1);

      gate = Completer<void>();
      source.value = 20;
      expect(c.isSuccess, isTrue);
      expect(c.isWaiting, isFalse);
      expect(c.requireValue, 20);

      gate.complete();
      await _flush();
      expect(c.requireValue, 40);
      expect(computeCount, 2);
    });

    test(
        'does not notify when resolved value is equal, including custom equals',
        () async {
      final source = 10.lx;
      var computeCount = 0;
      var notifyCount = 0;

      final c = LxComputed.async<int>(() async {
        final val = source.value;
        computeCount++;
        return val % 2;
      });
      addTearDown(c.dispose);

      final sub = c.stream.listen((_) {});
      addTearDown(sub.cancel);
      await _flush();
      expect(computeCount, 1);

      c.addListener(() => notifyCount++);
      final initialNotifies = notifyCount;

      source.value = 12;
      await _flush();
      expect(computeCount, 2);
      expect(notifyCount, initialNotifies);

      final text = 'hello'.lx;
      final byLength = LxComputed.async(
        () async => text.value.length,
        equals: (a, b) => a == b,
      );
      addTearDown(byLength.dispose);
      final sub2 = byLength.stream.listen((_) {});
      addTearDown(sub2.cancel);
      await _flush();
      expect(byLength.requireValue, 5);

      text.value = 'world';
      await _flush();
      expect(byLength.requireValue, 5);

      text.value = 'hi';
      await _flush();
      expect(byLength.requireValue, 2);
    });

    test(
        'equal result clears waiting status when emitWaitingOnRecompute is true',
        () async {
      final source = 0.lx;
      var gate = Completer<void>();
      final c = LxComputed.async(() async {
        final val = source.value;
        await gate.future;
        return 42 + (val * 0);
      }, emitWaitingOnRecompute: true);
      addTearDown(c.dispose);

      final sub = c.stream.listen((_) {});
      addTearDown(sub.cancel);
      gate.complete();
      await _flush();
      expect(c.requireValue, 42);

      gate = Completer<void>();
      source.value = 1;
      expect(c.isWaiting, isTrue);

      gate.complete();
      await _flush();
      expect(c.isSuccess, isTrue);
      expect(c.requireValue, 42);
    });

    test('discards superseded in-flight results deterministically', () async {
      final count = 1.lx;
      final firstGate = Completer<void>();
      final secondGate = Completer<void>();
      final results = <int>[];

      final doubled = LxComputed.async(() async {
        final currentVal = count.value;
        if (currentVal == 1) {
          await firstGate.future;
        } else {
          await secondGate.future;
        }
        return currentVal * 2;
      });
      addTearDown(doubled.dispose);

      final sub = doubled.stream.listen((status) {
        if (status is LxSuccess<int>) results.add(status.value);
      });
      addTearDown(sub.cancel);

      await _flush();
      count.value = 5;
      secondGate.complete();
      await _flush();
      firstGate.complete();
      await _flush();

      expect(results, [10]);
      expect(doubled.valueOrNull, 10);
    });

    test(
        'handles sync and async errors, preserves lastValue, and exposes stack trace',
        () async {
      final syncErr = LxComputed.async<int>(() => throw 'sync error');
      addTearDown(syncErr.dispose);
      final subSync = syncErr.stream.listen((_) {});
      addTearDown(subSync.cancel);
      await _flush();
      expect(syncErr.value, isA<LxError<int>>());
      expect(syncErr.errorOrNull, 'sync error');

      final shouldFail = false.lx;
      final computed = LxComputed.async<int>(() async {
        final fail = shouldFail.value;
        if (fail) throw 'async fail';
        return 42;
      });
      addTearDown(computed.dispose);
      final sub = computed.stream.listen((_) {});
      addTearDown(sub.cancel);

      await _flush();
      expect(computed.requireValue, 42);

      shouldFail.value = true;
      await _flush();
      expect(computed.isError, isTrue);
      expect(computed.errorOrNull, 'async fail');
      expect(computed.stackTraceOrNull, isNotNull);
      expect(computed.lastValue, 42);
    });

    test('manual refresh, listener removal, and close invalidate pending work',
        () async {
      int run = 0;
      final asyncVal = LxComputed.async(() async => ++run);
      addTearDown(asyncVal.dispose);

      var listenerCalls = 0;
      void listener() => listenerCalls++;
      asyncVal.addListener(listener);
      final sub = asyncVal.stream.listen((_) {});
      addTearDown(sub.cancel);

      await _flush();
      expect(asyncVal.valueOrNull, 1);
      expect(listenerCalls, greaterThan(0));

      asyncVal.removeListener(listener);
      final callsBeforeRefresh = listenerCalls;
      asyncVal.refresh();
      await _flush();
      expect(asyncVal.valueOrNull, 2);
      expect(listenerCalls, callsBeforeRefresh);

      final pending = Completer<int>();
      final closing = LxComputed.async(() => pending.future);
      final s2 = closing.stream.listen((_) {});
      addTearDown(s2.cancel);
      final closeFuture = closing.dispose();
      pending.complete(42);
      await closeFuture;
      await _flush();
      expect(closing.status, isA<LxWaiting<int>>());
    });

    test(
        'LxComputed and LxComputed.async create sync and async computed values',
        () async {
      final count = 1.lx;
      final doubled = LxComputed(() => count.value * 2);
      expect(doubled, isA<LxComputed<int>>());
      expect(doubled.value, 2);
      count.value = 5;
      expect(doubled.value, 10);

      var gate = Completer<void>();
      final asyncDoubled = LxComputed.async(() async {
        final v = count.value;
        await gate.future;
        return v * 2;
      });
      addTearDown(asyncDoubled.dispose);

      expect(asyncDoubled, isA<LxAsyncComputed<int>>());
      asyncDoubled.addListener(() {});
      expect(asyncDoubled.status, isA<LxWaiting<int>>());

      gate.complete();
      await _flush();
      expect(asyncDoubled.status, isA<LxSuccess<int>>());
      expect(asyncDoubled.status.valueOrNull, 10);

      gate = Completer<void>();
      count.value = 6;
      gate.complete();
      await _flush();
      expect(asyncDoubled.status.valueOrNull, 12);
    });

    test(
        'async computed subclasses can initialize through the base constructor',
        () {
      final computed = _TestAsyncComputed();
      expect(computed, isA<LxAsyncComputed<int>>());
    });
  });
}

class _TestAsyncComputed extends LxAsyncComputed<int> {
  _TestAsyncComputed() : super(() async => 0);

  @override
  LxStatus<int> get status => LxIdle();

  @override
  bool get hasListener => false;

  @override
  void refresh() {}

  @override
  Future<void> dispose() async {}

  @override
  LxStatus<int> get value => status;

  @override
  Stream<LxStatus<int>> get stream => const Stream.empty();

  @override
  Function() addListener(void Function() listener) => () {};

  @override
  void removeListener(void Function() listener) {}

  @override
  LxStream<R> transform<R>(
    Stream<R> Function(Stream<LxStatus<int>> stream) transformer,
  ) {
    throw UnimplementedError();
  }

  @override
  String? name;

  @override
  String? ownerId;
}
