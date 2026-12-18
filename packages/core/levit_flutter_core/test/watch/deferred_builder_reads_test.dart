import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter_core/levit_flutter_core.dart';

void main() {
  group('Deferred builder reads', () {
    testWidgets(
        'a read inside a LayoutBuilder callback is not tracked by the outer '
        'watch, while a leaf LWatch and an eager read update', (tester) async {
      final count = 0.lx;
      addTearDown(count.close);

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: LWatch(() {
            // Read before returning: tracked by this LWatch.
            final eager = count.value;
            return LayoutBuilder(
              // This callback runs later, during layout, outside the
              // outer LWatch's tracking.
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

      // Change only the reactive source.
      count.value = 1;
      await tester.pump();
      // The eager read rebuilds the outer LWatch, and with it the layout.
      expect(find.text('eager 1'), findsOneWidget);
      expect(find.text('leaf 1'), findsOneWidget);
    });

    testWidgets(
        'without an eager read, a deferred LayoutBuilder read stays stale '
        'until something else rebuilds it', (tester) async {
      final count = 0.lx;
      addTearDown(count.close);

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
    });
  });
}
