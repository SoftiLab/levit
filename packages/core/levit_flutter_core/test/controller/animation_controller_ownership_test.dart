import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter_core/levit_flutter_core.dart';

class _AnimatedController extends LevitController {
  late final animation = own(
    AnimationController(
        vsync: const TestVSync(), duration: const Duration(milliseconds: 50)),
  );
}

void main() {
  tearDown(() => Levit.reset(force: true));

  group('Flutter AnimationController ownership adapter', () {
    test('own disposes an AnimationController without a dispose callback',
        () async {
      LevitFlutter.ensureInitialized();
      final scope = Levit.createScope('animation-ownership');
      final controller = scope.put(_AnimatedController.new);
      final animation = controller.animation;

      await scope.dispose();

      expect(() => animation.forward(), throwsAssertionError);
    });
  });
}
