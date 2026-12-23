import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter_core/levit_flutter_core.dart';

class _StuckController extends LevitController {
  _StuckController(this.onReleased);
  final VoidCallback onReleased;
  final queue = 0.lx;

  @override
  void onInit() {
    super.onInit();
    own(Object(), dispose: (_) => onReleased());
    LxWorker(queue, (_) => Completer<void>().future);
    queue.value++;
  }
}

class _Repository implements LevitDisposable {
  _Repository(this.onReleased);
  final VoidCallback onReleased;

  @override
  void dispose() => onReleased();
}

void main() {
  Future<void> openAndClose(
    WidgetTester tester,
    void Function(LevitScope scope) configure,
  ) async {
    await tester.pumpWidget(LScope(
      configure: configure,
      child: const SizedBox(),
    ));
    await tester.pumpWidget(const SizedBox());
  }

  testWidgets('a closed screen reports stuck work and releases the rest',
      (tester) async {
    final released = <String>[];
    await openAndClose(tester, (scope) {
      scope
        ..drainTimeout = const Duration(seconds: 5)
        ..put(() => _Repository(() => released.add('repository')))
        ..put(() => _StuckController(() => released.add('controller')));
    });

    await tester.pump(const Duration(seconds: 4));
    expect(released, isEmpty);

    await tester.pump(const Duration(seconds: 10));
    expect(released, contains('repository'));
    expect(
      tester.takeException().toString(),
      allOf(contains('_StuckController'), contains('did not finish')),
    );
  });

  testWidgets('the default limit leaves no timer behind in a widget test',
      (tester) async {
    // The test framework fails this test if a timer is still pending.
    await openAndClose(tester, (scope) {
      scope.put(() => _StuckController(() {}));
    });
    await tester.pump(const Duration(minutes: 10));
    expect(tester.takeException(), isNull);
  });
}
