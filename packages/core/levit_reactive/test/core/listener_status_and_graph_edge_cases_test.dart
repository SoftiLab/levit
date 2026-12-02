import 'dart:async';

import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

final class _ListenerAndGraphObserver extends LevitReactiveMiddleware {
  int adds = 0;
  int removes = 0;
  final List<List<LxReactive>> graphs = [];

  @override
  void Function(LxReactive, LxListenerContext?)? get startedListening =>
      (_, __) => adds++;

  @override
  void Function(LxReactive, LxListenerContext?)? get stoppedListening =>
      (_, __) => removes++;

  @override
  void Function(LxReactive, List<LxReactive>)? get onGraphChange =>
      (_, deps) => graphs.add(List<LxReactive>.from(deps));
}

void main() {
  test(
    'addListener and removeListener only emit middleware hooks on actual membership changes',
    () async {
      final observer = _ListenerAndGraphObserver();
      Lx.addMiddleware(observer);
      addTearDown(() => Lx.removeMiddleware(observer));

      final count = 0.lx;
      void listenerA() {}
      void listenerB() {}

      count.addListener(listenerA);
      count.addListener(listenerA); // duplicate single
      expect(observer.adds, 1);

      count.addListener(listenerB);
      count.addListener(listenerB); // duplicate in set
      expect(observer.adds, 2);

      count.removeListener(() {}); // absent
      expect(observer.removes, 0);

      count.removeListener(listenerA);
      count.removeListener(listenerA); // already removed
      expect(observer.removes, 1);

      count.removeListener(listenerB);
      count.removeListener(listenerB); // already empty
      expect(observer.removes, 2);

      await count.close();
    },
  );

  test(
    'LxList.last on an empty list throws without observing index -1',
    () async {
      final list = <int>[].lx;
      final observer = _ListenerAndGraphObserver();
      Lx.addMiddleware(observer);
      addTearDown(() => Lx.removeMiddleware(observer));

      final computed = LxComputed<int>(() {
        try {
          return list.last;
        } on StateError {
          return -99;
        }
      });
      void listener() {}
      computed.addListener(listener);
      expect(computed.value, -99);

      // Adding a first element updates length -> recomputes to 7 cleanly.
      list.add(7);
      expect(computed.value, 7);

      computed.removeListener(listener);
      await computed.close();
      await list.close();
    },
  );

  test(
    'LxStatus.wait preserves stack trace on async error and LxStatus equality is symmetric across generic types',
    () async {
      final statusVar = LxVar<LxStatus<int>>(LxWaiting<int>());
      final originStack = StackTrace.fromString('#0 origin_marker');

      final waitFuture = statusVar.wait;
      scheduleMicrotask(() {
        statusVar.value = LxError<int>(StateError('async boom'), originStack);
      });

      StackTrace? caughtStack;
      try {
        await waitFuture;
        fail('Expected waitFuture to throw');
      } on StateError catch (_, st) {
        caughtStack = st;
      }
      expect(caughtStack.toString(), contains('origin_marker'));

      // Also test LxError with null stackTrace path.
      final noStackVar = LxVar<LxStatus<int>>(LxWaiting<int>());
      final noStackFuture = noStackVar.wait;
      scheduleMicrotask(() {
        noStackVar.value = LxError<int>(StateError('no stack'));
      });
      await expectLater(noStackFuture, throwsStateError);

      // Generic equality must be symmetric and consistent with hashCode.
      const LxStatus<num> numIdle = LxIdle<num>.retained(1);
      const LxStatus<int> intIdle = LxIdle<int>.retained(1);
      expect(numIdle == intIdle, isFalse);
      expect(intIdle == numIdle, isFalse);

      const LxStatus<num> numWaiting = LxWaiting<num>.retained(1);
      const LxStatus<int> intWaiting = LxWaiting<int>.retained(1);
      expect(numWaiting == intWaiting, isFalse);
      expect(intWaiting == numWaiting, isFalse);

      const LxStatus<num> numSuccess = LxSuccess<num>(1);
      const LxStatus<int> intSuccess = LxSuccess<int>(1);
      expect(numSuccess == intSuccess, isFalse);
      expect(intSuccess == numSuccess, isFalse);

      const LxStatus<num> numErr = LxError<num>('e');
      const LxStatus<int> intErr = LxError<int>('e');
      expect(numErr == intErr, isFalse);
      expect(intErr == numErr, isFalse);

      await statusVar.close();
      await noStackVar.close();
    },
  );

  test(
    'maybeNotifyGraphChange emits when dependencies drop to empty and when restored',
    () async {
      final observer = _ListenerAndGraphObserver();
      Lx.addMiddleware(observer);
      addTearDown(() => Lx.removeMiddleware(observer));

      final dep = 1.lx;
      var readDep = true;
      final computed = LxComputed<int>(() => readDep ? dep.value : 0);
      void listener() {}
      computed.addListener(listener);
      expect(observer.graphs.last, [dep]);

      // Transition from [dep] -> [].
      readDep = false;
      computed.refresh();
      expect(observer.graphs.last, isEmpty);

      // Transition back from [] -> [dep].
      readDep = true;
      computed.refresh();
      expect(observer.graphs.last, [dep]);

      computed.removeListener(listener);
      await computed.close();
      await dep.close();
    },
  );
}
