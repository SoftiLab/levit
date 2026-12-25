import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter_core/levit_flutter_core.dart';

import '../helpers.dart';

class _AnimatedController extends LevitController {
  late final animation = own(
    AnimationController(
      vsync: const TestVSync(),
      duration: const Duration(milliseconds: 50),
    ),
  );
}

class _TrackingNotifier extends ChangeNotifier {
  bool disposed = false;

  @override
  void dispose() {
    disposed = true;
    super.dispose();
  }
}

class _FormController extends LevitController {
  late final textController = own(TextEditingController(text: 'initial'));
  late final focusNode = own(FocusNode());
  late final notifier = own(_TrackingNotifier());
}

void main() {
  setUp(() async {
    await Levit.reset(force: true);
  });

  tearDown(() => Levit.reset(force: true));

  group('Flutter resource ownership adapters', () {
    test(
      'own disposes an AnimationController without a dispose callback',
      () async {
        LevitFlutter.ensureInitialized();
        final scope = Levit.createScope('animation-ownership');
        final controller = scope.put(_AnimatedController.new);
        final animation = controller.animation;

        await scope.dispose();

        expect(() => animation.forward(), throwsAssertionError);
      },
    );

    testWidgets(
      'disposes owned ChangeNotifier resources without a callback on LScope unmount',
      (tester) async {
        final lifecycle = LevitScopeLifecycleController();
        late _FormController controller;

        await tester.pumpWidget(
          LScope(
            lifecycle: lifecycle,
            configure: (scope) {
              controller = scope.put(_FormController.new);
              expect(controller.textController.text, 'initial');
              expect(controller.focusNode.hasFocus, isFalse);
              expect(controller.notifier.disposed, isFalse);
            },
            child: const SizedBox.shrink(),
          ),
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await lifecycle.close();

        expect(controller.notifier.disposed, isTrue);
        expect(
          () => controller.textController.addListener(() {}),
          throwsFlutterError,
        );
        expect(
          () => controller.focusNode.addListener(() {}),
          throwsFlutterError,
        );
      },
    );

    test(
      'LevitFlutter.ensureInitialized enables ChangeNotifier ownership outside widget trees',
      () async {
        LevitFlutter.ensureInitialized();
        final scope = Levit.createScope('non-widget-flutter-scope');
        final controller = scope.put(_FormController.new);
        final notifier = controller.notifier;

        expect(notifier.disposed, isFalse);
        await scope.dispose();
        expect(notifier.disposed, isTrue);
      },
    );

    test('disposes owned ChangeNotifier with explicit callback on close',
        () async {
      final controller = TestController();
      final notifier = TestNotifier();

      controller.own(notifier, dispose: (value) => value.dispose());
      controller.own(() => null);

      await controller.onClose();

      expect(notifier.isDisposed, isTrue);
    });
  });
}
