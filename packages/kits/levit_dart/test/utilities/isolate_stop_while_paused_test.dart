import 'dart:async';
import 'package:levit_dart/levit_dart.dart';
import 'package:levit_dart/utilities.dart';
import 'package:test/test.dart';

void _noopLoopBody() {}
void _fastLoopBody() {}

class TestLoopController extends LevitController with LevitLoopMixin {}

void main() {
  group('Isolate loop pause, resume, and stop', () {
    test('pause requested immediately keeps isolate loop waiting', () async {
      final controller = TestLoopController();
      controller.onInit();

      controller.loopEngine.startIsolateLoop(
        'paused_before_ready',
        _fastLoopBody,
        delay: const Duration(milliseconds: 10),
      );
      controller.loopEngine.pauseService('paused_before_ready');

      await Future.delayed(const Duration(milliseconds: 150));

      expect(
        controller.loopEngine.getServiceStatus('paused_before_ready')?.value,
        isA<LxWaiting<dynamic>>(),
      );

      await controller.loopEngine.stopService('paused_before_ready');
      await controller.onClose();
    });

    test('stop an isolate loop while it is paused', () async {
      final controller = TestLoopController();
      controller.onInit();

      // Start an isolate loop
      controller.loopEngine.startIsolateLoop(
        'test_loop',
        _noopLoopBody,
        delay: const Duration(milliseconds: 10),
      );

      // Wait for it to start
      await Future.delayed(const Duration(milliseconds: 50));

      // Pause it
      controller.loopEngine.pauseService('test_loop');
      await Future.delayed(const Duration(milliseconds: 20));

      // Stop it while paused (This should hit the cleanup path for pauseCompleter in isolate)
      await controller.loopEngine.stopService('test_loop');

      expect(controller.loopEngine.getServiceStatus('test_loop'), isNull);

      await controller.onClose();
    });

    test('resume an isolate loop after pausing it', () async {
      final controller = TestLoopController();
      controller.onInit();

      controller.loopEngine.startIsolateLoop(
        'resume_loop',
        _noopLoopBody,
        delay: const Duration(milliseconds: 10),
      );

      await Future.delayed(const Duration(milliseconds: 80));
      controller.loopEngine.pauseService('resume_loop');
      await Future.delayed(const Duration(milliseconds: 20));
      controller.loopEngine.resumeService('resume_loop');
      await Future.delayed(const Duration(milliseconds: 80));

      expect(
        controller.loopEngine.getServiceStatus('resume_loop')?.value,
        isNot(isA<LxIdle<dynamic>>()),
      );

      await controller.loopEngine.stopService('resume_loop');
      await controller.onClose();
    });
  });
}
