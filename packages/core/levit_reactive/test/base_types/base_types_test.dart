import 'dart:async';

import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

void main() {
  group('lx bool', () {
    group('LxBool', () {
      test('supports named metadata parameters and asReadable view', () {
        final flag = LxBool(false, name: 'isReady', isSensitive: true);
        expect(flag.value, isFalse);
        expect(flag.name, 'isReady');
        expect(flag.isSensitive, isTrue);
        expect(flag.asReadable, same(flag));
      });

      test('initial value can be set', () {
        final flag = LxBool(true);
        expect(flag.value, isTrue);
      });

      test('toggle works and triggers stream', () async {
        final flag = LxBool(false);
        final triggered = <bool>[];
        flag.stream.listen((v) => triggered.add(v));

        flag.toggle();

        await Future.delayed(Duration.zero);
        expect(triggered, equals([true]));
        expect(flag.value, isTrue);

        flag.toggle();
        await Future.delayed(Duration.zero);
        expect(triggered, equals([true, false]));
        expect(flag.value, isFalse);
      });

      test('setTrue works', () {
        final flag = LxBool(false);
        flag.setTrue();
        expect(flag.value, isTrue);
      });

      test('setFalse works', () {
        final flag = LxBool(true);
        flag.setFalse();
        expect(flag.value, isFalse);
      });

      test('setting same value does not trigger stream', () async {
        final flag = LxBool(true);
        final triggered = <bool>[];
        flag.stream.listen((_) => triggered.add(true));

        flag.setTrue(); // Already true

        await Future.delayed(Duration.zero);
        expect(triggered, isEmpty);
      });

      test('isTrue and isFalse getters work', () {
        final flag = LxBool(true);
        expect(flag.isTrue, isTrue);
        expect(flag.isFalse, isFalse);

        flag.toggle();
        expect(flag.isTrue, isFalse);
        expect(flag.isFalse, isTrue);
      });

      test('.lxBool extension works', () {
        final flag = false.lx;
        expect(flag, isA<LxBool>());
        expect(flag.value, isFalse);

        flag.toggle();
        expect(flag.value, isTrue);
      });
      test('LxBool alias shares operations and lifecycle hooks with LxVar', () {
        var listened = false;
        final LxVar<bool> flag = LxBool(false, onListen: () => listened = true);
        final LxBool aliased = flag;
        void listener() {}
        aliased.addListener(listener);
        expect(listened, isTrue);

        aliased.toggle();
        expect(flag.isTrue, isTrue);

        aliased.removeListener(listener);
        aliased.dispose();
      });
    });
  });

  group('lx num', () {
    group('LxNum operations', () {
      test('LxInt operations', () {
        final count = 0.lx;

        count.increment();
        expect(count.value, 1);

        count.decrement();
        expect(count.value, 0);

        count.add(5);
        expect(count.value, 5);

        count.subtract(2);
        expect(count.value, 3);

        count.multiply(4);
        expect(count.value, 12);

        count.divide(5); // 12 ~/ 5 = 2
        expect(count.value, 2);

        count.mod(3);
        expect(count.value, 2);

        count.clampValue(0, 1);
        expect(count.value, 1);

        count.negate();
        expect(count.value, -1);
      });

      test('LxDouble operations', () {
        final price = 10.0.lx;

        price.divide(4);
        expect(price.value, 2.5);

        price.add(1.5);
        expect(price.value, 4.0);

        price.subtract(1.0);
        expect(price.value, 3.0);

        price.multiply(2.5);
        expect(price.value, 7.5);

        price.mod(2.0);
        expect(price.value, 1.5);

        price.negate();
        expect(price.value, -1.5);

        price.clampValue(0.0, 10.0);
        expect(price.value, 0.0);
      });

      test('LxInt divide throws on division by zero', () {
        final count = 1.lx;
        expect(() => count.divide(0), throwsA(isA<ArgumentError>()));
      });

      test('LxInt and LxDouble aliases share operations with LxVar', () {
        final LxVar<int> count = LxVar<int>(2, name: 'count');
        final LxInt aliasedCount = count;
        aliasedCount.increment();
        expect(count.value, 3);

        final LxVar<double> amount = LxVar<double>(4.0, name: 'amount');
        final LxDouble aliasedAmount = amount;
        aliasedAmount.divide(2);
        expect(amount.value, 2.0);
      });
    });
  });

  group('lx readable and named metadata', () {
    group('asReadable across reactive primitives', () {
      test('exposes observation-only LxReadable views on LxBase subclasses',
          () {
        final variable = LxVar<int>(1, name: 'count');
        final flag = LxBool(true, name: 'flag');
        final list = LxList<String>(initial: ['a'], name: 'items');
        final map = LxMap<String, int>(initial: {'a': 1}, name: 'scores');
        final set = LxSet<int>(initial: {1}, name: 'ids');
        final computed = LxComputed<int>(() => variable.value * 2);

        final LxReadable<int> readableVar = variable.asReadable;
        final LxReadable<bool> readableFlag = flag.asReadable;
        final LxReadable<List<String>> readableList = list.asReadable;
        final LxReadable<Map<String, int>> readableMap = map.asReadable;
        final LxReadable<Set<int>> readableSet = set.asReadable;
        final LxReadable<int> readableComputed = computed.asReadable;

        expect(readableVar.value, 1);
        expect(readableFlag.value, isTrue);
        expect(readableList.value, ['a']);
        expect(readableMap.value, {'a': 1});
        expect(readableSet.value, {1});
        expect(readableComputed.value, 2);

        variable.value = 5;
        expect(readableVar.value, 5);
        expect(readableComputed.value, 10);

        computed.dispose();
        set.dispose();
        map.dispose();
        list.dispose();
        flag.dispose();
        variable.dispose();
      });
    });

    group('named metadata parameters on reactive collection constructors', () {
      test('LxList supports named initial, name, and isSensitive', () {
        final list = LxList<int>(
          initial: [1, 2],
          name: 'rows',
          isSensitive: true,
        );
        final copied = LxList<int>.from(
          [3, 4],
          name: 'copiedRows',
          isSensitive: true,
        );

        expect(list, [1, 2]);
        expect(list.name, 'rows');
        expect(list.isSensitive, isTrue);

        expect(copied, [3, 4]);
        expect(copied.name, 'copiedRows');
        expect(copied.isSensitive, isTrue);

        list.dispose();
        copied.dispose();
      });

      test('LxMap supports named initial, name, and isSensitive', () {
        final map = LxMap<String, int>(
          initial: {'a': 1},
          name: 'tokens',
          isSensitive: true,
        );
        final copied = LxMap<String, int>.from(
          {'b': 2},
          name: 'copiedTokens',
          isSensitive: true,
        );

        expect(map['a'], 1);
        expect(map.name, 'tokens');
        expect(map.isSensitive, isTrue);

        expect(copied['b'], 2);
        expect(copied.name, 'copiedTokens');
        expect(copied.isSensitive, isTrue);

        map.dispose();
        copied.dispose();
      });

      test('LxSet supports named initial, name, and isSensitive', () {
        final set = LxSet<String>(
          initial: {'x'},
          name: 'tags',
          isSensitive: true,
        );
        final copied = LxSet<String>.from(
          ['y'],
          name: 'copiedTags',
          isSensitive: true,
        );

        expect(set, {'x'});
        expect(set.name, 'tags');
        expect(set.isSensitive, isTrue);

        expect(copied, {'y'});
        expect(copied.name, 'copiedTags');
        expect(copied.isSensitive, isTrue);

        set.dispose();
        copied.dispose();
      });
    });
  });
}
