import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter_core/levit_flutter_core.dart';

import 'paired_timing.dart';

class _TestController extends LevitController {
  static int instanceCount = 0;
  static int disposeCount = 0;

  _TestController() {
    instanceCount++;
  }

  @override
  void onClose() {
    disposeCount++;
    super.onClose();
  }
}

class _TestView extends StatelessWidget {
  const _TestView();

  @override
  Widget build(BuildContext context) {
    return LScopedView<_TestController>.put(
      _TestController.new,
      builder: (context, controller) => const SizedBox.shrink(),
    );
  }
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
  Widget build(BuildContext context) => const SizedBox.shrink();
}

void main() {
  setUp(() async {
    await Levit.reset(force: true);
    _TestController.instanceCount = 0;
    _TestController.disposeCount = 0;
  });

  group('Stress Test: LView', () {
    testWidgets('Lifecycle - 100 mount/unmount cycles', (tester) async {
      print(
        '[Description] Mounts a screen-owned controller with LScopedView.put, then unmounts it.',
      );
      const cycles = 100;

      final timing = await timePaired(
        cycles: cycles,
        levit: () async {
          await tester.pumpWidget(const Directionality(
              textDirection: TextDirection.ltr, child: _TestView()));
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
        'LScopedView Lifecycle: $cycles mount/unmount cycles in ${timing.levit.inMilliseconds}ms',
      );
      print(
        'Baseline StatefulWidget owning a ChangeNotifier: $cycles mount/unmount cycles in ${timing.baseline.inMilliseconds}ms',
      );
      await tester.pump();
      print(
        'Controllers created: ${_TestController.instanceCount}, disposed: ${_TestController.disposeCount}',
      );
      expect(_TestController.instanceCount, greaterThanOrEqualTo(cycles));
      expect(_TestController.disposeCount, _TestController.instanceCount);
    });

    testWidgets('Controller Access - 10k access calls', (tester) async {
      print('[Description] Measures controller access performance from LView.');
      Levit.put<_TestController>(() => _TestController(), tag: 'ctrl');

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Builder(
            builder: (context) {
              final sw = Stopwatch()..start();
              for (var i = 0; i < 10000; i++) {
                Levit.find<_TestController>(tag: 'ctrl');
              }
              sw.stop();
              print(
                'Controller Access: 10k Levit.find calls in ${sw.elapsedMilliseconds}ms',
              );
              return const SizedBox.shrink();
            },
          ),
        ),
      );
    });
  });
}
