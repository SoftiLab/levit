import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_dart_core/spi.dart';
import 'package:levit_flutter_core/levit_flutter_core.dart';

class _Row extends LevitController {
  _Row(String label) : status = label.lxVar(name: 'status');

  final LxVar<String> status;
  final alternate = 'alternate'.lxVar(name: 'status');
  final selected = false.lx;
}

void main() {
  tearDown(() {
    LxSpi.proxy = null;
  });

  group('LWatch dependency tracking and subscription transitions', () {
    testWidgets('a failed subscription can switch to a healthy set of sources',
        (tester) async {
      final mode = 0.lx;
      final broken = LxVar<int>(0, onListen: () => throw StateError('listen'));
      final healthy = 1.lx;
      var result = 0;
      await tester.pumpWidget(LWatch(() {
        switch (mode()) {
          case 1:
            result = broken();
          case 2:
            result = healthy();
        }
        return const SizedBox();
      }));
      mode.value = 1;
      await tester.pump();
      expect(tester.takeException(), isStateError);
      mode.value = 2;
      await tester.pump();
      expect(tester.takeException(), isNull);
      healthy.value = 42;
      await tester.pump();
      expect(result, 42);
      await tester.pumpWidget(const SizedBox());
      await mode.dispose();
      await broken.dispose();
      await healthy.dispose();
    });

    testWidgets('wide repeated reads keep only the current subscriptions', (
      tester,
    ) async {
      final sources = List.generate(24, (i) => i.lx);
      final all = List.generate(sources.length, (i) => i);
      var order = [...all, ...all];
      var builds = 0;
      var total = 0;
      await tester.pumpWidget(
        LWatch(() {
          builds++;
          total = order.fold(0, (sum, i) => sum + sources[i]());
          return const SizedBox();
        }),
      );

      for (final next in [
        [...all, ...all],
        [...all, ...all, ...all.take(5)],
        [...all, ...all, 17, 2],
        [...all.take(12), 3, 22, 20, 22],
        [...all.take(12), 3, 22, 20, 22, ...all.take(12), 16],
        [...all.take(10), 23, 21],
        [0],
        all.reversed.toList(),
        <int>[],
      ]) {
        order = next;
        final previous = builds;
        sources.first.value++;
        await tester.pump();
        expect(builds, previous + 1);
        expect(total, order.fold<int>(0, (sum, i) => sum + sources[i]()));
        for (final i in all) {
          expect(sources[i].hasListener, order.contains(i), reason: 'input $i');
        }
      }
      await tester.pumpWidget(const SizedBox());
      for (final source in sources) {
        await source.dispose();
      }
    });

    testWidgets('switching dependencies removes obsolete listeners', (
      tester,
    ) async {
      final s1 = 0.lx;
      final s2 = 0.lx;
      addTearDown(() async {
        await s1.dispose();
        await s2.dispose();
      });

      await tester.pumpWidget(
        LWatch(() => SizedBox(width: s1.value.toDouble())),
      );
      expect(s1.hasListener, isTrue);
      expect(s2.hasListener, isFalse);

      await tester.pumpWidget(
        LWatch(
          () => SizedBox(
            width: s1.value.toDouble(),
            height: s2.value.toDouble(),
          ),
        ),
      );
      expect(s1.hasListener, isTrue);
      expect(s2.hasListener, isTrue);

      await tester.pumpWidget(LWatch(() => const SizedBox.shrink()));
      expect(s1.hasListener, isFalse);
      expect(s2.hasListener, isFalse);

      await tester.pumpWidget(
        LWatch(() => SizedBox(width: s1.value.toDouble())),
      );
      expect(s1.hasListener, isTrue);

      await tester.pumpWidget(LWatch(() => const SizedBox.shrink()));
      expect(s1.hasListener, isFalse);
    });

    testWidgets('LWatch cleans up subscriptions when branches drop a source', (
      tester,
    ) async {
      final notifier = 0.lx;
      final toggle = true.lx;
      addTearDown(() async {
        await notifier.dispose();
        await toggle.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: LWatch(
            () => toggle.value
                ? Text('V: ${notifier.value}')
                : const Text('V: Clean'),
            debugLabel: 'branch_watch',
          ),
        ),
      );
      expect(find.text('V: 0'), findsOneWidget);
      expect(notifier.hasListener, isTrue);

      toggle.value = false;
      await tester.pump();
      expect(find.text('V: Clean'), findsOneWidget);
      expect(notifier.hasListener, isFalse);
    });

    testWidgets('LWatch slow path subscription churn and stream binding', (
      tester,
    ) async {
      final rx1 = 1.lx;
      final rx2 = 2.lx;
      final rx3 = 3.lx;
      final rx4 = 4.lx;
      addTearDown(() async {
        await rx1.dispose();
        await rx2.dispose();
        await rx3.dispose();
        await rx4.dispose();
      });

      int mode = 0;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: LWatch(() {
            if (mode == 0) return Text('${rx1.value} ${rx2.value}');
            if (mode == 1) {
              return Text('${rx2.value} ${rx3.value} ${rx4.value}');
            }
            return const Text('Done');
          }, debugLabel: 'TestWatch'),
        ),
      );

      mode = 1;
      rx1.value++;
      await tester.pump();
      expect(find.text('2 3 4'), findsOneWidget);

      rx1.value = 99;
      await tester.pump();
      expect(find.text('2 3 4'), findsOneWidget);

      rx2.value = 22;
      await tester.pump();
      expect(find.text('22 3 4'), findsOneWidget);

      final streamCtrl = StreamController<int>.broadcast();
      addTearDown(streamCtrl.close);
      final rxStream = LxInt(0);
      addTearDown(rxStream.dispose);
      rxStream.bind(streamCtrl.stream);

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: LWatch(() => Text('StreamVal: ${rxStream.value}')),
        ),
      );

      streamCtrl.add(100);
      await tester.pump();
      await tester.pump(Duration.zero);
      expect(find.text('StreamVal: 100'), findsOneWidget);

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: LWatch(() => const Text('NoStream')),
        ),
      );

      streamCtrl.add(200);
      await tester.pump(Duration.zero);
      expect(find.text('NoStream'), findsOneWidget);
    });

    testWidgets('a watch follows its sources while their number changes', (
      tester,
    ) async {
      final sources = List.generate(40, (i) => i.lx);
      final shown = <int>{}.lx;
      var sum = 0;

      await tester.pumpWidget(
        LWatch(() {
          sum = 0;
          for (final index in shown.value) {
            sum += sources[index].value + sources[index].value;
          }
          return const SizedBox();
        }),
      );

      Future<void> show(Set<int> indexes) async {
        shown.value = indexes;
        await tester.pump();
        for (var i = 0; i < sources.length; i++) {
          expect(
            sources[i].hasListener,
            indexes.contains(i),
            reason: 'source $i while showing $indexes',
          );
        }
        for (final index in indexes) {
          sources[index].value++;
        }
        await tester.pump();
        expect(
          sum,
          indexes.fold(0, (acc, index) => acc + 2 * sources[index].value),
        );
      }

      await show({0, 1, 2});
      await show({2, 1, 5, 6});
      await show({for (var i = 0; i < 40; i++) i});
      await show({for (var i = 39; i > 10; i -= 2) i});
      await show({3, 39});
      await show({});
      await show({for (var i = 0; i < 9; i++) i});

      await tester.pumpWidget(const SizedBox());
      expect(sources.any((source) => source.hasListener), isFalse);
      for (final s in sources) {
        await s.dispose();
      }
      await shown.dispose();
    });

    testWidgets(
      'LWatch replaces disposed logical reactive in multi-dependency builds',
      (tester) async {
        final anchor = 0.lx.named('anchor').ownedBy('owner:multi');
        var target = 'first'.lx.named('target').ownedBy('owner:multi');

        await tester.pumpWidget(
          MaterialApp(
            home: LWatch(() => Text('${anchor.value}:${target.value}')),
          ),
        );
        expect(find.text('0:first'), findsOneWidget);

        await target.dispose();
        target = 'second'.lx.named('target').ownedBy('owner:multi');
        anchor.value = 1;
        await tester.pump();
        expect(find.text('1:second'), findsOneWidget);

        target.value = 'third';
        await tester.pump();
        expect(find.text('1:third'), findsOneWidget);

        await anchor.dispose();
        await target.dispose();
      },
    );

    testWidgets('switching factory rows follows only the new status', (
      tester,
    ) async {
      final scope = Levit.createScope('rows');
      addTearDown(scope.dispose);
      var id = 0;
      scope.putFactory(() => _Row('row ${++id}'));
      final first = scope.find<_Row>();
      final second = scope.find<_Row>();
      expect(first.status.ownerId, isNotNull);
      expect(first.status.ownerId, second.status.ownerId);
      var builds = 0;
      Widget row(_Row item) => LWatch(() {
            builds++;
            return Text(item.status(), textDirection: TextDirection.ltr);
          });

      await tester.pumpWidget(row(first));
      expect(find.text('row 1'), findsOneWidget);
      await tester.pumpWidget(row(second));
      expect(find.text('row 2'), findsOneWidget);
      expect(first.status.hasListener, isFalse);
      expect(second.status.hasListener, isTrue);
      final before = builds;
      first.status.value = 'obsolete';
      await tester.pump();
      expect(builds, before);
      second.status.value = 'updated';
      await tester.pump();
      expect(find.text('updated'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(second.status.hasListener, isFalse);
    });

    testWidgets('conditional reads follow distinct fields with shared metadata',
        (
      tester,
    ) async {
      final scope = Levit.createScope('fields');
      addTearDown(scope.dispose);
      final row = scope.put(() => _Row('primary'));
      await tester.pumpWidget(
        LWatch(
          () => Text(
            row.selected() ? row.alternate() : row.status(),
            textDirection: TextDirection.ltr,
          ),
        ),
      );
      for (final label in ['status', null, 'changed']) {
        row.status.name = row.alternate.name = label;
        if (label != 'status') {
          row.status.ownerId = row.alternate.ownerId = label;
        }
        row.selected.value = true;
        await tester.pump();
        expect(find.text('alternate'), findsOneWidget);
        expect(row.status.hasListener, isFalse);
        expect(row.alternate.hasListener, isTrue);
        row.selected.value = false;
        await tester.pump();
        expect(find.text('primary'), findsOneWidget);
        expect(row.alternate.hasListener, isFalse);
        expect(row.status.hasListener, isTrue);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      expect(row.selected.hasListener, isFalse);
      expect(row.status.hasListener, isFalse);
    });
  });

  group('LWatch deferred reads, collection entries, selectors, and invariants',
      () {
    testWidgets(
      'a read inside a LayoutBuilder callback is not tracked by the outer watch, while a leaf LWatch and eager read update',
      (tester) async {
        final count = 0.lx;
        addTearDown(count.dispose);

        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: LWatch(() {
              final eager = count.value;
              return LayoutBuilder(
                builder: (context, constraints) => Column(
                  children: [
                    Text('deferred ${count.value}'),
                    Text('eager $eager'),
                    LWatch(() => Text('leaf ${count.value}')),
                  ],
                ),
              );
            }),
          ),
        );
        expect(find.text('deferred 0'), findsOneWidget);

        count.value = 1;
        await tester.pump();
        expect(find.text('eager 1'), findsOneWidget);
        expect(find.text('leaf 1'), findsOneWidget);
      },
    );

    testWidgets(
      'without an eager read, a deferred LayoutBuilder read stays stale until rebuilt',
      (tester) async {
        final count = 0.lx;
        addTearDown(count.dispose);

        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: LWatch(
              () => LayoutBuilder(
                builder: (context, constraints) => Column(
                  children: [
                    Text('deferred ${count.value}'),
                    LWatch(() => Text('leaf ${count.value}')),
                  ],
                ),
              ),
            ),
          ),
        );

        count.value = 1;
        await tester.pump();
        expect(find.text('deferred 0'), findsOneWidget);
        expect(find.text('leaf 1'), findsOneWidget);
      },
    );

    testWidgets('nullable reads in a build never mutate the source', (
      tester,
    ) async {
      final value = LxVar<String?>('kept');
      var changes = 0;
      value.addListener(() => changes++);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: LWatch(() => Text(value() ?? 'empty')),
        ),
      );
      expect(find.text('kept'), findsOneWidget);
      expect(changes, 0);
      value.value = null;
      await tester.pump();
      expect(find.text('empty'), findsOneWidget);
      expect(changes, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      await value.dispose();
    });

    for (final (before, after) in [
      (false, false),
      (true, false),
      (false, true),
      (true, true),
    ]) {
      testWidgets(
        'LWatch follows an entry that only its old dependency observed (several reads before: $before, after: $after)',
        (tester) async {
          final prices = LxMap<String, int>(initial: {'a': 1});
          final discount = LxComputed(() => prices['a']! - 1);
          final other = 0.lx;
          void keep() {}
          discount.addListener(keep);
          var direct = false;
          late StateSetter update;

          await tester.pumpWidget(
            Directionality(
              textDirection: TextDirection.ltr,
              child: StatefulBuilder(
                builder: (_, setState) {
                  update = setState;
                  return LWatch(() {
                    final extra = (direct ? after : before) ? other.value : 0;
                    return Text(
                      '${(direct ? prices['a']! : discount.value) + extra}',
                    );
                  });
                },
              ),
            ),
          );
          discount.removeListener(keep);
          update(() => direct = true);
          await tester.pump();
          prices['a'] = 50;
          await tester.pump();

          expect(find.text('50'), findsOneWidget);
          await tester.pumpWidget(const SizedBox());
          expect(prices.observedChannelCount, 0);
        },
      );
    }

    int failsAtFour(int value) =>
        value == 4 ? throw StateError('four') : value * 10;

    for (final sources in [1, 2]) {
      testWidgets(
        'LWatch with $sources sources shows a failing selector and its recovery',
        (tester) async {
          final source = 1.lx;
          final other = 0.lx;
          final selected = source.select(failsAtFour);
          await tester.pumpWidget(
            LWatch(() {
              final prefix = sources == 2 ? '${other.value}:' : '';
              try {
                return Text(
                  '$prefix${selected.value}',
                  textDirection: TextDirection.ltr,
                );
              } on StateError {
                return const Text('error', textDirection: TextDirection.ltr);
              }
            }),
          );
          expect(find.textContaining('10'), findsOneWidget);

          source.value = 4;
          await tester.pump();
          expect(find.text('error'), findsOneWidget);

          source.value = 1;
          await tester.pump();
          expect(find.textContaining('10'), findsOneWidget);

          await tester.pumpWidget(const SizedBox.shrink());
          expect(selected.hasListener, isFalse);
        },
      );
    }

    testWidgets('LWatch rebuilds when a value derived from a selector fails', (
      tester,
    ) async {
      final source = 1.lx;
      final selected = source.select(failsAtFour);
      final label = LxComputed(() => 'v${selected.value}');
      await tester.pumpWidget(
        LWatch(() => Text(label.value, textDirection: TextDirection.ltr)),
      );

      source.value = 4;
      await tester.pump();
      expect(tester.takeException(), isStateError);

      source.value = 1;
      await tester.pump();
      expect(find.text('v10'), findsOneWidget);
    });

    testWidgets('watches share one run of an unobserved computed value', (
      tester,
    ) async {
      final items = [3, 1, 2].lx;
      addTearDown(() => unawaited(items.dispose()));
      var runs = 0;
      final sorted = LxComputed(() {
        runs++;
        return items.isEmpty ? const <int>[] : (items.toList()..sort());
      });

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Column(
            children: [
              LWatch(() => Text('${sorted.value.length} items')),
              LWatch(
                () => Text('${sorted.value.first} to ${sorted.value.last}'),
              ),
            ],
          ),
        ),
      );
      expect(find.text('1 to 3'), findsOneWidget);

      runs = 0;
      items.add(9);
      await tester.pump();

      expect(find.text('4 items'), findsOneWidget);
      expect(find.text('1 to 9'), findsOneWidget);
      expect(runs, 1);
    });

    testWidgets('LWatch re-entrant build preserves active proxy', (
      tester,
    ) async {
      final watchKey = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(home: LWatch(() => Container(), key: watchKey)),
      );

      final element = tester.element(find.byKey(watchKey)) as ComponentElement;
      LxSpi.proxy = element as LevitReactiveObserver;
      addTearDown(() => LxSpi.proxy = null);

      expect(
        // ignore: invalid_use_of_protected_member
        () => element.build(),
        returnsNormally,
      );
      expect(LxSpi.proxy, equals(element));
    });

    testWidgets(
      'LWatch preserves subscription invariants when adding a new dependency throws during transition',
      (tester) async {
        final modeSource = 0.lx;
        final mode = LxComputed(() => modeSource.value > 0);
        final aSource = 1.lx;
        final a = LxComputed(() => aSource.value * 2);
        var failListen = true;
        final b = LxVar<int>(
          2,
          onListen: () {
            if (failListen) {
              failListen = false;
              throw StateError('b-onListen-failed');
            }
          },
        );

        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: LWatch(() {
              if (!mode.value) return Text('single:${mode.value}');
              return Text('multi:${mode.value}:${a.value}:${b.value}');
            }),
          ),
        );
        expect(find.text('single:false'), findsOneWidget);

        modeSource.value = 1;
        await tester.pump();
        expect(tester.takeException(), isA<StateError>());

        modeSource.value = 2;
        await tester.pump();
        expect(tester.takeException(), isNull);

        aSource.value = 10;
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.text('multi:true:20:2'), findsOneWidget);

        await tester.pumpWidget(const SizedBox());
        await mode.dispose();
        await modeSource.dispose();
        await a.dispose();
        await aSource.dispose();
        await b.dispose();
      },
    );
  });
}
