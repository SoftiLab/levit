import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter/levit_flutter.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'updating a visible row after navigation rebuilds only that row',
    (tester) async {
      final navigator = GlobalKey<NavigatorState>();
      final rows = List.generate(48, (i) => i.lx);
      var builds = 0;
      await tester.pumpWidget(
        MaterialApp(navigatorKey: navigator, home: const SizedBox.shrink()),
      );
      final times = <int>[];
      var measuredBuilds = 0;
      for (var cycle = 0; cycle < 4; cycle++) {
        unawaited(
          navigator.currentState!.push<void>(
            MaterialPageRoute(
              builder: (_) => Wrap(
                children: [
                  for (final row in rows)
                    LWatch(() {
                      builds++;
                      return SizedBox(width: 80, child: Text('${row.value}'));
                    }),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final before = builds;
        final clock = Stopwatch()..start();
        for (final row in rows) {
          row.value++;
          await tester.pump();
        }
        clock.stop();
        expect(builds - before, rows.length);
        if (cycle > 0) {
          measuredBuilds += builds - before;
          times.add(clock.elapsedMicroseconds);
        }
        navigator.currentState!.pop();
        await tester.pumpAndSettle();
        final unmounted = builds;
        rows.first.value++;
        await tester.pump();
        expect(builds, unmounted);
      }
      for (final row in rows) {
        await Future<void>.sync(row.dispose);
      }
      debugPrint('route rows: $measuredBuilds rebuilds, cycle us $times');
    },
  );
}
