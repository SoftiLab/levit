import 'dart:async';

import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

class _Recorder extends LevitReactiveMiddleware {
  final visible = <Object?>[];

  @override
  void Function(LxReactive)? get onInit => (reactive) {
        if (!reactive.isSensitive) visible.add(reactive.value);
      };

  @override
  LevitReactiveOnSet? get onSet => (next, reactive, change) => (value) {
        if (!reactive.isSensitive) visible.add(change.newValue);
        next(value);
      };
}

void main() {
  group('derived value batch freshness', () {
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
        quantity
            .addListener(() => seen.add('${quantity.value}:${total.value}'));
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

    test('random writes, batches and reads always match direct computation',
        () {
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
  });

  group('derived value invalidation', () {
    test('explicit refresh invalidates inactive and observed consumers',
        () async {
      var rate = 2;
      final amount = 10.lx;
      final price = LxComputed(() => rate * amount.value);
      final total = LxComputed(() => price.value + 5);
      expect(total.value, 25);
      rate = 3;
      price.refresh();
      expect(total.value, 35);
      final values = <int>[];
      total.addListener(() => values.add(total.value));
      expect(total.value, 35);
      values.clear();
      rate = 4;
      price.refresh();
      expect(values, [45]);
      rate = 5;
      price.refresh();
      expect(values, [45, 55]);
      await total.dispose();
      await price.dispose();
      await amount.dispose();
    });

    test('fixing a newly read input recovers a failed eager branch', () async {
      final enabled = false.lx;
      final divisor = 0.lx;
      final result = LxComputed(() => enabled.value ? 10 ~/ divisor.value : 5,
          eager: true);
      final values = <int>[];
      result.addListener(() => values.add(result.value));
      expect(() => enabled.value = true, throwsA(isA<UnsupportedError>()));
      divisor.value = 1;
      expect(values, [10]);
      enabled.value = false;
      expect(divisor.hasListener, isFalse);
      await result.dispose();
      await enabled.dispose();
      await divisor.dispose();
    });
  });

  group('derived sensitivity inheritance', () {
    test('derived values never expose a secret to initialization or changes',
        () {
      final token = LxVar('secret-1', isSensitive: true);
      final recorder = _Recorder();
      Lx.addMiddleware(recorder);
      addTearDown(() => Lx.removeMiddleware(recorder));

      final header = LxComputed(() => 'Bearer ${token.value}');
      final length = token.select((value) => value.length);
      header.addListener(() {});
      length.addListener(() {});
      token.value = 'secret-22';

      expect(header.value, 'Bearer secret-22');
      expect(header.isSensitive, isTrue);
      expect(length.isSensitive, isTrue);
      expect(header.toString(), 'LxComputed(***)');
      expect(recorder.visible, isEmpty);
    });

    test('sensitivity passes through chains, collections and declared values',
        () {
      final plain = 'x'.lx;
      final keys = LxList<String>(initial: ['k'], isSensitive: true);
      final public = <String>['p'].lx;
      final declared = LxComputed(() => 'd${plain.value}', isSensitive: true);

      expect(
          LxComputed(() => LxComputed(() => keys[0]).value).isSensitive, true);
      expect(LxComputed(() => declared.value).isSensitive, isTrue);
      expect(LxComputed(() => public[0] + plain.value).isSensitive, isFalse);
    });

    test('a branch that starts reading a secret becomes sensitive first', () {
      final signedIn = false.lx;
      final token = LxVar('secret', isSensitive: true);
      final observed = LxComputed(() => signedIn.value ? token.value : 'guest');
      final unobserved =
          LxComputed(() => signedIn.value ? token.value : 'guest');
      observed.addListener(() {});
      expect(observed.isSensitive, isFalse);
      expect('$unobserved', 'LxComputed(guest)');

      signedIn.value = true;

      expect(observed.value, 'secret');
      expect(observed.isSensitive, isTrue);
      expect('$unobserved', 'LxComputed(***)');
    });

    test('async computed values inherit sensitivity before publishing',
        () async {
      final token = LxVar('secret', isSensitive: true);
      final recorder = _Recorder();
      final profile = LxAsyncComputed(() async {
        await Future<void>.delayed(Duration.zero);
        return 'profile of ${token.value}';
      });
      profile.addListener(() {});
      Lx.addMiddleware(recorder);
      addTearDown(() => Lx.removeMiddleware(recorder));

      expect(await profile.wait, 'profile of secret');
      expect(profile.isSensitive, isTrue);
      expect(recorder.visible, isEmpty);
      await profile.dispose();
    });

    test('declaring a derived value visible stops inheritance', () {
      final token = LxVar<String?>('secret', isSensitive: true);
      final signedIn = LxComputed(() => token.value != null)
        ..isSensitive = false;
      signedIn.addListener(() {});

      token.value = null;

      expect(signedIn.value, isFalse);
      expect(signedIn.isSensitive, isFalse);
      expect('$signedIn', 'LxComputed(false)');
    });

    group('An async computed that reads an unobserved computed after an await',
        () {
      test('is sensitive before its result is published', () async {
        final recorder = _Recorder();
        Lx.addMiddleware(recorder);
        addTearDown(() => Lx.removeMiddleware(recorder));
        final token = LxComputed(() => 'secret', isSensitive: true);
        final header = LxAsyncComputed(() async {
          await null;
          return 'Bearer ${token.value}';
        });

        expect(await header.wait, 'Bearer secret');
        expect(header.isSensitive, isTrue);
        expect(recorder.visible.whereType<LxSuccess<String>>(), isEmpty);
      });

      test('runs again when that computed is refreshed', () async {
        var setting = 1;
        final config = LxComputed(() => setting);
        final result = LxAsyncComputed(() async {
          await null;
          return config.value;
        });
        result.addListener(() {});
        expect(await result.wait, 1);

        setting = 2;
        config.refresh();

        expect(await result.wait, 2);
        await result.dispose();
      });
    });
  });
}
