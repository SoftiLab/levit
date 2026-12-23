import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

Future<void> pump() => Future.delayed(Duration.zero);

void main() {
  group('LxComputed.deferred', () {
    test('converts sync computation to async status-wrapped flow', () async {
      final count = 0.lx;
      final deferred = LxComputed.deferred(() => count.value * 2);
      final sub = deferred.stream.listen((_) {});

      expect(deferred.value, isA<LxWaiting<int>>());

      // Wait for execution
      await pump();
      expect(deferred.value, isA<LxSuccess<int>>());
      expect(deferred.value.lastValue, 0);

      count.value = 10;
      await pump();
      expect(deferred.value.lastValue, 20);

      await sub.cancel();
    });

    test('handles errors by wrapping in LxError', () async {
      final shouldFail = false.lx;
      final deferred = LxComputed.deferred(() {
        if (shouldFail.value) throw Exception('sync error');
        return 'ok';
      });
      final sub = deferred.stream.listen((_) {});

      await pump();
      expect(deferred.value, isA<LxSuccess<String>>());

      shouldFail.value = true;
      await pump();
      expect(deferred.value, isA<LxError<String>>());
      expect(
        (deferred.value as LxError).error.toString(),
        contains('sync error'),
      );

      await sub.cancel();
    });

    test('enters waiting when a dependency changes and waiting is enabled',
        () async {
      final count = 0.lx;
      final deferred = LxComputed.deferred(
        () => count.value * 2,
        emitWaitingOnRecompute: true,
      );
      final sub = deferred.stream.listen((_) {});

      expect(deferred.value, isA<LxWaiting<int>>());

      await pump();
      expect(deferred.value, isA<LxSuccess<int>>());

      count.value = 5;
      expect(deferred.value, isA<LxWaiting<int>>());

      await pump();
      expect(deferred.value, isA<LxSuccess<int>>());
      expect(deferred.value.lastValue, 10);

      await sub.cancel();
    });
  });
}
