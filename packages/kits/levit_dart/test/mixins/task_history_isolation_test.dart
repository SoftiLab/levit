import 'dart:async';
import 'package:levit_dart/levit_dart.dart';
import 'package:test/test.dart';

class _Jobs extends LevitController with LevitReactiveTasksMixin {
  _Jobs(this.autoCleanupDelay);
  @override
  final Duration? autoCleanupDelay;
  @override
  int get maxTaskHistory => 1;
}

void main() {
  test(
      'promoting a coalesced task from another group clears busy state on completion',
      () async {
    final scope = Levit.createScope('feature');
    addTearDown(scope.dispose);
    final jobs = scope.put(() => _Jobs(null));
    final gate = Completer<int>();
    final first = jobs.runTask((_) => gate.future, id: 'save');
    Future<int> queue(int value) => jobs.runTask((_) => value,
        id: 'save', conflictPolicy: LevitTaskConflictPolicy.coalesceLatest);
    final pending = queue(2);
    await jobs.taskGroup
        .runGroup((group) => jobs.runTask((_) => 3, id: 'save', group: group));
    final replacement = queue(4);
    gate.complete(1);
    expect(await Future.wait([first, pending, replacement]), [1, 4, 4]);
    expect(jobs.isTaskRunning('save'), isFalse);
    expect(jobs.isBusy.value, isFalse);
  });

  for (final mode in ['capacity', 'timer', 'clearCompleted']) {
    test('$mode removes history without cancelling another group', () async {
      final scope = Levit.createScope('feature');
      addTearDown(scope.dispose);
      final jobs =
          scope.put(() => _Jobs(mode == 'timer' ? Duration.zero : null));
      final gate = Completer<void>();
      final started = Completer<LevitTaskContext>();
      final first =
          jobs.taskGroup.runGroup((group) => jobs.runTask((ctx) async {
                started.complete(ctx);
                await gate.future;
                return 'A';
              }, id: 'save', group: group));
      final ctx = await started.future;
      try {
        await jobs.taskGroup.runGroup(
            (group) => jobs.runTask((_) => 'B', id: 'save', group: group));
        expect(jobs.isBusy.value, isTrue);
        if (mode == 'capacity') await jobs.runTask((_) => 1, id: 'read');
        if (mode == 'timer') await Future<void>.delayed(Duration.zero);
        if (mode == 'clearCompleted') jobs.clearCompleted();
        expect(jobs.tasks.containsKey('save'), isFalse);
        expect(jobs.isTaskRunning('save'), isTrue);
        expect(ctx.isCancelled, isFalse);
      } finally {
        gate.complete();
      }
      expect(await first, 'A');
      expect(jobs.isBusy.value, isFalse);
    });
  }
}
