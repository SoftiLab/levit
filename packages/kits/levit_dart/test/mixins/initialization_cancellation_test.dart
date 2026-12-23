import 'dart:async';
import 'package:levit_dart/levit_dart.dart';
import 'package:test/test.dart';

class Session extends LevitController with LevitTasksMixin {
  final started = Completer<void>();
  @override
  Future<void> onInit() async {
    super.onInit();
    try {
      await runTask((ctx) async {
        started.complete();
        await ctx.cancelled;
      });
    } on LevitTaskCancelledException {
      // Cancellation is the expected end of session initialization.
    }
  }
}

void main() {
  for (final action in ['delete', 'reset', 'dispose']) {
    test('$action cancels work awaited by controller initialization', () async {
      final scope = Levit.createScope('session');
      final session = scope.put(Session.new);
      await session.started.future;
      final cleanup = switch (action) {
        'delete' => scope.delete<Session>(),
        'reset' => scope.reset(),
        _ => scope.dispose(),
      };
      try {
        await cleanup.timeout(const Duration(seconds: 3));
        expect(session.isDisposed, isTrue);
      } finally {
        if (!session.isDisposed) session.requestCancel();
        await scope.dispose();
      }
    });
  }
}
