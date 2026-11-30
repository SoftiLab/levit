import 'dart:async';

import 'package:levit_dart/levit_dart.dart';
import 'package:levit_dart/tasks.dart';
import 'package:test/test.dart';

class _ReactiveTaskController extends LevitController
    with LevitReactiveTasksMixin {
  final events = <LevitTaskEvent>[];
  @override
  void Function(LevitTaskEvent) get onTaskEvent => events.add;

  @override
  int get maxConcurrentTasks => 2;
}

void main() {
  test('reactive selectors filter category and blocking state', () async {
    await Levit.runInScope<void>(() async {
      final controller = Levit.put(() => _ReactiveTaskController());
      final blocker = Completer<void>();
      final reported = Completer<void>();
      final task = controller.runTask<String>(
        (context) async {
          context.reportProgress(.4);
          reported.complete();
          await blocker.future;
          return 'done';
        },
        id: 'sync',
        weight: 2,
        metadata: const LevitTaskMetadata(
          category: 'sync',
          blocksUserInteraction: true,
        ),
      );

      await reported.future;
      expect(controller.taskDetails('sync')?.executionId, isNotNull);
      expect(controller.taskStatus<String>('sync'), isA<LxWaiting>());
      expect(controller.isTaskRunning('sync'), isTrue);
      expect(controller.taskProgress('sync'), .4);
      expect(controller.isBusyWhere(category: 'sync'), isTrue);
      expect(controller.isBusyWhere(category: 'media'), isFalse);
      expect(controller.isBusyWhere(blocksUserInteraction: true), isTrue);
      expect(controller.progressWhere(category: 'sync'), .4);
      expect(controller.hasBlockingTasks.value, isTrue);
      expect(controller.taskStatus<int>('missing'), isA<LxIdle<int>>());
      expect(controller.taskProgress('missing'), 0);

      blocker.complete();
      expect(await task, 'done');
      expect(controller.isTaskRunning('sync'), isFalse);
      expect(controller.taskStatus<String>('sync'), isA<LxSuccess<String>>());
      expect(controller.progressWhere(category: 'sync'), 1);
    }, name: 'reactive_task_selectors');
  });

  test('restart execution identity prevents stale state publication', () async {
    await Levit.runInScope<void>(() async {
      final controller = Levit.put(() => _ReactiveTaskController());
      final oldGate = Completer<void>();
      final old = controller.runTask((_) async {
        await oldGate.future;
        return 'old';
      }, id: 'search');
      final replacement = controller.runTask(
        (_) => 'new',
        id: 'search',
        conflictPolicy: LevitTaskConflictPolicy.restart,
      );

      expect(await replacement, 'new');
      expect(
        (controller.taskStatus<String>('search') as LxSuccess<String>).value,
        'new',
      );
      final replacementId = controller.taskDetails('search')?.executionId;

      oldGate.complete();
      await expectLater(old, throwsA(isA<LevitTaskSupersededException>()));
      expect(controller.taskDetails('search')?.executionId, replacementId);
      expect(
        (controller.taskStatus<String>('search') as LxSuccess<String>).value,
        'new',
      );
    }, name: 'reactive_task_restart');
  });

  test('late progress stays bound to its completed execution', () async {
    await Levit.runInScope<void>(() async {
      final controller = Levit.put(() => _ReactiveTaskController());
      final tracker = LevitTaskTracker().attach();
      addTearDown(tracker.dispose);
      late void Function(double) oldReporter;
      await controller.runTask((ctx) {
        oldReporter = ctx.reportProgress;
        oldReporter(.4);
      }, id: 'report');
      final oldId = controller.taskDetails('report')!.executionId;
      oldReporter(.25);
      expect(controller.taskProgress('report'), 1);

      final started = Completer<LevitTaskContext>();
      final finish = Completer<void>();
      final second = controller.runTask((ctx) {
        ctx.reportProgress(.1);
        started.complete(ctx);
        return finish.future;
      }, id: 'report');
      final current = await started.future;
      final newId = controller.taskDetails('report')!.executionId;
      final cancelled = throwsA(isA<LevitTaskCancelledException>());
      try {
        expect(newId, isNot(oldId));
        oldReporter(.75);
        expect(controller.taskProgress('report'), .1);
        expect(tracker.executions[oldId]?.outcome, LevitTaskOutcome.succeeded);
        expect(tracker.executions[oldId]?.progress, 1);
        for (final invalid in [double.nan, double.infinity, -.1, 1.1]) {
          expect(() => current.reportProgress(invalid), throwsRangeError);
        }
      } finally {
        final result = expectLater(second, cancelled);
        controller.cancelTask('report');
        finish.complete();
        await result;
      }
      expect(() => current.reportProgress(.9), cancelled);
      expect(tracker.executions[newId]?.outcome, LevitTaskOutcome.cancelled);
      expect(tracker.executions[newId]?.progress, .1);
      expect(
        controller.events
            .where((e) => e.type == LevitTaskEventType.progress)
            .map((e) => (e.executionId, e.progress)),
        [(oldId, .4), (newId, .1)],
      );
    }, name: 'reactive_task_progress');
  });
}
