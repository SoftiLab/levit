// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter/levit_flutter.dart';
import 'package:levit_flutter/utilities.dart';

class LifecycleLoopController extends LevitController
    with LevitLoopMixin, LevitLoopLifecycleMixin {}

void main() {
  testWidgets('LevitLoopLifecycleMixin state transitions', (tester) async {
    final controller = LifecycleLoopController();
    controller.onInit();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(controller.pausePermanentServicesOnBackground, isFalse);
    controller.onClose();
  });

  test('onClose without onInit does not throw', () {
    final controller = LifecycleLoopController();

    expect(controller.onClose, returnsNormally);
  });
}
