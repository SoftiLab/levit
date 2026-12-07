import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter_core/levit_flutter_core.dart';

void main() {
  group('Stress Test: LStatusBuilder', () {
    testWidgets('State Switch - 1000 status transitions', (tester) async {
      print('[Description] Tests LStatusBuilder state switching performance.');
      final status = LxFuture(Future.value(0));

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: LStatusBuilder(
            status,
            onSuccess: (data) => Text('Success: $data'),
            onWaiting: (status) => const Text('Waiting'),
            onError: (status) => Text('Error: ${status.error}'),
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect(find.text('Success: 0'), findsOneWidget);

      const transitions = 1000;
      final sw = Stopwatch()..start();
      for (var i = 0; i < transitions; i++) {
        status.restart(Future.value(i));
        // Skip pump on every iteration to avoid test timeout
        if (i % 100 == 0) {
          await tester.pump();
        }
      }
      await tester.pumpAndSettle();
      sw.stop();

      print(
        'LStatusBuilder State Switch: $transitions transitions in ${sw.elapsedMilliseconds}ms',
      );

      status.close();
    });

    testWidgets('Flood - 500 LStatusBuilder widgets', (tester) async {
      print(
        '[Description] Tests many LStatusBuilder widgets in a single frame.',
      );
      const widgetCount = 500;
      final statuses = List.generate(
        widgetCount,
        (_) => LxFuture(Future.value(0)),
      );

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: ListView.builder(
            itemCount: widgetCount,
            itemBuilder: (context, index) {
              return LStatusBuilder(
                statuses[index],
                onSuccess: (data) => Text('S$index'),
                onWaiting: (status) => const Text('Waiting'),
                onError: (status) => const Text('Error'),
              );
            },
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Update all to trigger rebuild
      final sw = Stopwatch()..start();
      for (var i = 0; i < widgetCount; i++) {
        statuses[i].restart(Future.value(i + 1));
      }
      await tester.pumpAndSettle();
      sw.stop();

      print(
        'LStatusBuilder Flood: $widgetCount widgets updated in ${sw.elapsedMilliseconds}ms',
      );

      for (final s in statuses) {
        s.close();
      }
    });
  });
}
