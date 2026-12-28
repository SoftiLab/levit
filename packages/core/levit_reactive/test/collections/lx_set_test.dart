import 'dart:async';
import 'dart:collection';

import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

class _Tag {
  _Tag(this.name);
  final String name;

  @override
  bool operator ==(Object other) => other is _Tag && other.name == name;

  @override
  int get hashCode => name.hashCode;
}

void main() {
  group('lx set', () {
    group('LxSet', () {
      test('extension creates LxSet', () {
        final set = <String>{}.lx;
        expect(set, isA<LxSet<String>>());
        expect(set.isEmpty, isTrue);
      });

      test('add notifies observers', () async {
        final set = <String>{}.lx;

        var callCount = 0;
        set.stream.listen((_) => callCount++);

        set.add('test');
        await Future.delayed(Duration.zero);
        expect(callCount, 1);
        expect(set.contains('test'), isTrue);
      });

      test('remove notifies observers', () async {
        final set = {'a', 'b'}.lx;

        var callCount = 0;
        set.stream.listen((_) => callCount++);

        set.remove('a');
        await Future.delayed(Duration.zero);
        expect(callCount, 1);
        expect(set.contains('a'), isFalse);
      });

      test('clear notifies observers', () async {
        final set = {'a', 'b'}.lx;

        var callCount = 0;
        set.stream.listen((_) => callCount++);

        set.clear();
        await Future.delayed(Duration.zero);
        expect(callCount, 1);
        expect(set.isEmpty, isTrue);
      });

      test('addAll notifies observers', () async {
        final set = <int>{}.lx;

        var callCount = 0;
        set.stream.listen((_) => callCount++);

        set.addAll([1, 2]);
        await Future.delayed(Duration.zero);
        expect(callCount, 1);
        expect(set.length, 2);
      });

      test('removeAll notifies observers', () async {
        final set = {1, 2, 3}.lx;

        var callCount = 0;
        set.stream.listen((_) => callCount++);

        set.removeAll([1, 2]);
        await Future.delayed(Duration.zero);
        expect(callCount, 1);
        expect(set, equals({3}));
      });

      test('retainAll notifies observers', () {
        final set = {1, 2, 3, 4, 5}.lx;
        set.retainAll([2, 4]);
        expect(set.value, equals({2, 4}));
      });

      test('removeWhere notifies observers', () {
        final set = {1, 2, 3, 4, 5}.lx;
        set.removeWhere((e) => e.isOdd);
        expect(set.value, equals({2, 4}));
      });

      test('retainWhere notifies observers', () {
        final set = {1, 2, 3, 4, 5}.lx;
        set.retainWhere((e) => e.isEven);
        expect(set.value, equals({2, 4}));
      });

      test('containsAll works', () {
        final set = {1, 2, 3}.lx;
        expect(set.containsAll([1, 2]), isTrue);
        expect(set.containsAll([1, 4]), isFalse);
      });

      test('intersection works', () {
        final set = {1, 2, 3}.lx;
        final result = set.intersection({2, 3, 4});
        expect(result, equals({2, 3}));
      });

      test('union works', () {
        final set = {1, 2}.lx;
        final result = set.union({2, 3});
        expect(result, equals({1, 2, 3}));
      });

      test('difference works', () {
        final set = {1, 2, 3}.lx;
        final result = set.difference({2, 3});
        expect(result, equals({1}));
      });

      test('lookup works', () {
        final set = {'a', 'b', 'c'}.lx;
        expect(set.lookup('b'), equals('b'));
        expect(set.lookup('z'), isNull);
      });

      test('read-only methods work', () {
        final set = {1, 2, 3, 4, 5}.lx;

        // Properties
        expect(set.length, equals(5));
        expect(set.isEmpty, isFalse);
        expect(set.isNotEmpty, isTrue);
        expect(set.first, equals(1));
        expect(set.last, equals(5));
        expect(() => {1}.lx.single, returnsNormally);

        // Iteration methods
        expect(set.iterator, isNotNull);
        expect(set.where((e) => e > 3).toList(), equals([4, 5]));
        expect(set.whereType<int>().length, equals(5));
        expect(set.map((e) => e * 2).toList(), equals([2, 4, 6, 8, 10]));
        expect(set.expand((e) => [e, e]).length, equals(10));

        // forEach
        final collected = <int>[];
        for (var e in set) {
          collected.add(e);
        }
        expect(collected, equals([1, 2, 3, 4, 5]));

        // String
        expect(set.join(','), equals('1,2,3,4,5'));

        // Skip/Take
        expect(set.skip(2).toList(), equals([3, 4, 5]));
        expect(set.skipWhile((e) => e < 3).toList(), equals([3, 4, 5]));
        expect(set.take(2).toList(), equals([1, 2]));
        expect(set.takeWhile((e) => e < 3).toList(), equals([1, 2]));

        // Conversions
        expect(set.toList(), equals([1, 2, 3, 4, 5]));
        expect(set.toSet(), equals({1, 2, 3, 4, 5}));

        // Predicates
        expect(set.any((e) => e > 3), isTrue);
        expect(set.every((e) => e > 0), isTrue);

        // Fold/Reduce
        expect(set.fold<int>(0, (acc, e) => acc + e), equals(15));
        expect(set.reduce((a, b) => a + b), equals(15));

        // Element access
        expect(set.elementAt(2), equals(3));
        expect(set.firstWhere((e) => e > 2), equals(3));
        expect(set.lastWhere((e) => e < 4), equals(3));
        expect(set.singleWhere((e) => e == 3), equals(3));

        // Followed by
        expect(set.followedBy({6, 7}).toList(), equals([1, 2, 3, 4, 5, 6, 7]));

        // Cast
        expect(set.cast<num>().length, equals(5));
      });
    });
  });

  group('lx set notifications', () {
    test('contains reevaluates only when the queried membership changes', () {
      final selected = <int?>{}.lx;
      addTearDown(selected.dispose);
      final evaluations = <bool>[];
      final member = LxComputed(() {
        final present = selected.contains(null);
        evaluations.add(present);
        return present;
      });
      addTearDown(member.dispose);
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

    test('contains follows value equality, identity and custom set equality',
        () {
      final a = _Tag('a');
      final otherA = _Tag('a');
      final selected = <_Tag>{}.lx;
      addTearDown(selected.dispose);

      List<bool> observeMembership(_Tag tag) {
        final evaluations = <bool>[];
        final member = LxComputed(() {
          final present = selected.contains(tag);
          evaluations.add(present);
          return present;
        });
        addTearDown(member.dispose);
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
      addTearDown(selected.dispose);
      final numbers = selected.cast<num>();
      var runs = 0;
      final twos = LxComputed(() {
        runs++;
        return selected.cast<num>().contains(2);
      });
      addTearDown(twos.dispose);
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
      addTearDown(selected.dispose);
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
        addTearDown(selected.dispose);
        final project = entry.value;
        final view = project(selected);
        final contents = LxComputed(() => view.toList());
        addTearDown(contents.dispose);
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
      addTearDown(selected.dispose);
      var runs = 0;
      final member = LxComputed(() {
        runs++;
        return selected.contains(1);
      });
      addTearDown(member.dispose);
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
      await member.dispose();
      expect(selected.observedChannelCount, 0);
    });

    test('in-place updates publish completed and partially failed mutations',
        () {
      final selected = <int>{}.lx;
      addTearDown(selected.dispose);
      final member = LxComputed(() => selected.contains(1));
      addTearDown(member.dispose);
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
  });
}
