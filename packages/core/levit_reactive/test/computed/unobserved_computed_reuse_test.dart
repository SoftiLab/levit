import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

void main() {
  group('Unobserved LxComputed reads', () {
    test('reuse the constructor value while dependencies are unchanged', () {
      final source = 1.lx;
      var runs = 0;
      final doubled = LxComputed(() {
        runs++;
        return source.value * 2;
      });

      expect(doubled.value, 2);
      expect(doubled.value, 2);
      expect(runs, 1);

      source.value = 4;
      expect(doubled.value, 8);
      expect(doubled.value, 8);
      expect(runs, 2);
    });

    test('building a chain computes each link once', () {
      final source = 0.lx;
      var runs = 0;
      LxComputed<int> current = LxComputed(() {
        runs++;
        return source.value;
      });
      for (var i = 1; i < 200; i++) {
        final previous = current;
        current = LxComputed(() {
          runs++;
          return previous.value + 1;
        });
      }

      expect(runs, 200);
      expect(current.value, 199);
      expect(runs, 200);

      source.value = 10;
      expect(current.value, 209);
      expect(runs, 400);
    });

    test('an observed computed still updates through an unobserved one', () {
      final source = 1.lx;
      final inner = LxComputed(() => source.value + 1);
      final outer = LxComputed(() => inner.value * 10);
      final seen = <int>[];
      outer.addListener(() => seen.add(outer.value));

      expect(outer.value, 20);
      source.value = 2;
      expect(outer.value, 30);
      expect(seen, contains(30));
      source.value = 3;
      expect(outer.value, 40);

      outer.close();
      inner.close();
    });

    test('see the latest value of an observed computed dependency', () {
      final source = 1.lx;
      final observed = LxComputed(() => source.value + 1);
      observed.addListener(() {});
      var runs = 0;
      final reader = LxComputed(() {
        runs++;
        return observed.value * 2;
      });

      expect(reader.value, 4);
      expect(runs, 1);

      source.value = 5;
      expect(reader.value, 12);
      expect(runs, 2);
      expect(reader.value, 12);
      expect(runs, 2);

      observed.close();
    });

    test('follow conditional dependencies after a branch change', () {
      final useFirst = true.lx;
      final first = 'a'.lx;
      final second = 'b'.lx;
      var runs = 0;
      final selected = LxComputed(() {
        runs++;
        return useFirst.value ? first.value : second.value;
      });

      expect(selected.value, 'a');
      useFirst.value = false;
      expect(selected.value, 'b');
      expect(runs, 2);

      first.value = 'changed';
      expect(selected.value, 'b');
      expect(runs, 2);

      second.value = 'c';
      expect(selected.value, 'c');
      expect(runs, 3);
    });

    test('a listener added after unobserved reads sees the latest value', () {
      final source = 1.lx;
      final doubled = LxComputed(() => source.value * 2);

      source.value = 2;
      expect(doubled.value, 4);
      source.value = 3;
      expect(doubled.value, 6);

      doubled.addListener(() {});
      expect(doubled.value, 6);
      source.value = 4;
      expect(doubled.value, 8);

      doubled.close();
    });

    test('refresh recomputes after a non-reactive input changes', () {
      var external = 1;
      final value = LxComputed(() => external);

      external = 2;
      expect(value.value, 1);

      value.refresh();
      expect(value.value, 2);
    });

    test('retry the computation after it throws', () {
      final source = 0.lx;
      var shouldThrow = false;
      var runs = 0;
      final value = LxComputed(() {
        runs++;
        if (shouldThrow) throw StateError('failed');
        return source.value;
      });

      shouldThrow = true;
      source.value = 1;
      expect(() => value.value, throwsStateError);
      expect(() => value.value, throwsStateError);
      expect(runs, 3);

      shouldThrow = false;
      expect(value.value, 1);
      expect(value.value, 1);
      expect(runs, 4);
    });

    test('recompute after a dependency closes', () async {
      final source = 1.lx;
      var runs = 0;
      final value = LxComputed(() {
        runs++;
        return source.value;
      });

      await source.close();
      expect(value.value, 1);
      expect(runs, 2);
    });

    test('collection entry reads recompute after the collection changed',
        () async {
      final items = [1, 2, 3].lx;
      var runs = 0;
      final count = LxComputed(() {
        runs++;
        return items.length;
      });

      expect(count.value, 3);
      expect(count.value, 3);
      expect(runs, 1);

      items.add(4);
      expect(count.value, 4);
      expect(count.value, 4);
      expect(runs, 2);
      await null;
      expect(items.observedChannelCount, 0);
    });

    test('report an observed dependency error and recover after it clears', () {
      final source = 1.lx;
      final observed = LxComputed(() {
        if (source.value < 0) throw StateError('negative');
        return source.value;
      });
      observed.addListener(() {});
      final reader = LxComputed(() => observed.value + 1);

      expect(reader.value, 2);
      source.value = -1;
      expect(() => reader.value, throwsStateError);

      source.value = 3;
      expect(reader.value, 4);

      observed.close();
    });

    test('a computed built on one tracks collection reads it found later', () {
      final includeItems = false.lx;
      final items = [1, 2].lx;
      final inner = LxComputed(
        () => includeItems.value ? items.length : 0,
      );
      includeItems.value = true;

      final outer = LxComputed(() => inner.value + 100);
      outer.addListener(() {});
      expect(outer.value, 102);

      items.add(3);
      expect(outer.value, 103);

      outer.close();
      inner.close();
    });

    test('an observed computed recomputes unobserved inputs it reads', () {
      final source = 1.lx;
      var innerRuns = 0;
      final inner = LxComputed(() {
        innerRuns++;
        return source.value + 1;
      });
      final outer = LxComputed(() => inner.value * 10);
      outer.addListener(() {});

      expect(outer.value, 20);
      final runsBeforeChange = innerRuns;
      source.value = 2;
      expect(outer.value, 30);
      expect(innerRuns, runsBeforeChange + 1);

      outer.close();
      inner.close();
    });

    test('inputs that change before every read still give fresh values', () {
      final source = 0.lx;
      var runs = 0;
      final doubled = LxComputed(() {
        runs++;
        return source.value * 2;
      });

      for (var i = 1; i <= 100; i++) {
        source.value = i;
        expect(doubled.value, i * 2);
      }

      // Once the inputs settle, repeated reads reuse the value again.
      for (var i = 0; i < 40; i++) {
        expect(doubled.value, 200);
      }
      final settledRuns = runs;
      expect(doubled.value, 200);
      expect(doubled.value, 200);
      expect(runs, settledRuns);
    });

    test('whole-collection reads are reused until the collection changes', () {
      final items = [1, 2, 3].lx;
      var runs = 0;
      final total = LxComputed(() {
        runs++;
        return items.value.fold<int>(0, (sum, item) => sum + item);
      });

      expect(total.value, 6);
      expect(total.value, 6);
      expect(runs, 1);

      items.add(4);
      expect(total.value, 10);
      expect(runs, 2);
    });
  });
}
