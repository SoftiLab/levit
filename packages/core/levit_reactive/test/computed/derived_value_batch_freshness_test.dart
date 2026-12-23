import 'dart:async';

import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

void main() {
  group('An observed computed read before its notification', () {
    test('matches its sources inside a synchronous batch', () {
      final quantity = 1.lx;
      final total = LxComputed(() => quantity.value * 10);
      var notifications = 0;
      total.addListener(() => notifications++);

      Lx.batch(() {
        quantity.value = 2;
        expect(total.value, 20);
        quantity.value = 3;
        expect(total.value, 30);
        expect(notifications, 0);
      });

      expect(total.value, 30);
      expect(notifications, 1);
    });

    test('matches its sources across an asynchronous batch', () async {
      final quantity = 1.lx;
      final total = LxComputed(() => quantity.value * 10);
      var notifications = 0;
      total.addListener(() => notifications++);

      await Lx.batchAsync(() async {
        quantity.value = 2;
        expect(total.value, 20);
        await Future<void>.delayed(Duration.zero);
        quantity.value = 3;
        expect(total.value, 30);
        expect(notifications, 0);
      });

      expect(total.value, 30);
      expect(notifications, 1);
    });

    test('is current for a listener registered on the source first', () {
      final quantity = 1.lx;
      final seen = <String>[];
      late final LxComputed<int> total;
      quantity.addListener(() => seen.add('${quantity.value}:${total.value}'));
      total = LxComputed(() => quantity.value * 10);
      total.addListener(() => seen.add('total ${total.value}'));

      quantity.value = 2;
      quantity.value = 3;

      expect(seen, ['2:20', 'total 20', '3:30', 'total 30']);
    });

    test('reaches a stream after nested batches that cancel out', () async {
      final left = 0.lx;
      final right = 0.lx;
      final parity = LxComputed(() => (left.value + right.value) % 2);
      var nested = false;
      left.addListener(() {
        if (nested) return;
        nested = true;
        expect(parity.value, 1);
        Lx.batch(() => left.value += 2);
      });
      final seen = <int>[];
      final subscription = parity.stream.listen(seen.add);
      left.addListener(() {});

      left.value = 1;
      await Future<void>.delayed(Duration.zero);

      expect(parity.value, 1);
      expect(seen.last, 1);
      await subscription.cancel();
    });

    test('is current through a chain and a changed dependency', () {
      final useFirst = true.lx;
      final first = 1.lx;
      final second = 100.lx;
      final selected =
          LxComputed(() => useFirst.value ? first.value : second.value);
      final label = LxComputed(() => 'value ${selected.value}');
      final seen = <String>[];
      label.addListener(() => seen.add(label.value));

      Lx.batch(() {
        useFirst.value = false;
        expect(label.value, 'value 100');
      });
      first.value = 2;
      second.value = 101;

      expect(seen, ['value 100', 'value 101']);
    });

    test('reruns once per change and stays silent for an equal result', () {
      final number = 1.lx;
      var runs = 0;
      final isOdd = LxComputed(() {
        runs++;
        return number.value.isOdd;
      });
      var notifications = 0;
      isOdd.addListener(() => notifications++);
      runs = 0;

      Lx.batch(() {
        number.value = 3;
        expect(isOdd.value, isTrue);
        expect(isOdd.value, isTrue);
      });

      expect(runs, 1);
      expect(notifications, 0);
    });

    test('reads the whole collection from an entry listener', () {
      final prices = <int>[1, 2].lx;
      final sum = LxComputed(() => prices.value.reduce((a, b) => a + b));
      sum.addListener(() {});
      final seen = <int>[];
      final first = LxComputed(() => prices[0]);
      first.addListener(() => seen.add(sum.value));

      prices[0] = 10;

      expect(seen, [12]);
      expect(sum.value, 12);
    });

    test('sees an explicit refresh of an upstream computed', () {
      var rate = 2;
      final amount = 10.lx;
      final price = LxComputed(() => amount.value * rate);
      final total = LxComputed(() => price.value + 1);
      total.addListener(() {});

      Lx.batch(() {
        rate = 3;
        price.refresh();
        expect(total.value, 31);
      });
    });

    test('reports a failing input and recovers on its next change', () {
      final divisor = 1.lx;
      final inverse = LxComputed(() {
        if (divisor.value == 0) throw StateError('zero');
        return 10 ~/ divisor.value;
      });
      final label = LxComputed(() => 'value ${inverse.value}');
      label.addListener(() {});

      Lx.batch(() {
        divisor.value = 0;
        expect(() => label.value, throwsStateError);
        divisor.value = 5;
        expect(label.value, 'value 2');
      });
      expect(label.value, 'value 2');
    });
  });

  test('stream listeners receive one value per batch despite reads in it',
      () async {
    final source = 1.lx;
    final doubled = LxComputed(() => source.value * 2);
    final events = <int>[];
    final subscription = doubled.stream.listen(events.add);
    await Future<void>.delayed(Duration.zero);

    Lx.batch(() {
      source.value = 2;
      expect(doubled.value, 4);
      source.value = 3;
      expect(doubled.value, 6);
    });
    await Future<void>.delayed(Duration.zero);
    expect(events, [6]);

    Lx.batch(() {
      source.value = 4;
      expect(doubled.value, 8);
      source.value = 5;
    });
    await Future<void>.delayed(Duration.zero);
    expect(events, [6, 10]);
    await subscription.cancel();
  });

  test('a change back after a read still reaches stream listeners', () async {
    final source = 1.lx;
    final other = 1.lx;
    final sum = LxComputed(() => source.value + other.value);
    final events = <int>[];
    final subscription = sum.stream.listen(events.add);
    await Future<void>.delayed(Duration.zero);

    Lx.batch(() {
      source.value = 2;
      expect(sum.value, 3);
      source.value = 1;
      other.value = 2;
    });
    await Future<void>.delayed(Duration.zero);

    expect(events, [3]);
    await subscription.cancel();
  });

  test('reads outside an open asynchronous batch announce the new value',
      () async {
    final source = 1.lx;
    final doubled = LxComputed(() => source.value * 2);
    final seen = <int>[];
    doubled.addListener(() => seen.add(doubled.value));
    final written = Completer<void>();
    final release = Completer<void>();
    final batch = Lx.batchAsync(() async {
      source.value = 2;
      written.complete();
      await release.future;
    });
    await written.future;

    expect(doubled.value, 4);
    expect(seen, isEmpty, reason: 'a read never notifies synchronously');
    await Future<void>.delayed(Duration.zero);
    expect(seen, [4]);

    release.complete();
    await batch;
    expect(seen, [4]);
  });

  test('detaching drops an announcement that a read scheduled', () async {
    final source = 1.lx;
    final doubled = LxComputed(() => source.value * 2);
    var notifications = 0;
    void listener() => notifications++;
    doubled.addListener(listener);
    final written = Completer<void>();
    final batch = Lx.batchAsync(() async {
      source.value = 2;
      written.complete();
      await Future<void>.delayed(Duration.zero);
    });
    await written.future;

    expect(doubled.value, 4);
    doubled.removeListener(listener);
    await batch;

    expect(notifications, 0);
  });

  test('random writes, batches and reads always match direct computation', () {
    var seed = 7;
    int next(int max) =>
        (seed = (seed * 1103515245 + 12345) % 2147483648) % max;

    for (var round = 0; round < 60; round++) {
      final sources = List.generate(4, (i) => (i + 1).lx);
      final nodes = <LxComputed<int>>[];
      final direct = <int Function()>[];
      for (var i = 0; i < 6; i++) {
        int pick() => next(sources.length + i);
        final a = pick(), b = pick(), c = pick();
        int read(int at) => at < sources.length
            ? sources[at].value
            : nodes[at - sources.length].value;
        int calculate(int at) => at < sources.length
            ? sources[at].value
            : direct[at - sources.length]();
        nodes.add(LxComputed(
          () => read(a).isEven ? read(b) + 1 : read(a) * 3 + read(c),
          eager: next(3) == 0,
        ));
        direct.add(() => calculate(a).isEven
            ? calculate(b) + 1
            : calculate(a) * 3 + calculate(c));
      }
      void check(int at) => expect(nodes[at].value, direct[at]());
      for (var i = 0; i < 5; i++) {
        final at = next(nodes.length);
        nodes[at].addListener(() => check(next(nodes.length)));
        sources[next(4)].addListener(() => check(at));
      }

      for (var step = 0; step < 12; step++) {
        void write() => sources[next(4)].value = next(9);
        if (next(2) == 0) {
          write();
        } else {
          Lx.batch(() {
            for (var i = 0; i < 3; i++) {
              write();
              check(next(nodes.length));
            }
          });
        }
        for (var i = 0; i < nodes.length; i++) {
          check(i);
        }
      }
    }
  });
}
