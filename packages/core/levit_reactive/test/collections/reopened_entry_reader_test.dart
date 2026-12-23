import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

void main() {
  void listener() {}

  late int runs;
  setUp(() => runs = 0);

  LxComputed<List<int>> sortedView(LxList<int> items) => LxComputed(() {
        runs++;
        // Copying a list reads its length and then all of its items.
        return [...items]..sort();
      });

  test('observing a value again keeps the result of an unchanged list',
      () async {
    final items = [3, 1, 2].lx;
    final sorted = sortedView(items);
    for (var i = 0; i < 3; i++) {
      sorted.addListener(listener);
      expect(sorted.value, [1, 2, 3]);
      sorted.removeListener(listener);
      await null;
      expect(items.observedChannelCount, 0);
    }
    expect(runs, 1);
  });

  test('observing a value again uses changes made in between', () async {
    final items = [3, 1, 2].lx;
    final sorted = sortedView(items)..addListener(listener);
    sorted.removeListener(listener);
    await null;

    items.add(0);
    sorted.addListener(listener);
    expect(sorted.value, [0, 1, 2, 3]);
    items[0] = 9;
    expect(sorted.value, [0, 1, 2, 9]);
    expect(runs, 3);
  });

  test('a value that is observed again follows only the entries it read',
      () async {
    final scores = {'a': 1, 'b': 2}.lx;
    final a = LxComputed(() {
      runs++;
      return scores['a'];
    })
      ..addListener(listener);
    a.removeListener(listener);
    await null;

    var notified = 0;
    a.addListener(() => notified++);
    scores['b'] = 3;
    expect(notified, 0);
    scores['a'] = 4;
    expect(notified, 1);
    expect(a.value, 4);
    expect(runs, 2);
  });

  test('a value that read many entries retains no entry while unobserved',
      () async {
    final items = List.generate(500, (i) => i).lx;
    final total = LxComputed(() {
      runs++;
      var sum = 0;
      for (var i = 0; i < items.length; i++) {
        sum += items[i];
      }
      return sum;
    })
      ..addListener(listener);
    expect(items.observedChannelCount, 501);
    total.removeListener(listener);
    await null;
    expect(items.observedChannelCount, 0);

    final before = runs;
    expect(total.value, 124750);
    expect(total.value, 124750);
    expect(runs, before);

    // Following single entries again takes one run.
    total.addListener(listener);
    items[0] = 1;
    expect(total.value, 124751);
    expect(runs, before + 2);
  });

  test('a value recomputes once its collection has closed', () async {
    final items = [1].lx;
    final count = LxComputed(() {
      runs++;
      return items.length;
    });
    expect(count.value, 1);
    await items.close();
    try {
      count();
    } on StateError {
      // Entries of a closed collection can't be observed.
    }
    expect(runs, greaterThan(1));
  });
}
