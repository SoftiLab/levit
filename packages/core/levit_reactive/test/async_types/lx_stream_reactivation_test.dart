import 'dart:async';
import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

// ignore_for_file: cascade_invocations

void main() {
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
      await lxStream.close();

      attempts = 0;
      final events = <Object?>[];
      final raw = LxStream<int>.defer(() {
        if (++attempts == 1) throw StateError('offline');
        return Stream.value(5);
      });
      final first = raw.valueStream
          .listen(events.add, onError: (Object error) => events.add('$error'));
      await Future<void>.delayed(Duration.zero);
      expect(events, ['Bad state: offline']);
      await first.cancel();
      raw.addListener(listener);
      await Future<void>.delayed(Duration.zero);
      expect(raw.status.valueOrNull, 5);
      await raw.close();
    });
  });
}
