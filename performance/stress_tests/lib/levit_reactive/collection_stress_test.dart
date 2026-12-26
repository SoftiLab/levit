import 'package:flutter_test/flutter_test.dart';
import 'package:levit_reactive/levit_reactive.dart';

void main() {
  group('Stress Test: Collections', () {
    test('LxList Bulk Assign - 5M items', () {
      print('[Description] Tests performance of assigning a large list.');
      final list = <int>[].lx;
      final largeData = List.generate(5000000, (i) => i);

      final sw = Stopwatch()..start();
      list.value = largeData;
      sw.stop();

      expect(list.length, 5000000);
      print('Assigned 5M items to LxList in ${sw.elapsedMilliseconds}ms');

      list.dispose();
    });

    test('LxList Mutation Burst - 500k random ops', () {
      print(
        '[Description] Adds, removes the first item and replaces the first item in a 10k-item list.',
      );
      const ops = 500000;

      void burst(List<int> list) {
        for (var i = 0; i < ops; i++) {
          final op = i % 3;
          if (op == 0) {
            list.add(i);
          } else if (op == 1 && list.isNotEmpty) {
            list.removeAt(0);
          } else if (list.isNotEmpty) {
            list[0] = i;
          }
        }
      }

      // Warm up both list types so neither timing includes compilation.
      final warmList = List.generate(10000, (i) => i).lx;
      for (var i = 0; i < 3000; i++) {
        warmList.add(i);
        warmList.removeAt(0);
        warmList[0] = i;
      }
      warmList.dispose();
      final warmPlain = List.generate(10000, (i) => i);
      for (var i = 0; i < 3000; i++) {
        warmPlain.add(i);
        warmPlain.removeAt(0);
        warmPlain[0] = i;
      }

      final list = List.generate(10000, (i) => i).lx;
      final sw = Stopwatch()..start();
      burst(list);
      sw.stop();
      print('LxList: performed $ops mutations in ${sw.elapsedMilliseconds}ms');

      // Removing the first item shifts the whole list, so a plain list sets
      // the floor for this workload.
      final plain = List.generate(10000, (i) => i);
      final baseline = Stopwatch()..start();
      burst(plain);
      baseline.stop();
      print(
        'Baseline plain List: performed $ops mutations in ${baseline.elapsedMilliseconds}ms',
      );

      expect(list.length, plain.length);
      list.dispose();
    });

    test('LxMap Bulk Insert - 1M entries', () {
      print('[Description] Tests mass insertion into LxMap.');
      final map = LxMap<String, int>();
      const count = 1000000;

      final sw = Stopwatch()..start();
      for (var i = 0; i < count; i++) {
        map['key_$i'] = i;
      }
      sw.stop();

      expect(map.length, count);
      print('Inserted $count entries in ${sw.elapsedMilliseconds}ms');

      final plain = <String, int>{};
      final baseline = Stopwatch()..start();
      for (var i = 0; i < count; i++) {
        plain['key_$i'] = i;
      }
      baseline.stop();
      print(
        'Baseline plain Map: inserted $count entries in ${baseline.elapsedMilliseconds}ms',
      );

      // Test clear
      sw.reset();
      sw.start();
      map.clear();
      sw.stop();
      print('Cleared $count entries in ${sw.elapsedMicroseconds}us');

      map.dispose();
    });

    test('LxMap Update Flood - 100k key updates', () {
      print('[Description] Tests rapidly updating existing map values.');
      final map = LxMap<String, int>();
      const keyCount = 100000;

      // Pre-populate
      for (var i = 0; i < keyCount; i++) {
        map['key_$i'] = 0;
      }

      var notifyCount = 0;
      map.addListener(() => notifyCount++);

      final sw = Stopwatch()..start();
      for (var i = 0; i < keyCount; i++) {
        map['key_$i'] = i + 1;
      }
      sw.stop();

      print(
        'Updated $keyCount keys in ${sw.elapsedMilliseconds}ms ($notifyCount notifications)',
      );

      map.dispose();
    });

    test('Collection Computed Propagation', () {
      print('[Description] Tests computed that observes collection changes.');
      final list = <int>[].lx;
      final sum = LxComputed(() => list.fold<int>(0, (a, b) => a + b));

      var computeCount = 0;
      sum.addListener(() => computeCount++);

      final sw = Stopwatch()..start();
      for (var i = 1; i <= 100000; i++) {
        list.add(i);
      }
      final result = sum.value;
      sw.stop();

      // Sum of 1..100000 = 5000050000
      expect(result, 5000050000);
      print(
        'Added 10k items, computed sum=$result in ${sw.elapsedMilliseconds}ms',
      );
      print('Compute notifications: $computeCount');

      list.dispose();
      sum.dispose();
    });
  });
}
