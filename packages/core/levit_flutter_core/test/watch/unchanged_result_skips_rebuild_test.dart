import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter_core/levit_flutter_core.dart';

class _Limit {
  final int value;
  _Limit(this.value);
}

Widget _app(Widget child) =>
    Directionality(textDirection: TextDirection.ltr, child: child);

void main() {
  /// Every widget that shows [source] as text and counts its builds.
  Map<String,
          Widget Function(LxComputed<Object?> source, void Function() built)>
      widgets() => {
            'LWatch': (source, built) => LWatch(() {
                  built();
                  return Text('${source.value}');
                }),
            'LWatch.value': (source, built) =>
                LWatch.value<Object?>(source, (value) {
                  built();
                  return Text('$value');
                }),
          };

  for (final MapEntry(key: name, value: create) in widgets().entries) {
    group(name, () {
      testWidgets('rebuilds only when the computed result changes',
          (tester) async {
        final count = 0.lx;
        final isLong = LxComputed(() => count.value >= 5);
        var builds = 0;
        await tester.pumpWidget(_app(create(isLong, () => builds++)));
        expect(builds, 1);

        for (var i = 1; i < 5; i++) {
          count.value = i;
          await tester.pump();
        }
        expect(builds, 1);
        expect(find.text('false'), findsOneWidget);

        count.value = 5;
        await tester.pump();
        expect(builds, 2);
        expect(find.text('true'), findsOneWidget);

        count.value = 6;
        await tester.pump();
        expect(builds, 2);

        count.value = 0;
        await tester.pump();
        expect(builds, 3);
        expect(find.text('false'), findsOneWidget);
      });

      testWidgets('computes once per frame however often the source changes',
          (tester) async {
        final count = 0.lx;
        var runs = 0;
        final parity = LxComputed(() {
          runs++;
          return count.value.isEven;
        });
        await tester.pumpWidget(_app(create(parity, () {})));
        final before = runs;

        for (var i = 1; i <= 10; i++) {
          count.value = i;
        }
        await tester.pump();
        expect(runs - before, 1);
      });

      testWidgets('rebuilds when the same object is returned after a mutation',
          (tester) async {
        final revision = 0.lx;
        final items = <int>[];
        final view = LxComputed<Object?>(() {
          revision();
          return items;
        });
        await tester.pumpWidget(_app(create(view, () {})));
        expect(find.text('[]'), findsOneWidget);

        items.add(1);
        revision.value++;
        await tester.pump();
        expect(find.text('[1]'), findsOneWidget);
      });

      testWidgets('shows an error and recovers from it', (tester) async {
        final count = 0.lx;
        final checked = LxComputed(() {
          if (count.value == 1) throw StateError('one');
          return 'ok';
        });
        var builds = 0;
        await tester.pumpWidget(_app(create(checked, () => builds++)));

        count.value = 1;
        await tester.pump();
        expect(tester.takeException(), isStateError);
        expect(find.text('ok'), findsNothing);

        // The result equals the one from before the failure.
        count.value = 2;
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.text('ok'), findsOneWidget);
        final recovered = builds;

        count.value = 3;
        await tester.pump();
        expect(builds, recovered);
      });

      testWidgets('still rebuilds with its parent', (tester) async {
        final count = 0.lx;
        final parity = LxComputed(() => count.value.isEven);
        var builds = 0;
        await tester.pumpWidget(_app(create(parity, () => builds++)));

        count.value = 2;
        await tester.pumpWidget(_app(create(parity, () => builds++)));
        expect(builds, 2);
        await tester.pump();
        expect(builds, 2);
      });

      testWidgets('rebuilds for another reason that is pending as well',
          (tester) async {
        final count = 0.lx;
        final parity = LxComputed(() => count.value.isEven);
        var builds = 0;
        await tester.pumpWidget(_app(create(parity, () => builds++)));
        final element = tester.element(find.byWidgetPredicate((w) =>
            w is LWatch ||
            w.runtimeType.toString().startsWith('_LValueWatch')));

        element.markNeedsBuild();
        count.value = 2;
        await tester.pump();
        expect(builds, 2);

        count.value = 4;
        element.markNeedsBuild();
        await tester.pump();
        expect(builds, 3);
      });

      testWidgets('resolves scoped dependencies while checking the result',
          (tester) async {
        final count = 0.lx;
        final reached = LxComputed(
            () => count.value > 0 && count.value >= Ls.find<_Limit>().value);
        var builds = 0;
        await tester.pumpWidget(_app(LScope(
          configure: (scope) => scope.put<_Limit>(() => _Limit(3)),
          child: create(reached, () => builds++),
        )));

        count.value = 2;
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(builds, 1);

        count.value = 3;
        await tester.pump();
        expect(find.text('true'), findsOneWidget);
      });

      testWidgets('releases the sources when it unmounts', (tester) async {
        final count = 0.lx;
        final parity = LxComputed(() => count.value.isEven);
        await tester.pumpWidget(_app(create(parity, () {})));
        expect(count.hasListener, isTrue);

        await tester.pumpWidget(const SizedBox());
        expect(parity.hasListener, isFalse);
        expect(count.hasListener, isFalse);
      });
    });
  }

  testWidgets('LWatch.status skips an equal status of a computed value',
      (tester) async {
    final count = 0.lx;
    final status =
        LxComputed<LxStatus<bool>>(() => LxSuccess(count.value >= 2));
    var builds = 0;
    await tester.pumpWidget(_app(LWatch.status<bool>(
      status,
      onSuccess: (value) {
        builds++;
        return Text('$value');
      },
    )));

    count.value = 1;
    await tester.pump();
    expect(builds, 1);

    count.value = 2;
    await tester.pump();
    expect(builds, 2);
    expect(find.text('true'), findsOneWidget);
  });

  group('LWatch with several sources', () {
    testWidgets('skips while no computed result changes', (tester) async {
      final a = 0.lx;
      final b = 0.lx;
      final label = 'x'.lx;
      final aHigh = LxComputed(() => a.value > 10);
      final bHigh = LxComputed(() => b.value > 10);
      var builds = 0;
      await tester.pumpWidget(_app(LWatch(() {
        builds++;
        return Text('${label.value} ${aHigh.value} ${bHigh.value}');
      })));

      a.value = 1;
      b.value = 1;
      await tester.pump();
      expect(builds, 1);

      b.value = 11;
      await tester.pump();
      expect(builds, 2);
      expect(find.text('x false true'), findsOneWidget);

      // A plain source always rebuilds, in either order.
      a.value = 2;
      label.value = 'y';
      await tester.pump();
      expect(builds, 3);
      label.value = 'z';
      a.value = 3;
      await tester.pump();
      expect(builds, 4);
      expect(find.text('z false true'), findsOneWidget);
    });

    testWidgets('follows a computed value that it stops and starts reading',
        (tester) async {
      final show = true.lx;
      final count = 0.lx;
      final high = LxComputed(() => count.value > 10);
      var builds = 0;
      await tester.pumpWidget(_app(LWatch(() {
        builds++;
        return Text(show.value ? '${high.value}' : 'hidden');
      })));

      show.value = false;
      await tester.pump();
      expect(high.hasListener, isFalse);
      count.value = 11;
      await tester.pump();
      expect(builds, 2);

      show.value = true;
      await tester.pump();
      expect(find.text('true'), findsOneWidget);
      count.value = 12;
      await tester.pump();
      expect(builds, 3);
      count.value = 0;
      await tester.pump();
      expect(find.text('false'), findsOneWidget);
    });

    testWidgets('a value the failed builder did not reach still repairs it',
        (tester) async {
      final a = 0.lx;
      final b = 0.lx;
      final first = LxComputed(() => a.value);
      final second = LxComputed(() => b.value);
      var fail = false;
      await tester.pumpWidget(_app(LWatch(() {
        final x = first.value;
        if (fail) throw StateError('failed');
        return Text('$x ${second.value}');
      })));

      fail = true;
      a.value = 1;
      b.value = 1;
      await tester.pump();
      expect(tester.takeException(), isStateError);

      fail = false;
      b.value = 2;
      await tester.pump();
      expect(find.text('1 2'), findsOneWidget);
    });
  });

  testWidgets('a chain of computed values stops at the first equal result',
      (tester) async {
    final count = 0.lx;
    final tens = LxComputed(() => count.value ~/ 10);
    final label = LxComputed(() => 'page ${tens.value}');
    var builds = 0;
    await tester.pumpWidget(_app(LWatch(() {
      builds++;
      return Text(label.value);
    })));

    count.value = 9;
    await tester.pump();
    expect(builds, 1);
    count.value = 10;
    await tester.pump();
    expect(builds, 2);
    expect(find.text('page 1'), findsOneWidget);
  });

  testWidgets('a widget mounted while a shared value fails recovers with it',
      (tester) async {
    final count = 0.lx;
    final checked = LxComputed(() {
      if (count.value == 1) throw StateError('one');
      return 'ok ${count.value}';
    });
    Widget reader() => LWatch(() => Text(checked.value));
    await tester.pumpWidget(_app(Stack(children: [reader()])));

    count.value = 1;
    await tester.pump();
    expect(tester.takeException(), isStateError);
    await tester.pumpWidget(_app(Stack(children: [reader(), reader()])));
    // Both widgets report the error.
    expect(tester.takeException(), isNotNull);

    count.value = 2;
    await tester.pump();
    expect(find.text('ok 2'), findsNWidgets(2));
  });

  testWidgets('a value that changed before it was shown builds once',
      (tester) async {
    final count = 0.lx;
    final doubled = LxComputed(() => count.value * 2);
    count.value = 2;
    var builds = 0;
    await tester.pumpWidget(_app(LWatch(() {
      builds++;
      return Text('${doubled.value}');
    })));
    expect(builds, 1);
    expect(find.text('4'), findsOneWidget);
  });

  testWidgets('refresh shows an object that changed without a reactive write',
      (tester) async {
    final source = 0.lx;
    final items = <int>[];
    final view = LxComputed(() {
      source();
      return items;
    });
    await tester.pumpWidget(_app(LWatch(() => Text('${view.value}'))));

    items.add(1);
    view.refresh();
    await tester.pump();
    expect(find.text('[1]'), findsOneWidget);
  });

  testWidgets('a source that changes while the result is checked rebuilds',
      (tester) async {
    final show = false.lx;
    late final LxComputed<int> total;
    final extra = _StartingSource();
    total = LxComputed(() => show.value ? extra.value : 0);
    await tester.pumpWidget(_app(LWatch(() => Text('${total.value}'))));

    show.value = true;
    await tester.pump();
    await tester.pump();
    expect(find.text('7'), findsOneWidget);
  });

  testWidgets('values created by a getter on every read stay live',
      (tester) async {
    final count = 0.lx;
    LxComputed<bool> isHigh() => LxComputed(() => count.value > 2);
    var builds = 0;
    await tester.pumpWidget(_app(LWatch(() {
      builds++;
      return Text('${isHigh().value}');
    })));

    count.value = 1;
    await tester.pump();
    expect(builds, 1);
    count.value = 3;
    await tester.pump();
    expect(find.text('true'), findsOneWidget);
    count.value = 0;
    await tester.pump();
    expect(find.text('false'), findsOneWidget);
  });
}

/// Changes its value as soon as something listens to it.
class _StartingSource extends LxVar<int> {
  _StartingSource() : super(0);

  @override
  void addListener(void Function() listener) {
    super.addListener(listener);
    value = 7;
  }
}
