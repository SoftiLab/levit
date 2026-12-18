import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter_core/levit_flutter_core.dart';

import 'paired_timing.dart';

class _TestController extends LevitController {
  final int id;
  _TestController(this.id);
}

void main() {
  setUp(() async {
    await Levit.reset(force: true);
  });

  group('Stress Test: LScope', () {
    testWidgets('Deep Tree - 500 nested LScope widgets', (tester) async {
      print(
        '[Description] Tests resolution through deeply nested LScope widgets.',
      );
      const depth = 500;

      Widget buildNested(int level) {
        if (level >= depth) {
          return Builder(
            builder: (context) {
              final sw = Stopwatch()..start();
              final ctrl = Levit.find<_TestController>(tag: 'root');
              sw.stop();
              print(
                'Resolved deep scope through $depth layers in ${sw.elapsedMilliseconds}ms',
              );
              return Text('ID: ${ctrl.id}');
            },
          );
        }
        return LScope(
          configure: (context) => level,
          child: buildNested(level + 1),
        );
      }

      Levit.put<_TestController>(() => _TestController(42), tag: 'root');

      await tester.pumpWidget(Directionality(
          textDirection: TextDirection.ltr, child: buildNested(0)));

      expect(find.text('ID: 42'), findsOneWidget);
    });

    testWidgets('Churn - 200 mount/unmount LScope cycles', (tester) async {
      print(
        '[Description] Mounts an LScope that registers a controller, then unmounts it.',
      );
      const cycles = 200;
      var id = 0;

      final timing = await timePaired(
        cycles: cycles,
        levit: () async {
          final next = id++;
          await tester.pumpWidget(
            Directionality(
              textDirection: TextDirection.ltr,
              child: LScope(
                configure: (scope) =>
                    scope.put<_TestController>(() => _TestController(next)),
                child: const Text('Scoped'),
              ),
            ),
          );
          await tester.pumpWidget(const Directionality(
              textDirection: TextDirection.ltr, child: SizedBox.shrink()));
        },
        baseline: () async {
          await tester.pumpWidget(const Directionality(
              textDirection: TextDirection.ltr, child: _OwningState()));
          await tester.pumpWidget(const Directionality(
              textDirection: TextDirection.ltr, child: SizedBox.shrink()));
        },
      );

      print(
        'LScope Churn: $cycles mount/unmount cycles in ${timing.levit.inMilliseconds}ms',
      );
      print(
        'Baseline StatefulWidget owning a ChangeNotifier: $cycles mount/unmount cycles in ${timing.baseline.inMilliseconds}ms',
      );
    });
  });
}

// Baseline owner: a State that creates and disposes a ChangeNotifier.
class _OwningState extends StatefulWidget {
  const _OwningState();
  @override
  State<_OwningState> createState() => _OwningStateState();
}

class _OwningStateState extends State<_OwningState> {
  final _notifier = ValueNotifier(0);

  @override
  void dispose() {
    _notifier.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const Text('Scoped');
}
