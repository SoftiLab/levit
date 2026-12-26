import 'package:flutter_test/flutter_test.dart';
import 'package:levit_reactive/levit_reactive.dart';

void main() {
  group('Stress Test: Watchers (LxWorker)', () {
    test('LxWorker Subscribe/Unsubscribe Churn - 10k cycles', () {
      print(
        '[Description] Tests efficiency of creating and disposing LxWorker subscriptions.',
      );
      final source = 0.lx;
      const cycles = 10000;

      final sw = Stopwatch()..start();
      for (var i = 0; i < cycles; i++) {
        final watcher = LxWorker(source, (_) {});
        watcher.dispose();
      }
      sw.stop();

      final opsPerMs = cycles / sw.elapsedMilliseconds;
      print(
        'Performed $cycles LxWorker create/dispose cycles in ${sw.elapsedMilliseconds}ms (${opsPerMs.toStringAsFixed(0)} ops/ms)',
      );

      source.dispose();
    });

    test('LxWorker Callback Flood - 100k rapid updates', () async {
      print(
        '[Description] Tests LxWorker callback performance under flood conditions.',
      );
      final source = (-1).lx;
      const updates = 100000;

      var callbackCount = 0;
      final watcher = LxWorker(source, (_) => callbackCount++);

      final sw = Stopwatch()..start();
      for (var i = 0; i < updates; i++) {
        source.value = i;
      }
      sw.stop();

      print('Flooded $updates updates in ${sw.elapsedMilliseconds}ms');
      print('Callback invocations: $callbackCount');

      expect(callbackCount, updates);

      watcher.dispose();
      source.dispose();
    });

    test('boolean value workers count alternating notifications', () async {
      print('[Description] Tests boolean watchers under rapid toggling.');
      final flag = false.lx;
      const toggles = 10000;

      var trueCount = 0;
      var falseCount = 0;

      final trueWatcher = LxWorker.watchValue(flag, true, () => trueCount++);
      final falseWatcher = LxWorker.watchValue(flag, false, () => falseCount++);

      final sw = Stopwatch()..start();
      for (var i = 0; i < toggles; i++) {
        flag.value = !flag.value;
      }
      sw.stop();

      print('Toggled $toggles times in ${sw.elapsedMilliseconds}ms');
      print(
        'Matching notifications: $trueCount true, $falseCount false',
      );

      expect(trueCount, toggles ~/ 2);
      expect(falseCount, toggles ~/ 2);

      trueWatcher.dispose();
      falseWatcher.dispose();
      flag.dispose();
    });
  });
}
