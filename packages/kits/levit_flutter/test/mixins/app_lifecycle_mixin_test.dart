import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter/levit_flutter.dart';

class TestLifecycleController extends LevitController
    with LevitAppLifecycleMixin {
  int resumedCount = 0;
  int pausedCount = 0;
  int inactiveCount = 0;
  int detachedCount = 0;
  int hiddenCount = 0;

  @override
  void onAppResumed() => resumedCount++;

  @override
  void onAppPaused() => pausedCount++;

  @override
  void onAppInactive() => inactiveCount++;

  @override
  void onAppDetached() => detachedCount++;

  @override
  void onAppHidden() => hiddenCount++;
}

class DefaultLifecycleController extends LevitController
    with LevitAppLifecycleMixin {}

class ObserverLifecycleController extends LevitController
    with LevitAppLifecycleMixin {
  final List<AppLifecycleState> observedStates = <AppLifecycleState>[];

  @override
  void onAppResumed() => observedStates.add(AppLifecycleState.resumed);

  @override
  void onAppPaused() => observedStates.add(AppLifecycleState.paused);

  @override
  void onAppInactive() => observedStates.add(AppLifecycleState.inactive);

  @override
  void onAppDetached() => observedStates.add(AppLifecycleState.detached);

  @override
  void onAppHidden() => observedStates.add(AppLifecycleState.hidden);
}

void main() {
  group('app lifecycle mixin', () {
    group('LevitAppLifecycleMixin', () {
      testWidgets('calls lifecycle methods correctly', (tester) async {
        final controller = TestLifecycleController();
        controller.onInit();

        // Simulate lifecycle changes via channel or binding
        // We can't access the private _observer directly, but we can rely on Global WidgetsBinding
        // However, forcing the binding to change state is easier:

        // Resumed
        WidgetsBinding.instance.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        expect(controller.resumedCount, 1);

        // Paused
        WidgetsBinding.instance.handleAppLifecycleStateChanged(
          AppLifecycleState.paused,
        );
        await tester.pump();
        expect(controller.pausedCount, 1);

        // Inactive
        WidgetsBinding.instance.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pump();
        expect(controller.inactiveCount, 1);

        // Detached
        WidgetsBinding.instance.handleAppLifecycleStateChanged(
          AppLifecycleState.detached,
        );
        await tester.pump();
        expect(controller.detachedCount, 1);

        // Hidden
        WidgetsBinding.instance.handleAppLifecycleStateChanged(
          AppLifecycleState.hidden,
        );
        await tester.pump();
        expect(controller.hiddenCount, 1);

        controller.onClose();
      });

      test('default lifecycle callbacks are no-ops', () {
        final controller = DefaultLifecycleController();

        expect(() {
          controller.onAppResumed();
          controller.onAppPaused();
          controller.onAppInactive();
          controller.onAppDetached();
          controller.onAppHidden();
        }, returnsNormally);
      });

      test('onClose without onInit does not throw', () {
        final controller = DefaultLifecycleController();

        expect(controller.onClose, returnsNormally);
      });
    });
  });

  group('levit app lifecycle mixin observer', () {
    group('LevitAppLifecycleMixin observer', () {
      testWidgets('registers on init and stops receiving events on close', (
        tester,
      ) async {
        final controller = ObserverLifecycleController();
        final states = <AppLifecycleState>[
          AppLifecycleState.paused,
          AppLifecycleState.resumed,
          AppLifecycleState.inactive,
          AppLifecycleState.detached,
          AppLifecycleState.hidden,
        ];

        controller.onInit();

        for (final state in states) {
          tester.binding.handleAppLifecycleStateChanged(state);
          await tester.pump();
        }

        expect(controller.observedStates, states);

        controller.onClose();

        for (final state in states) {
          tester.binding.handleAppLifecycleStateChanged(state);
          await tester.pump();
        }

        expect(controller.observedStates, states);
      });
    });
  });
}
