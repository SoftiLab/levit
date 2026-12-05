import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:levit_example_scope_playground/session_requests.dart';
import 'package:levit_flutter/levit_testing.dart';

void main() {
  for (final fails in [false, true]) {
    test(
        'late ${fails ? "failure" : "success"} from A leaves the new A loading',
        () async {
      final scope = LevitTestScope();
      final replies = List.generate(3, (_) => Completer<String>());
      final started = List.generate(3, (_) => Completer<void>());
      final calls = <String>[];
      addTearDown(() async {
        for (final reply in replies) {
          if (!reply.isCompleted) reply.complete('cleanup');
        }
        await scope.close();
      });
      final workspace = scope.scope.put(() => ChildWorkspace((child) {
            final index = calls.length;
            calls.add(child);
            started[index].complete();
            return replies[index].future;
          }));

      var firstFinished = false;
      final first =
          workspace.visit('A').whenComplete(() => firstFinished = true);
      await started[0].future;
      final second = workspace.visit('B');
      await started[1].future;
      final third = workspace.visit('A');
      await started[2].future;
      expect(calls, ['A', 'B', 'A']);
      expect(firstFinished, isFalse);

      if (fails) {
        replies[0].completeError(TimeoutException('old A'));
      } else {
        replies[0].complete('old A');
      }
      await first;
      expect(workspace.message.value, 'Loading A');
      expect(workspace.loading.value, isTrue);

      replies[2].complete('new A');
      await third;
      replies[1].complete('old B');
      await second;
      expect(workspace.message.value, 'new A');
      expect(workspace.loading.value, isFalse);
    });
  }

  test('scope closure waits for the directly awaited read', () async {
    final scope = LevitTestScope();
    final reply = Completer<String>();
    final started = Completer<void>();
    final workspace = scope.scope.put(() => ChildWorkspace((_) {
          started.complete();
          return reply.future;
        }));
    final request = workspace.visit('A');
    await started.future;
    final closing = scope.close();
    try {
      await Future<void>.delayed(Duration.zero);
      expect(workspace.isClosing, isTrue);
      expect(workspace.isDisposed, isFalse);
    } finally {
      reply.complete('late');
      await request;
      await closing;
    }
    expect(workspace.isDisposed, isTrue);
  });

  test('a current failure is visible and clears loading', () async {
    final scope = LevitTestScope();
    addTearDown(scope.close);
    final workspace = scope.scope.put(() =>
        ChildWorkspace((_) async => throw TimeoutException('unavailable')));
    await workspace.visit('A');
    expect(workspace.message.value, contains('unavailable'));
    expect(workspace.loading.value, isFalse);
  });
}
