import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter_core/levit_flutter_core.dart';

class TestReactive<T> extends LxVar<T> {
  TestReactive(super.initial);
}

void main() {
  group('LWatch Dependency Tracking', () {
    testWidgets('wide repeated reads keep only the current subscriptions',
        (tester) async {
      final sources = List.generate(24, (i) => i.lx);
      final all = List.generate(sources.length, (i) => i);
      var order = [...all, ...all];
      var builds = 0;
      var total = 0;
      await tester.pumpWidget(LWatch(() {
        builds++;
        total = order.fold(0, (sum, i) => sum + sources[i]());
        return const SizedBox();
      }));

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
        await source.close();
      }
    });

    testWidgets('LWatch auto-tracks dependencies', (tester) async {
      final rx = TestReactive<int>(0);
      int buildCount = 0;

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: LWatch(() {
            buildCount++;
            return Text('Value: ${rx.value}');
          }),
        ),
      );

      expect(find.text('Value: 0'), findsOneWidget);
      expect(buildCount, 1);

      rx.value = 1;
      await tester.pump();

      expect(find.text('Value: 1'), findsOneWidget);
      expect(buildCount, 2);
    });

    testWidgets(
      'LWatch handles multiple dependencies (Fast Path -> Slow Path)',
      (tester) async {
        final rx1 = TestReactive<int>(0);
        final rx2 = TestReactive<int>(10);
        int buildCount = 0;

        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: LWatch(() {
              buildCount++;
              return Text('${rx1.value} - ${rx2.value}');
            }),
          ),
        );

        expect(find.text('0 - 10'), findsOneWidget);
        expect(buildCount, 1);

        rx1.value = 1;
        await tester.pump();
        expect(find.text('1 - 10'), findsOneWidget);
        expect(buildCount, 2);

        rx2.value = 20;
        await tester.pump();
        expect(find.text('1 - 20'), findsOneWidget);
        expect(buildCount, 3);
      },
    );

    testWidgets('LWatch cleanup on dependencies change', (tester) async {
      final rxA = TestReactive<String>('A');
      final rxB = TestReactive<String>('B');
      final toggle = TestReactive<bool>(true);

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: LWatch(() {
            if (toggle.value) {
              return Text(rxA.value);
            } else {
              return Text(rxB.value);
            }
          }),
        ),
      );

      expect(find.text('A'), findsOneWidget);

      toggle.value = false;
      await tester.pump();
      expect(find.text('B'), findsOneWidget);
    });

    testWidgets('LWatch debugLabel asserts', (tester) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: LWatch(() {
            return Container();
          }, debugLabel: 'test_watch'),
        ),
      );
    });
  });
}
