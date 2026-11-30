import 'dart:collection';

import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

void main() {
  test('contains reevaluates only when the queried membership changes', () {
    final selected = <int?>{}.lx;
    addTearDown(selected.close);
    final evaluations = <bool>[];
    final member = LxComputed(() {
      final present = selected.contains(null);
      evaluations.add(present);
      return present;
    });
    addTearDown(member.close);
    member.addListener(() => member.value);
    var aggregate = 0;
    selected.addListener(() => aggregate++);

    selected.add(1);
    selected.addAll([1, 2]);
    selected.remove(1);
    expect(evaluations, [false]);
    expect(aggregate, 3);

    selected.add(null);
    selected.add(null);
    selected.remove(99);
    selected.assign([2, null]);
    expect(evaluations, [false, true]);
    expect(aggregate, 5);

    selected.assignOne(3);
    selected.clear();
    expect(evaluations, [false, true, false]);
    expect(aggregate, 7);
  });

  test('contains follows value equality, identity and custom set equality', () {
    final a = _Tag('a');
    final otherA = _Tag('a');
    final selected = <_Tag>{}.lx;
    addTearDown(selected.close);

    List<bool> observeMembership(_Tag tag) {
      final evaluations = <bool>[];
      final member = LxComputed(() {
        final present = selected.contains(tag);
        evaluations.add(present);
        return present;
      });
      addTearDown(member.close);
      member.addListener(() => member.value);
      return evaluations;
    }

    final first = observeMembership(a);
    final second = observeMembership(otherA);
    selected.add(a);
    expect(first, [false, true]);
    expect(second, [false, true]);

    selected.value = Set<_Tag>.identity()..add(a);
    selected.add(otherA);
    selected.remove(a);
    expect(first, [false, true, false]);
    expect(second, [false, true, false, true]);

    selected.value = LinkedHashSet<_Tag>(
      equals: (a, b) => a.name.toLowerCase() == b.name.toLowerCase(),
      hashCode: (tag) => tag.name.toLowerCase().hashCode,
    );
    selected.add(_Tag('A'));
    selected.add(_Tag('unrelated'));
    expect(first, [false, true, false, true]);
    expect(second, [false, true, false, true, false, true]);
  });

  test('cast writes notify once and follow the current backing set', () {
    final selected = {1}.lx;
    addTearDown(selected.close);
    final numbers = selected.cast<num>();
    var runs = 0;
    final twos = LxComputed(() {
      runs++;
      return selected.cast<num>().contains(2);
    });
    addTearDown(twos.close);
    final seen = <bool>[];
    twos.addListener(() => seen.add(twos.value));
    var aggregate = 0;
    selected.addListener(() => aggregate++);

    expect(numbers.add(2), isTrue);
    expect(numbers.add(2), isFalse);
    expect(() => numbers.add(2.5), throwsA(isA<TypeError>()));
    numbers.addAll([3, 4]);
    selected.value = {5};
    numbers.add(2);
    numbers.remove(2);
    expect(numbers, {5});
    expect(selected.value, {5});
    expect(seen, [true, false, true, false]);
    expect(runs, 5);
    expect(aggregate, 5);
  });

  test('copies of a cast identity set preserve distinct equal members', () {
    final selected =
        LxSet(initial: Set<_Tag>.identity()..addAll([_Tag('a'), _Tag('a')]));
    addTearDown(selected.close);
    final view = selected.cast<Object>();
    expect(view.toSet().length, 2);
    expect(view.union({42}).length, 3);
  });

  final views = <String, Iterable<int> Function(Set<int>)>{
    'where': (s) => s.where((n) => n.isOdd),
    'whereType': (s) => s.whereType<int>(),
    'map': (s) => s.map((n) => n * 2),
    'expand': (s) => s.expand((n) => [n, n]),
    'skip': (s) => s.skip(1),
    'skipWhile': (s) => s.skipWhile((n) => n.isOdd),
    'take': (s) => s.take(1),
    'takeWhile': (s) => s.takeWhile((n) => n.isOdd),
    'followedBy': (s) => s.followedBy([0]),
  };
  for (final entry in views.entries) {
    test('cached ${entry.key} tracks iteration and backing replacement', () {
      final selected = {1, 2}.lx;
      addTearDown(selected.close);
      final project = entry.value;
      final view = project(selected);
      final contents = LxComputed(() => view.toList());
      addTearDown(contents.close);
      contents.addListener(() => contents.value);

      expect(contents.value, project({1, 2}));
      selected.add(3);
      expect(contents.value, project({1, 2, 3}));
      selected.value = {4, 5};
      expect(contents.value, project({4, 5}));
    });
  }

  test('partial writes and refresh update the active membership channel',
      () async {
    final selected = <int>{}.lx;
    addTearDown(selected.close);
    var runs = 0;
    final member = LxComputed(() {
      runs++;
      return selected.contains(1);
    });
    addTearDown(member.close);
    member.addListener(() => member.value);
    Iterable<int> interrupted() sync* {
      yield 1;
      throw StateError('interrupted input');
    }

    expect(() => selected.addAll(interrupted()), throwsStateError);
    expect(member.value, isTrue);
    selected.refresh();
    selected.value.clear();
    selected.refresh();
    expect(member.value, isFalse);
    expect(runs, 4);
    expect(selected.observedChannelCount, 1);
    await member.close();
    expect(selected.observedChannelCount, 0);
  });

  test('in-place updates publish completed and partially failed mutations', () {
    final selected = <int>{}.lx;
    addTearDown(selected.close);
    final member = LxComputed(() => selected.contains(1));
    addTearDown(member.close);
    final membership = <bool>[];
    member.addListener(() => membership.add(member.value));
    final snapshots = <Set<int>>[];
    selected.addListener(() => snapshots.add(selected.toSet()));
    final failure = StateError('interrupted edit');

    selected.updateValue((set) => set..add(1));
    expect(
      () => selected.mutate((set) {
        set.remove(1);
        throw failure;
      }),
      throwsA(same(failure)),
    );
    expect(
      () => selected.updateValue((set) {
        set.add(2);
        throw failure;
      }),
      throwsA(same(failure)),
    );
    expect(snapshots, [
      {1},
      <int>{},
      {2},
    ]);
    expect(membership, [true, false]);
  });
}

class _Tag {
  _Tag(this.name);
  final String name;

  @override
  bool operator ==(Object other) => other is _Tag && other.name == name;

  @override
  int get hashCode => name.hashCode;
}
