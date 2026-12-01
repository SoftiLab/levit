import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

void main() {
  group('Propagation order by graph depth', () {
    test('every dependent of a shared source is notified once per update', () {
      final source = 0.lx;
      final dependents = [
        for (var i = 0; i < 300; i++) LxComputed(() => source.value + i),
      ];
      final deliveries = List.filled(dependents.length, 0);
      for (var i = 0; i < dependents.length; i++) {
        final index = i;
        dependents[i].addListener(() {
          expect(dependents[index].value, source.value + index);
          deliveries[index]++;
        });
      }

      source.value = 1;
      source.value = 2;

      expect(deliveries, everyElement(2));
      for (final dependent in dependents) {
        dependent.close();
      }
    });

    test('a batch updates many derived values once each', () {
      final sources = [for (var i = 0; i < 50; i++) 0.lx];
      final derived = [
        for (final source in sources) LxComputed(() => source.value * 2),
      ];
      final total = LxComputed(
        () => derived.fold<int>(0, (sum, value) => sum + value.value),
      );
      final totals = <int>[];
      total.addListener(() => totals.add(total.value));

      Lx.batch(() {
        for (final source in sources) {
          source.value = 1;
        }
      });

      expect(totals, [100]);
      total.close();
    });

    test('a value whose inputs grow deeper during an update stays consistent',
        () {
      final source = 0.lx;
      final first = LxComputed(() => source.value + 1);
      final second = LxComputed(() => first.value + 1);
      second.addListener(() {});
      // Reads `second` only once `source` is positive, which makes it deeper.
      final switching = LxComputed(
        () => source.value > 0 ? second.value * 10 : source.value,
      );
      final trigger = LxComputed(() => source.value);
      trigger.addListener(() => switching.value);
      final seen = <int>[];
      switching.addListener(() => seen.add(switching.value));

      source.value = 1;
      expect(switching.value, 30);
      expect(seen.last, 30);

      source.value = 2;
      expect(seen.last, 40);

      for (final value in [switching, trigger, second, first]) {
        value.close();
      }
    });

    test('a very deep chain updates and later shallow updates still work', () {
      final root = 0.lx;
      LxComputed<int> current = LxComputed(() => root.value);
      final chain = [current];
      for (var i = 0; i < 1100; i++) {
        final previous = current;
        current = LxComputed(() => previous.value + 1);
        chain.add(current);
      }
      // Observing every link makes each one a real step in the graph depth.
      for (final link in chain) {
        link.addListener(() {});
      }
      final leafValues = <int>[];
      final leaf = current;
      leaf.addListener(() => leafValues.add(leaf.value));

      root.value = 5;
      root.value = 6;
      expect(leaf.graphDepth, greaterThan(1024));
      expect(leafValues.last, 1106);

      final shallow = 0.lx;
      final doubled = LxComputed(() => shallow.value * 2);
      final doubledValues = <int>[];
      doubled.addListener(() => doubledValues.add(doubled.value));
      shallow.value = 3;
      expect(doubledValues, [6]);

      doubled.close();
      for (final link in chain.reversed) {
        link.close();
      }
    });

    test('a throwing listener does not silence values queued behind it', () {
      final source = 0.lx;
      final first = LxComputed(() => source.value + 1);
      final second = LxComputed(() => source.value + 2);
      var fail = true;
      first.addListener(() {
        if (fail) throw StateError('listener failed');
      });
      final secondValues = <int>[];
      second.addListener(() => secondValues.add(second.value));

      expect(() => source.value = 1, throwsStateError);
      expect(secondValues, [3]);

      // Both values keep notifying on later updates.
      fail = false;
      source.value = 2;
      expect(secondValues, [3, 4]);

      first.close();
      second.close();
    });
  });
}
