import 'package:test/test.dart';
import 'package:levit_reactive/levit_reactive.dart';

void main() {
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
      await dispose.close();

      flag.setFalse();
      flag.setTrue();
      await Future.microtask(() {});
      expect(fireCount, 2);
    });
  });
}
