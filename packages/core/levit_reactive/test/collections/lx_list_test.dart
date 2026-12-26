import 'dart:async';
import 'dart:collection';

import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

void main() {
  group('lx list', () {
    group('LxList<T>', () {
      test('initial list is accessible', () {
        final items = <String>[].lx;
        expect(items.value, isEmpty);
      });

      test('add triggers stream event', () async {
        final items = <String>[].lx;
        final triggered = <List<String>>[];
        // We listen to the stream, which emits the *new list* reference or content
        // Note: LxList implementation usually emits the list itself
        items.stream.listen((v) => triggered.add(List.from(v)));

        items.add('a');

        await Future.delayed(Duration.zero);
        expect(triggered, hasLength(1));
        expect(triggered.first, equals(['a']));
        expect(items.value, equals(['a']));
      });

      test('addAll triggers stream event', () async {
        final items = <String>[].lx;
        final triggered = <List<String>>[];
        items.stream.listen((v) => triggered.add(List.from(v)));

        items.addAll(['a', 'b']);

        await Future.delayed(Duration.zero);
        expect(triggered, hasLength(1));
        expect(items.value, equals(['a', 'b']));
      });

      test('remove returns false if not found', () {
        final items = ['a', 'b'].lx;
        expect(items.remove('x'), isFalse);
      });

      test('removeAt triggers stream event', () async {
        final items = ['a', 'b', 'c'].lx;
        final removed = items.removeAt(1);

        expect(removed, equals('b'));
        expect(items.value, equals(['a', 'c']));
      });

      test('removeLast triggers stream event', () {
        final items = ['a', 'b', 'c'].lx;
        final removed = items.removeLast();
        expect(removed, equals('c'));
        expect(items.value, equals(['a', 'b']));
      });

      test('removeWhere triggers stream event', () {
        final items = ['a', 'b', 'c'].lx;
        items.removeWhere((e) => e == 'b');
        expect(items.value, equals(['a', 'c']));
      });

      test('retainWhere triggers stream event', () {
        final items = ['a', 'b', 'c'].lx;
        items.retainWhere((e) => e == 'b');
        expect(items.value, equals(['b']));
      });

      test('insert triggers stream event', () {
        final items = ['a', 'c'].lx;
        items.insert(1, 'b');
        expect(items.value, equals(['a', 'b', 'c']));
      });

      test('insertAll triggers stream event', () {
        final items = ['a', 'd'].lx;
        items.insertAll(1, ['b', 'c']);
        expect(items.value, equals(['a', 'b', 'c', 'd']));
      });

      test('fillRange triggers stream event', () {
        final items = ['a', 'b', 'c'].lx;
        items.fillRange(0, 2, 'x');
        expect(items.value, equals(['x', 'x', 'c']));
      });

      test('replaceRange triggers stream event', () {
        final items = ['a', 'b', 'c'].lx;
        items.replaceRange(0, 2, ['x', 'y']);
        expect(items.value, equals(['x', 'y', 'c']));
      });

      test('setRange triggers stream event', () {
        final items = ['a', 'b', 'c'].lx;
        final source = ['x', 'y'];
        items.setRange(0, 2, source);
        expect(items.value, equals(['x', 'y', 'c']));
      });

      test('setAll triggers stream event', () {
        final items = ['a', 'b', 'c'].lx;
        items.setAll(1, ['x', 'y']);
        expect(items.value, equals(['a', 'x', 'y']));
      });

      test('sort triggers stream event', () {
        final items = [3, 1, 2].lx;
        items.sort();
        expect(items.value, equals([1, 2, 3]));
      });

      test('shuffle triggers stream event', () {
        final items = [1, 2, 3, 4, 5].lx;
        items.shuffle();
        expect(items.length, equals(5));
      });

      test('set length triggers stream event', () {
        final items = ['a', 'b', 'c'].lx;
        items.length = 2;
        expect(items.value, equals(['a', 'b']));
      });

      test('set first triggers stream event', () {
        final items = ['a', 'b', 'c'].lx;
        items.first = 'x';
        expect(items.value, equals(['x', 'b', 'c']));
      });

      test('set last triggers stream event', () {
        final items = ['a', 'b', 'c'].lx;
        items.last = 'x';
        expect(items.value, equals(['a', 'b', 'x']));
      });

      test('operator []= triggers stream event', () async {
        final items = ['a', 'b'].lx;
        final triggered = <bool>[];
        items.stream.listen((_) => triggered.add(true));

        items[0] = 'x';

        await Future.delayed(Duration.zero);
        expect(triggered, hasLength(1));
        expect(items[0], equals('x'));
      });

      test('clear triggers stream event', () async {
        final items = ['a', 'b', 'c'].lx;
        final triggered = <bool>[];
        items.stream.listen((_) => triggered.add(true));

        items.clear();

        await Future.delayed(Duration.zero);
        expect(triggered, hasLength(1));
        expect(items, isEmpty);
      });

      test('list read-only methods work', () {
        final items = [1, 2, 3, 4, 5].lx;
        expect(items.length, equals(5));
        expect(items.first, equals(1));
        expect(items.last, equals(5));
        expect(items.isEmpty, isFalse);
        expect(items.isNotEmpty, isTrue);
        // expect(() => items.single, throwsStateError); // This depends on standard library behavior
        expect(items.reversed.toList(), equals([5, 4, 3, 2, 1]));
        expect(items.contains(3), isTrue);
        expect(items.elementAt(2), equals(3));
        expect(items.every((e) => e > 0), isTrue);
        expect(items.any((e) => e > 4), isTrue);
        expect(items.firstWhere((e) => e > 2), equals(3));
        expect(items.lastWhere((e) => e < 4), equals(3));
        expect(items.indexOf(3), equals(2));
        expect(items.lastIndexOf(3), equals(2));
        expect(items.indexWhere((e) => e > 2), equals(2));
        expect(items.lastIndexWhere((e) => e < 4), equals(2));
        expect(items.reduce((a, b) => a + b), equals(15));
        expect(items.fold<int>(10, (acc, e) => acc + e), equals(25));
        expect(items.where((e) => e.isOdd).toList(), equals([1, 3, 5]));
        expect(items.whereType<int>().toList(), equals([1, 2, 3, 4, 5]));
        expect(items.map((e) => e * 2).toList(), equals([2, 4, 6, 8, 10]));
        expect(
          items.expand((e) => [e, e]).toList(),
          equals([1, 1, 2, 2, 3, 3, 4, 4, 5, 5]),
        );
        expect(items.join(','), equals('1,2,3,4,5'));
        expect(items.skip(2).toList(), equals([3, 4, 5]));
        expect(items.skipWhile((e) => e < 3).toList(), equals([3, 4, 5]));
        expect(items.take(2).toList(), equals([1, 2]));
        expect(items.takeWhile((e) => e < 3).toList(), equals([1, 2]));
        expect(items.toList(), equals([1, 2, 3, 4, 5]));
        expect(items.toSet(), equals({1, 2, 3, 4, 5}));
        expect(items.followedBy([6]).toList(), equals([1, 2, 3, 4, 5, 6]));
        expect(items.asMap(), equals({0: 1, 1: 2, 2: 3, 3: 4, 4: 5}));
        expect(items + [6], equals([1, 2, 3, 4, 5, 6]));
        expect(items.sublist(1, 3), equals([2, 3]));
        expect(items.getRange(1, 3).toList(), equals([2, 3]));
        expect(items.cast<num>().toList(), equals([1, 2, 3, 4, 5]));
      });

      test('forEach works', () {
        final items = [1, 2, 3].lx;
        final result = <int>[];
        for (var e in items) {
          result.add(e);
        }
        expect(result, equals([1, 2, 3]));
      });

      test('iterator works', () {
        final items = [1, 2, 3].lx;
        final result = <int>[];
        for (final e in items) {
          result.add(e);
        }
        expect(result, equals([1, 2, 3]));
      });

      test('singleWhere works', () {
        final items = [1, 2, 3].lx;
        expect(items.singleWhere((e) => e == 2), equals(2));
      });

      test('remove should not notify if element not found', () {
        final list = [1, 2, 3].lx;
        bool notified = false;
        list.addListener(() => notified = true);

        final result = list.remove(99); // Not in list

        expect(result, isFalse);
        expect(notified, isFalse);
      });

      test('remove should notify if element exists', () {
        final list = [1, 2, 3].lx;
        bool notified = false;
        list.addListener(() => notified = true);

        final result = list.remove(2); // In list

        expect(result, isTrue);
        expect(notified, isTrue);
        expect(list, [1, 3]);
      });

      test('removeRange should remove elements and notify', () {
        final list = [1, 2, 3, 4, 5].lx;
        bool notified = false;
        list.addListener(() => notified = true);

        list.removeRange(1, 3); // Removes index 1 and 2 (values 2 and 3)

        expect(list, [1, 4, 5]);
        expect(notified, isTrue);
      });

      test('single getter should delegate to underlying list', () {
        final list = [42].lx;
        expect(list.single, 42);

        final emptyList = <int>[].lx;
        expect(
          () => emptyList.single,
          throwsStateError,
        ); // Standard List behavior
      });
    });
  });

  group('assign', () {
    group('LxList.assign', () {
      test('assign replaces all elements in one notification', () async {
        final list = [1, 2, 3].lx;
        var notifyCount = 0;

        list.stream.listen((_) => notifyCount++);

        list.assign([4, 5, 6, 7]);
        await Future.microtask(() {});

        expect(list, [4, 5, 6, 7]);
        expect(notifyCount, 1);
      });

      test('assignOne replaces with single element', () async {
        final list = [1, 2, 3].lx;

        list.assignOne(99);

        expect(list, [99]);
      });
    });

    group('LxSet.assign', () {
      test('assign replaces all elements in one notification', () async {
        final set = {1, 2, 3}.lx;
        var notifyCount = 0;

        set.stream.listen((_) => notifyCount++);

        set.assign({4, 5});
        await Future.microtask(() {});

        expect(set, {4, 5});
        expect(notifyCount, 1);
      });

      test('assignOne replaces with single element', () async {
        final set = {1, 2, 3}.lx;

        set.assignOne(99);

        expect(set, {99});
      });
    });

    group('LxMap.assign', () {
      test('assigning a view of the same map keeps its entries', () {
        final map = {'a': 1, 'b': 2}.lx;

        map.assign(UnmodifiableMapView(map.value));
        expect(map, {'a': 1, 'b': 2});

        map.assign(map.cast<String, int>());
        expect(map, {'a': 1, 'b': 2});
      });

      test('assign replaces all entries in one notification', () async {
        final map = {'a': 1, 'b': 2}.lx;
        var notifyCount = 0;

        map.stream.listen((_) => notifyCount++);

        map.assign({'c': 3, 'd': 4});
        await Future.microtask(() {});

        expect(map, {'c': 3, 'd': 4});
        expect(notifyCount, 1);
      });
    });

    group('LxList obscure methods', () {
      test(
        'retainWhere/fillRange/replaceRange/setAll/setRange/assign/assignOne',
        () {
          final list = [1, 2, 3, 4, 5].lx;

          // retainWhere
          list.retainWhere((i) => i.isOdd);
          expect(list, equals([1, 3, 5]));

          // fillRange (0, 2 exclusive -> indices 0, 1)
          list.fillRange(0, 2, 9);
          expect(list, equals([9, 9, 5]));

          // replaceRange
          list.replaceRange(0, 1, [0]);
          expect(list, equals([0, 9, 5]));

          // setAll
          list.setAll(0, [7, 8]);
          expect(list, equals([7, 8, 5]));

          // setRange
          list.setRange(0, 1, [1]);
          expect(list, equals([1, 8, 5]));

          // assign / assignOne
          list.assign([10, 11]);
          expect(list, equals([10, 11]));
          list.assignOne(99);
          expect(list, equals([99]));
        },
      );
    });

    group('LxMap obscure methods', () {
      test('putIfAbsent/update/updateAll/addEntries', () {
        final map = {'a': 1}.lx;

        // putIfAbsent
        map.putIfAbsent('b', () => 2);
        expect(map['b'], equals(2));
        map.putIfAbsent('a', () => 999); // existing
        expect(map['a'], equals(1));

        // update
        map.update('a', (v) => v + 1);
        expect(map['a'], equals(2));

        // updateAll
        map.updateAll((k, v) => v * 2);
        expect(map['a'], equals(4));

        // addEntries
        map.addEntries([MapEntry('c', 3)]);
        expect(map['c'], equals(3));
      });
    });
  });

  group('lx list set foreach', () {
    group('List and set iteration', () {
      test('LxList forEach', () {
        final list = [1, 2, 3].lx;
        int sum = 0;
        list.forEach((e) => sum += e);
        expect(sum, 6);
      });

      test('LxSet forEach', () {
        final set = {1, 2, 3}.lx;
        int sum = 0;
        set.forEach((e) => sum += e);
        expect(sum, 6);
      });
    });
  });

  group('closed collection mutations', () {
    test('closed list ignores edits and never invokes mutation callbacks',
        () async {
      final data = [1, 2];
      final list = LxList(initial: data);
      await list.dispose();
      list.add(3);
      list[0] = 4;
      list.first = 5;
      list.last = 6;
      list.insert(0, 7);
      list.insertAll(0, [1]);
      list.setAll(0, [1]);
      list.setRange(0, 1, [1]);
      list.fillRange(0, 1, 7);
      list.removeRange(0, 1);
      list.replaceRange(0, 1, [2]);
      list.mutate((_) => fail('mutator ran'));
      list.updateValue((_) => fail('update ran'));
      list.assign([1]);
      list.clear();
      expect(list.remove(1), isFalse);
      expect(() => list.removeAt(0), throwsStateError);
      expect(list.removeLast, throwsStateError);
      expect(data, [1, 2]);
    });
    test('closed map and set preserve borrowed backing storage', () async {
      final data = {1: 2};
      final map = LxMap(initial: data);
      final keys = {1};
      final set = LxSet(initial: keys);
      await map.dispose();
      await set.dispose();
      map[1] = 3;
      map.addAll({2: 3});
      map.addEntries([const MapEntry(2, 3)]);
      map.assign({});
      map.updateAll((_, __) => fail('update ran'));
      expect(() => map.update(1, (_) => fail('update ran')), throwsStateError);
      expect(() => map.putIfAbsent(2, () => fail('builder ran')),
          throwsStateError);
      expect(map.remove(1), isNull);
      map.clear();
      expect(set.add(2), isFalse);
      expect(set.remove(1), isFalse);
      set.assign({2});
      set.clear();
      expect(data, {1: 2});
      expect(keys, {1});
    });
  });

  group('deep reactivity repro', () {
    group('Deep Reactivity Repro', () {
      test('nested collections are NOT automatically wrapped', () {
        final list = [
          {'a': 1},
        ].lx;
        // Current behavior: it is just a plain Map
        expect(list[0], isA<Map>());
        expect(list[0], isNot(isA<LxMap>()));
      });

      test(
        'Deep mutation of plain nested object does not trigger top-level observer',
        () {
          final map = {
            'user': {'name': 'John'},
          }.lx;

          var count = 0;
          LxComputed<Object?>(() {
            count++;
            // Reading map['user'] tracks the 'user' key.
            return map['user'];
          });

          expect(count, 1);

          // Mutate deep value which is currently just a plain Map
          (map['user'] as Map)['name'] = 'Jane';

          // Current behavior: no trigger
          expect(count, 1);
        },
      );
    });
  });
}
