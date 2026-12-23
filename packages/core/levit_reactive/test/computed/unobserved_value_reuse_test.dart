import 'dart:math';

import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

void main() {
  group('A computed value without listeners', () {
    test('runs once per change when an observed value reads it repeatedly', () {
      final source = 1.lx;
      var runs = 0;
      final filtered = LxComputed(() {
        runs++;
        return [source.value, source.value + 1];
      });
      final summary = LxComputed(
        () => '${filtered.value.length} from ${filtered.value.first} '
            'to ${filtered.value.last}',
      );
      summary.addListener(() {});
      expect(summary.value, '2 from 1 to 2');

      runs = 0;
      source.value = 5;

      expect(summary.value, '2 from 5 to 6');
      expect(runs, 1);
    });

    for (final observed in [true, false]) {
      test('runs once in a deep diamond (observed: $observed)', () {
        const depth = 16;
        final source = 1.lx;
        var runs = 0;
        LxReadable<int> top = source;
        for (var i = 0; i < depth; i++) {
          final previous = top;
          final left = LxComputed(() => previous.value + 1);
          final right = LxComputed(() => previous.value + 2);
          top = LxComputed(() {
            runs++;
            return (left.value + right.value) % 1000;
          });
        }
        if (observed) top.addListener(() {});
        expect(top.value, isNonNegative);

        for (var write = 2; write < 5; write++) {
          runs = 0;
          source.value = write;
          expect(top.value, isNonNegative);
          expect(runs, depth);
        }
      });
    }

    test('is shared by readers of single collection entries', () {
      final items = [1, 2].lx;
      var runs = 0;
      final sum = LxComputed(() {
        runs++;
        return items[0] + items[1];
      });
      final doubled = LxComputed(() => sum.value + sum.value);
      doubled.addListener(() {});
      expect(doubled.value, 6);

      runs = 0;
      items[1] = 5;
      expect(doubled.value, 12);
      expect(runs, 1);

      // Without an observer, reads leave no observation channel behind.
      final channels = items.observedChannelCount;
      expect(sum.value, 6);
      expect(items.observedChannelCount, channels);
    });

    test('stays current when it starts reading a collection entry', () {
      final items = [1, 2].lx;
      final showsFirst = false.lx;
      final label = LxComputed(
        () => showsFirst.value ? 'first ${items[0]}' : 'hidden',
      );
      expect(label.value, 'hidden');

      showsFirst.value = true;
      expect(label.value, 'first 1');
      final channels = items.observedChannelCount;
      items[0] = 7;
      expect(label.value, 'first 7');
      expect(items.observedChannelCount, channels);

      showsFirst.value = false;
      expect(label.value, 'hidden');
    });

    test('is shared and tracked by an async computation after an await',
        () async {
      final source = 1.lx;
      var runs = 0;
      final shared = LxComputed(() {
        runs++;
        return source.value * 10;
      });
      final loaded = LxComputed.async(() async {
        await null;
        return shared.value + shared.value;
      });
      loaded.addListener(() {});
      await pumpEventQueue();
      expect(loaded.value.valueOrNull, 20);

      runs = 0;
      source.value = 2;
      await pumpEventQueue();

      expect(loaded.value.valueOrNull, 40);
      expect(runs, 1);
      await loaded.close();
    });

    test('runs again for its readers after an explicit refresh', () {
      var external = 1;
      final value = LxComputed(() => external);
      final reader = LxComputed(() => value.value + value.value);
      reader.addListener(() {});
      expect(reader.value, 2);

      external = 4;
      value.refresh();

      expect(reader.value, 8);
    });

    test('lets its reader recover when an observed input fails', () {
      final source = 1.lx;
      final checked = LxComputed(
        () => source.value < 0 ? throw StateError('negative') : source.value,
      );
      checked.addListener(() {});
      final shared = LxComputed(() => checked.value * 2);
      final reader = LxComputed(() => shared.value + shared.value);
      reader.addListener(() {});
      expect(reader.value, 4);

      source.value = -1;
      expect(() => reader.value, throwsStateError);
      expect(() => shared.value, throwsStateError);

      source.value = 3;
      expect(reader.value, 12);
      expect(shared.value, 6);
    });

    test('keeps the entries it read before an error observed', () {
      final items = [1, 7].lx;
      final shared = LxComputed(
        () => items[0] == 0 ? throw StateError('empty') : items[1],
      );
      final reader = LxComputed(() => shared.value + shared.value);
      reader.addListener(() {});
      expect(reader.value, 14);

      items[0] = 0;
      expect(() => reader.value, throwsStateError);

      items[0] = 1;
      expect(reader.value, 14);
    });

    test('always matches direct computation for random updates', () {
      final random = Random(7);
      final a = 0.lx;
      final b = 0.lx;
      final flag = false.lx;
      final items = [0, 0, 0].lx;
      final low = LxComputed(() => a.value + items[0]);
      final picked = LxComputed(() => flag.value ? low.value : items[2]);
      final mixed = LxComputed(() => picked.value * 3 + low.value + b.value);
      final top = LxComputed(() => mixed.value + picked.value + mixed.value);
      int expected() {
        final lowValue = a.value + items[0];
        final pickedValue = flag.value ? lowValue : items[2];
        return (pickedValue * 3 + lowValue + b.value) * 2 + pickedValue;
      }

      void listener() {}
      void write() {
        switch (random.nextInt(5)) {
          case 0:
            a.value = random.nextInt(5);
          case 1:
            b.value = random.nextInt(5);
          case 2:
            flag.value = random.nextBool();
          default:
            items[random.nextInt(3)] = random.nextInt(5);
        }
      }

      for (var step = 0; step < 5000; step++) {
        if (step % 40 == 0) top.addListener(listener);
        if (step % 40 == 20) top.removeListener(listener);
        if (random.nextInt(4) == 0) {
          Lx.batch(() {
            write();
            expect(top.value, expected());
            write();
          });
        } else {
          write();
        }
        if (random.nextInt(3) > 0) expect(top.value, expected());
        if (random.nextInt(3) == 0) expect(low.value, a.value + items[0]);
      }
    });
  });
}
