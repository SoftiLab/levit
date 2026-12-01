import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter/levit_testing.dart';

class _StreamControllerOwner extends LevitController {
  _StreamControllerOwner(this._stream);

  final Stream<int> _stream;

  @override
  void onInit() {
    super.onInit();
    own(_stream.listen((_) {}));
  }
}

void main() {
  testWidgets(
    'closeScopeLifecycleInTest awaits broadcast StreamSubscription teardown inside FakeAsync',
    (tester) async {
      final streamController = StreamController<int>.broadcast();
      addTearDown(streamController.close);

      final lifecycle = LevitScopeLifecycleController();
      late _StreamControllerOwner owner;

      await tester.pumpWidget(
        LScope(
          lifecycle: lifecycle,
          configure: (scope) {
            owner = scope.put(
              () => _StreamControllerOwner(streamController.stream),
            );
          },
          child: const SizedBox.shrink(),
        ),
      );
      await tester.pump();
      expect(owner.isDisposed, isFalse);

      await tester.pumpWidget(const SizedBox.shrink());
      await closeScopeLifecycleInTest(
        lifecycle,
        pump: tester.pump,
        runAsync: tester.runAsync,
      );

      expect(owner.isDisposed, isTrue);
    },
  );
}
