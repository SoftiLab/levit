import 'dart:math';

import 'package:levit_reactive/levit_reactive.dart';
import 'package:levit_reactive/spi.dart';
import 'package:test/test.dart';

class _Graphs extends LevitReactiveMiddleware {
  final events = <List<LxReactive>>[];
  @override
  void Function(LxReactive, List<LxReactive>) get onGraphChange =>
      (_, dependencies) => events.add(List.of(dependencies));
}

void main() {
  group('unobserved computed reuse', () {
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

        outer.dispose();
        inner.dispose();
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

        observed.dispose();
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

        doubled.dispose();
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

        await source.dispose();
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

      test('report an observed dependency error and recover after it clears',
          () {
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

        observed.dispose();
      });

      test('a computed built on one tracks collection reads it found later',
          () {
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

        outer.dispose();
        inner.dispose();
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

        outer.dispose();
        inner.dispose();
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

      test('whole-collection reads are reused until the collection changes',
          () {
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
  });

  group('unobserved value reuse', () {
    group('A computed value without listeners', () {
      test('runs once per change when an observed value reads it repeatedly',
          () {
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
        await loaded.dispose();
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
  });

  group('dynamic dependency reuse', () {
    for (final diagnostics in [false, true]) {
      test('dynamic reads stay exact with diagnostics=$diagnostics', () async {
        final graphs = _Graphs();
        if (diagnostics) Lx.addMiddleware(graphs);
        addTearDown(() => Lx.removeMiddleware(graphs));
        final sources = List.generate(20, (i) => i.lx);
        final revision = 0.lx;
        var order = List.generate(20, (i) => i);
        var runs = 0;
        final derived = LxComputed(() {
          revision(); // Recompute when the test changes the read order.
          runs++;
          return order.fold(0, (sum, index) => sum + sources[index].value);
        });
        var observed = derived.value;
        void consume() => observed = derived.value;
        derived.addListener(consume);
        void verify() {
          expect(observed, order.fold(0, (sum, i) => sum + sources[i].value));
          for (var i = 0; i < sources.length; i++) {
            expect(
              sources[i].hasListener,
              order.contains(i),
              reason: 'source $i',
            );
          }
        }

        for (var i = 0; i < 3; i++) {
          sources[0].value++;
          verify();
        }
        final stableEvents = graphs.events.length;
        sources[0].value++;
        expect(graphs.events.length, stableEvents);
        // Reordered same set, repeated non-adjacent reads, shorter prefix, empty
        // suffix, replacement, then growth across the small-graph threshold.
        for (final next in [
          // Re-read a complete wide graph, then repeat a partial prefix before
          // finishing the same set and finally skipping some inputs.
          [...order, ...order],
          [...order.take(12), 3, ...order.skip(12)],
          [...order.take(12), 3, 16, 14, 16],
          List.generate(20, (i) => 19 - i),
          [19, 18, 19, 18],
          [19],
          <int>[],
          [3],
          List.generate(20, (i) => i),
        ]) {
          order = next;
          revision.value++;
          verify();
          final before = runs;
          final removed = sources.indexWhere((s) => !s.hasListener);
          if (removed >= 0) {
            sources[removed].value++;
            expect(runs, before);
          }
        }
        if (diagnostics) {
          expect(graphs.events.length, greaterThan(stableEvents));
        }

        derived.removeListener(consume);
        expect(sources.every((s) => !s.hasListener), isTrue);
        sources[0].value++;
        order = [4, 5];
        derived.addListener(consume);
        consume();
        verify();
        await derived.dispose();
        expect(sources.every((s) => !s.hasListener), isTrue);
        await revision.dispose();
        for (final source in sources) {
          await source.dispose();
        }
      });
    }

    test('repeated passes still capture new and removed dependencies',
        () async {
      final inputs = List.generate(32, (i) => i.lx);
      final extra = 7.lx;
      var includeExtra = false;
      final total = LxComputed(() {
        var sum = 0;
        for (var pass = 0; pass < 3; pass++) {
          for (final input in inputs) {
            sum += input.value;
          }
        }
        return includeExtra ? sum + extra.value : sum;
      });
      var observed = total.value;
      total.addListener(() => observed = total.value);
      try {
        inputs.first.value++;
        expect(observed, 3 * (496 + 1));
        includeExtra = true;
        inputs.first.value++;
        expect(observed, 3 * (496 + 2) + 7);
        expect(extra.hasListener, isTrue);
        extra.value++;
        expect(observed, 3 * (496 + 2) + 8);
        includeExtra = false;
        inputs.first.value++;
        expect(observed, 3 * (496 + 3));
        expect(extra.hasListener, isFalse);
      } finally {
        await total.dispose();
        await extra.dispose();
        for (final input in inputs) {
          await input.dispose();
        }
      }
    });

    test('stable membership still updates upstream graph depth', () async {
      final source = 0.lx;
      final derived = LxComputed(() => source.value);
      derived.addListener(() => derived.value);
      expect(derived.graphDepth, 1);
      LxSpi.setGraphDepth(source, 7);
      source.value++;
      expect(derived.graphDepth, 8);
      LxSpi.setGraphDepth(source, 0);
      source.value++;
      expect(derived.graphDepth, 1);
      await derived.dispose();
      await source.dispose();
    });

    test('depth follows the deepest current input across small graph changes',
        () async {
      final useDeep = false.lx;
      final shallow = 1.lx;
      final deep = 2.lx;
      LxSpi.setGraphDepth(deep, 6);
      final selected =
          LxComputed(() => useDeep.value ? deep.value : shallow.value);
      var observed = selected.value;
      selected.addListener(() => observed = selected.value);
      try {
        expect(selected.graphDepth, 1);
        useDeep.value = true;
        expect((observed, selected.graphDepth), (2, 7));
        LxSpi.setGraphDepth(deep, 3);
        deep.value++;
        expect((observed, selected.graphDepth), (3, 4));
        useDeep.value = false;
        expect((observed, selected.graphDepth), (1, 1));
        expect(deep.hasListener, isFalse);
      } finally {
        await selected.dispose();
        await useDeep.dispose();
        await shallow.dispose();
        await deep.dispose();
      }
    });

    test('failed capture does not contaminate a later computation', () async {
      final source = 0.lx;
      final other = 10.lx;
      final broken = LxComputed(() {
        final value = source.value;
        if (value == 1) {
          throw StateError('failed capture with value ${other.value}');
        }
        return value;
      });
      broken.addListener(() => broken.value);
      expect(() => source.value = 1, throwsStateError);
      final unrelated = LxComputed(() => other.value * 2);
      var observed = 20;
      unrelated.addListener(() => observed = unrelated.value);
      source.value = 2;
      expect(broken.value, 2);
      expect(observed, 20);
      other.value = 11;
      expect(observed, 22);
      await broken.dispose();
      expect(source.hasListener, isFalse);
      await unrelated.dispose();
      expect(other.hasListener, isFalse);
      await source.dispose();
      await other.dispose();
    });

    test(
      'eager value listener can close during dependency replacement',
      () async {
        final choose = false.lx;
        final first = 1.lx;
        final second = 2.lx;
        final derived = LxComputed(
          () => choose.value ? second.value : first.value,
          eager: true,
        );
        Future<void>? closing;
        derived.addListener(() => closing = derived.dispose());
        choose.value = true;
        await closing;
        expect(choose.hasListener, isFalse);
        expect(first.hasListener, isFalse);
        expect(second.hasListener, isFalse);
        await choose.dispose();
        await first.dispose();
        await second.dispose();
      },
    );
  });
}
