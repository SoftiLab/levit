import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:levit_dart/testing.dart';
import 'package:levit_dart/tasks.dart';
import 'package:levit_dart/utilities.dart';
import 'package:test/test.dart';

class _CheckoutController extends LevitController with LevitTasksMixin {
  Future<String> submit(
    Completer<String> gate, {
    LevitTaskPolicy policy = LevitTaskPolicy.reject,
  }) {
    return runTask<String>(
      (ctx) => Future.any<String>([
        gate.future,
        ctx.cancelled.then((_) {
          ctx.throwIfCancelled();
          return '';
        }),
      ]),
      id: 'checkout',
      conflictPolicy: policy,
      metadata: const LevitTaskMeta(
        category: 'payments',
        blocksUserInteraction: true,
      ),
    );
  }
}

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

class OrphanController extends LevitController with LevitTasksMixin {}

class _ReactiveTaskController extends LevitController with LevitTasksMixin {
  final events = <LevitTaskEvent>[];
  @override
  void Function(LevitTaskEvent) get onTaskEvent => events.add;

  @override
  int get maxConcurrentTasks => 2;
}

class _OverlappingTasksController extends LevitController
    with LevitTasksMixin {}

class _PlainTaskController extends LevitController with LevitTasksMixin {}

class _ReactiveTaskController5 extends LevitController with LevitTasksMixin {}

class _StuckTaskController extends LevitController with LevitTasksMixin {
  bool siblingDisposed = false;
  late final LxVar<int> counter;

  @override
  void onInit() {
    super.onInit();
    counter = own(0.lx);
    own(Object(), dispose: (_) => siblingDisposed = true);
  }

  void startHungWork() {
    unawaited(
      runTask<void>((ctx) => Completer<void>().future, id: 'hung'),
    );
  }
}

class _Jobs extends LevitController with LevitTasksMixin {
  _Jobs(this.autoCleanupDelay);
  @override
  final Duration? autoCleanupDelay;
  @override
  int get maxTaskHistory => 1;
}

class _BasicTasksController extends LevitController with LevitTasksMixin {}

class _ReactiveTasksController extends LevitController with LevitTasksMixin {}

class TestTasksController extends LevitController with LevitTasksMixin {}

class TestReactiveTasksController extends LevitController
    with LevitTasksMixin {}

class _TimeController extends LevitController with LevitTimeMixin {}

void _close(_TimeController controller, FakeAsync time) {
  var closed = false;
  unawaited(Future<void>.sync(controller.onClose).then((_) => closed = true));
  time.flushMicrotasks();
  expect(closed, isTrue);
  expect(controller.isDisposed, isTrue);
  expect(time.pendingTimers, isEmpty);
}

void main() {
  group('default barrel task types', () {
    test(
      'default levit_dart barrel exposes task metadata and conflict exceptions',
      () async {
        final scope = LevitScope.root('default_barrel_tasks');
        final controller = scope.put(() => _CheckoutController());
        final gate = Completer<String>();

        final first = controller.submit(gate);
        expect(controller.hasBlockingTasks.value, isTrue);
        expect(controller.isBusyWhere(category: 'payments'), isTrue);

        expect(
          () => controller.submit(Completer<String>()),
          throwsA(isA<LevitTaskConflictException>()),
        );

        await expectLater(
          Future<String>.sync(
            () => controller.submit(
              Completer<String>(),
              policy: LevitTaskPolicy.drop,
            ),
          ),
          throwsA(isA<LevitTaskDroppedException>()),
        );

        final secondGate = Completer<String>();
        final second = controller.submit(
          secondGate,
          policy: LevitTaskPolicy.restart,
        );

        await expectLater(first, throwsA(isA<LevitTaskSupersededException>()));

        // Confirm queue-full exception type is directly referenceable as well.
        expect(LevitTaskQueueFullException, isNotNull);

        secondGate.complete('done');
        expect(await second, 'done');

        await scope.dispose();
      },
    );
  });

  group('initialization cancellation', () {
    for (final action in ['delete', 'reset', 'dispose']) {
      test('$action cancels work awaited by controller initialization',
          () async {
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
  });

  group('orphan mixin', () {
    test(
      'Manual controller instantiation should link reactive mixin fields via own',
      () async {
        // 1. Manually instantiate controller (simulating nested or non-DI usage)
        final controller = Levit.put(() => OrphanController());

        // 2. Trigger onInit (which calls own on tasks, taskWeights, taskProgress)
        // controller.onInit();

        // 3. Verify that these fields have an ownerId set
        // Currently, without the fix, this should be null (FAIL).
        // After fix, it should be 'OrphanController' (runtimeType).

        print('Tasks ownerId: ${controller.tasks.ownerId}');

        expect(
          controller.tasks.ownerId,
          isNotNull,
          reason: 'Tasks map should have an ownerId',
        );
        expect(
          controller.tasks.ownerId,
          contains('OrphanController'),
          reason: 'OwnerId should fallback to runtimeType',
        );

        // Cleanup
        await controller.onClose();
      },
    );
  });

  group('reactive task selectors', () {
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
          metadata: const LevitTaskMeta(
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

    test('restart execution identity prevents stale state publication',
        () async {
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
          conflictPolicy: LevitTaskPolicy.restart,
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
          expect(
              tracker.executions[oldId]?.outcome, LevitTaskOutcome.succeeded);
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
  });

  group('reactive tasks overlapping same group', () {
    test(
      'runLatest stays busy while a non-cooperative cancelled run drains after a faster replacement',
      () async {
        final scope = Levit.createScope('overlap-latest');
        final controller = scope.put(_OverlappingTasksController.new);

        final slowRelease = Completer<void>();
        final slowDone = controller.runLatest<void>(
          'search',
          (ctx) => slowRelease.future,
        );
        await Future<void>.delayed(Duration.zero);

        // Supersede with a fast run that finishes while the first run is still draining.
        await controller.runLatest<void>('search', (ctx) async {});
        await Future<void>.delayed(Duration.zero);

        expect(controller.isBusy.value, isTrue);
        expect(controller.isTaskRunning('search'), isTrue);

        slowRelease.complete();
        await slowDone.catchError((Object _) {});
        await Future<void>.delayed(Duration.zero);

        expect(controller.isBusy.value, isFalse);
        await scope.dispose();
      },
    );

    test(
      'runQueued tracks active execution progress while a successor is queued in the same group',
      () async {
        final scope = Levit.createScope('overlap-queued');
        final controller = scope.put(_OverlappingTasksController.new);

        final firstGate = Completer<void>();
        final secondGate = Completer<void>();
        final first = controller.runQueued<void>('job', (ctx) async {
          ctx.reportProgress(0.5);
          await firstGate.future;
        });
        await Future<void>.delayed(Duration.zero);
        expect(controller.tasks['job']?.phase, LevitTaskPhase.running);

        final second = controller.runQueued<void>('job', (ctx) async {
          await secondGate.future;
        });
        await Future<void>.delayed(Duration.zero);

        // First job is still actively running; isBusy must stay true and active
        // progress should not drop back to queued phase 0.0.
        expect(controller.isBusy.value, isTrue);
        expect(controller.tasks['job']?.phase, LevitTaskPhase.running);
        expect(controller.tasks['job']?.progress, 0.5);

        firstGate.complete();
        await first;
        await Future<void>.delayed(Duration.zero);
        expect(controller.isBusy.value, isTrue);

        secondGate.complete();
        await second;
        await Future<void>.delayed(Duration.zero);
        expect(controller.isBusy.value, isFalse);

        await scope.dispose();
      },
    );

    test(
      'promoting a queued execution after clearing completed history preserves its status',
      () async {
        final scope = Levit.createScope('overlap-cleared-history');
        final controller = scope.put(_OverlappingTasksController.new);

        final firstGate = Completer<int>();
        final secondGate = Completer<int>();

        final first =
            controller.runQueued<int>('job', (ctx) => firstGate.future);
        await Future<void>.delayed(Duration.zero);

        final second =
            controller.runQueued<int>('job', (ctx) => secondGate.future);
        await Future<void>.delayed(Duration.zero);

        // Clear completed history synchronously as soon as `first` finishes,
        // before `second` starts running and promotes from `_overlapping`.
        void clearOnComplete() {
          if (controller.tasks['job']?.phase == LevitTaskPhase.completed) {
            controller.clearCompleted();
          }
        }

        controller.tasks.addListener(clearOnComplete);
        firstGate.complete(1);
        expect(await first, 1);
        await Future<void>.delayed(Duration.zero);
        controller.tasks.removeListener(clearOnComplete);

        expect(controller.tasks['job']?.phase, LevitTaskPhase.running);
        secondGate.complete(2);
        expect(await second, 2);

        await scope.dispose();
      },
    );
  });

  group('run latest or null cancellation', () {
    group('runLatestOrNull cancellation ergonomics', () {
      test(
        'LevitTasksMixin.runLatestOrNull returns result, null on supersede, and rethrows real errors',
        () async {
          final testScope = LevitTestScope(name: 'tasks_run_latest_or_null');
          addTearDown(testScope.dispose);
          final controller = testScope.put(_PlainTaskController.new);

          final direct = await controller.runLatestOrNull<int>(
            'load',
            (_) async => 7,
          );
          expect(direct, 7);

          final firstStarted = Completer<void>();
          final firstGate = Completer<int>();
          final firstFuture = controller.runLatestOrNull<int>('search', (
            ctx,
          ) async {
            firstStarted.complete();
            final value = await firstGate.future;
            ctx.throwIfCancelled();
            return value;
          });

          await firstStarted.future;
          final secondFuture = controller.runLatestOrNull<int>(
            'search',
            (_) async => 2,
          );
          firstGate.complete(1);

          expect(await firstFuture, isNull);
          expect(await secondFuture, 2);

          await expectLater(
            controller.runLatestOrNull<int>(
              'fail',
              (_) async => throw StateError('boom'),
            ),
            throwsStateError,
          );
        },
      );

      test(
        'LevitTasksMixin.runLatestOrNull returns result, null on supersede, and rethrows real errors',
        () async {
          final testScope = LevitTestScope(
            name: 'reactive_tasks_run_latest_or_null',
          );
          addTearDown(testScope.dispose);
          final controller = testScope.put(_ReactiveTaskController5.new);

          final direct = await controller.runLatestOrNull<String>(
            'load',
            (_) async => 'ok',
          );
          expect(direct, 'ok');

          final firstStarted = Completer<void>();
          final firstGate = Completer<String>();
          final firstFuture = controller.runLatestOrNull<String>('search', (
            ctx,
          ) async {
            firstStarted.complete();
            final value = await firstGate.future;
            ctx.throwIfCancelled();
            return value;
          });

          await firstStarted.future;
          final secondFuture = controller.runLatestOrNull<String>(
            'search',
            (_) async => 'latest',
          );
          firstGate.complete('stale');

          expect(await firstFuture, isNull);
          expect(await secondFuture, 'latest');

          await expectLater(
            controller.runLatestOrNull<String>(
              'fail',
              (_) async => throw StateError('boom'),
            ),
            throwsStateError,
          );
        },
      );
    });
  });

  group('stuck task teardown closes sibling resources', () {
    test(
      'non-cooperative stuck task times out once and still closes sibling controller resources',
      () {
        fakeAsync((clock) {
          final scope = Levit.createScope('stuck-task')
            ..drainTimeout = const Duration(milliseconds: 60);
          final controller = scope.put(_StuckTaskController.new);
          controller.startHungWork();
          clock.flushMicrotasks();

          LevitDisposalException? failure;
          unawaited(scope.dispose().onError<LevitDisposalException>((error, _) {
            failure = error;
          }));
          clock.elapse(const Duration(milliseconds: 59));
          expect(failure, isNull);
          expect(controller.siblingDisposed, isFalse);

          clock.elapse(const Duration(milliseconds: 1));
          expect(failure?.failures.single.error, isA<TimeoutException>());
          expect(controller.siblingDisposed, isTrue);
          expect(controller.counter.isDisposed, isTrue);
        });
      },
    );

    test(
      'standalone LevitTaskEngine.dispose and drain enforce optional timeout and close taskTree',
      () async {
        final engine = LevitTaskEngine(maxConcurrent: 2);
        final tree = engine.taskTree;
        unawaited(
          engine
              .schedule<void>((ctx) => Completer<void>().future, id: 'hung')
              .catchError((Object _) {}),
        );
        await Future<void>.delayed(Duration.zero);

        await expectLater(
          engine.drain(timeout: const Duration(milliseconds: -1)),
          throwsArgumentError,
        );
        expect(
          () => engine.dispose(timeout: const Duration(milliseconds: -1)),
          throwsArgumentError,
        );

        await expectLater(
          engine
              .dispose(timeout: const Duration(milliseconds: 40))
              .timeout(const Duration(seconds: 1)),
          throwsA(
            isA<LevitDisposalException>().having(
              (e) => e.failures.any((f) => f.error is TimeoutException),
              'has timeout failure',
              isTrue,
            ),
          ),
        );
        expect(await tree.stream.isEmpty, isTrue);
      },
    );

    test(
      'standalone LevitTaskEngine.drain with timeout completes cleanly when work finishes in time',
      () async {
        final engine = LevitTaskEngine(maxConcurrent: 2);
        final gate = Completer<void>();
        final running = engine.schedule<void>((ctx) => gate.future, id: 'fast');
        await Future<void>.delayed(Duration.zero);

        final draining = engine.drain(timeout: const Duration(seconds: 1));
        gate.complete();
        await draining;
        await running.catchError((Object _) {});
        await engine.dispose();
      },
    );
  });

  group('task history isolation', () {
    test(
        'promoting a coalesced task from another group clears busy state on completion',
        () async {
      final scope = Levit.createScope('feature');
      addTearDown(scope.dispose);
      final jobs = scope.put(() => _Jobs(null));
      final gate = Completer<int>();
      final first = jobs.runTask((_) => gate.future, id: 'save');
      Future<int> queue(int value) => jobs.runTask((_) => value,
          id: 'save', conflictPolicy: LevitTaskPolicy.coalesceLatest);
      final pending = queue(2);
      await jobs.taskGroup.runGroup(
          (group) => jobs.runTask((_) => 3, id: 'save', group: group));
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
  });

  group('tasks conflict helpers', () {
    group('LevitTasksMixin conflict-policy helpers', () {
      test('runLatest restarts in-flight task with the same id', () async {
        final scope = Levit.createScope('tasks-run-latest');
        final controller = scope.put(_BasicTasksController.new);

        final firstStarted = Completer<void>();
        final firstCancelled = Completer<void>();
        final first = controller.runLatest<String>('search', (ctx) async {
          firstStarted.complete();
          await ctx.cancelled;
          firstCancelled.complete();
          ctx.throwIfCancelled();
          return 'first';
        });
        unawaited(first.catchError((_) => ''));

        await firstStarted.future;
        final second = controller.runLatest<String>('search', (ctx) async {
          return 'second';
        });

        await firstCancelled.future;
        expect(await second, 'second');
        await expectLater(first, throwsA(isA<LevitTaskCancelledException>()));

        await scope.dispose();
      });

      test('runDrop drops overlapping submissions for the same id', () async {
        final scope = Levit.createScope('tasks-run-drop');
        final controller = scope.put(_BasicTasksController.new);

        final started = Completer<void>();
        final release = Completer<void>();
        final first = controller.runDrop<String>('submit', (ctx) async {
          started.complete();
          await release.future;
          return 'submitted';
        });

        await started.future;
        await expectLater(
          controller.runDrop<String>('submit', (_) async => 'duplicate'),
          throwsA(isA<LevitTaskDroppedException>()),
        );

        release.complete();
        expect(await first, 'submitted');
        await scope.dispose();
      });

      test('runQueued executes overlapping submissions in FIFO order',
          () async {
        final scope = Levit.createScope('tasks-run-queued');
        final controller = scope.put(_BasicTasksController.new);

        final order = <String>[];
        final firstRelease = Completer<void>();
        final first = controller.runQueued<String>('queue', (_) async {
          order.add('start-1');
          await firstRelease.future;
          order.add('end-1');
          return '1';
        });
        final second = controller.runQueued<String>('queue', (_) async {
          order.add('start-2');
          order.add('end-2');
          return '2';
        });

        await Future<void>.delayed(Duration.zero);
        expect(order, ['start-1']);

        firstRelease.complete();
        expect(await Future.wait([first, second]), ['1', '2']);
        expect(order, ['start-1', 'end-1', 'start-2', 'end-2']);
        await scope.dispose();
      });

      test('runJoin shares the result of an in-flight execution', () async {
        final scope = Levit.createScope('tasks-run-join');
        final controller = scope.put(_BasicTasksController.new);

        var runs = 0;
        final started = Completer<void>();
        final release = Completer<void>();

        final first = controller.runJoin<int>('fetch', (_) async {
          runs++;
          started.complete();
          await release.future;
          return 42;
        });
        await started.future;

        final second = controller.runJoin<int>('fetch', (_) async {
          runs++;
          return 99;
        });

        release.complete();
        expect(await Future.wait([first, second]), [42, 42]);
        expect(runs, 1);
        await scope.dispose();
      });

      test(
        'runCoalesceLatest runs current execution and coalesces trailing calls',
        () async {
          final scope = Levit.createScope('tasks-run-coalesce');
          final controller = scope.put(_BasicTasksController.new);

          final executed = <String>[];
          final started = Completer<void>();
          final release = Completer<void>();

          final first = controller.runCoalesceLatest<String>('save', (_) async {
            executed.add('v1');
            started.complete();
            await release.future;
            return 'v1';
          });
          await started.future;

          final middle =
              controller.runCoalesceLatest<String>('save', (_) async {
            executed.add('v2');
            return 'v2';
          });
          unawaited(middle.catchError((_) => ''));

          final trailing = controller.runCoalesceLatest<String>('save', (
            _,
          ) async {
            executed.add('v3');
            return 'v3';
          });

          release.complete();
          expect(await first, 'v1');
          expect(await trailing, 'v3');
          expect(executed, ['v1', 'v3']);
          await scope.dispose();
        },
      );
    });

    group('LevitTasksMixin conflict-policy helpers', () {
      test(
        'forwards conflict policies and reactive weight tracking across helpers',
        () async {
          final scope = Levit.createScope('reactive-tasks-helpers');
          final controller = scope.put(_ReactiveTasksController.new);

          final started = Completer<void>();
          final release = Completer<void>();
          final first = controller.runJoin<String>('sync', (ctx) async {
            started.complete();
            ctx.reportProgress(0.5);
            await release.future;
            return 'synced';
          }, weight: 2.0);
          await started.future;

          expect(controller.isBusy(), isTrue);
          expect(controller.taskDetails('sync')?.weight, 2.0);

          final joined =
              controller.runJoin<String>('sync', (_) async => 'other');
          release.complete();
          expect(await Future.wait([first, joined]), ['synced', 'synced']);
          expect(
            controller.taskStatus<String>('sync'),
            const LxSuccess('synced'),
          );

          expect(await controller.runLatest<int>('latest', (_) async => 1), 1);
          expect(await controller.runDrop<int>('drop', (_) async => 2), 2);
          expect(await controller.runQueued<int>('queued', (_) async => 3), 3);
          expect(
            await controller.runCoalesceLatest<int>('coalesce', (_) async => 4),
            4,
          );

          await scope.dispose();
        },
      );
    });
  });

  group('tasks engine access', () {
    group('LevitTasksMixin taskEngine access', () {
      test(
        'lazy-inits engine before onInit for manual test construction',
        () async {
          final controller = TestTasksController();

          final result =
              await controller.taskEngine.schedule((_) async => 'ok');

          expect(result, 'ok');
          await controller.onClose();
        },
      );

      test(
        'onInit reconfigures an engine created before initialization',
        () async {
          final controller = TestTasksController();
          final engine = controller.taskEngine;
          expect(engine.ownerPath, '?');

          controller.didAttachToScope(LevitScope.root('test'), key: 'test');
          controller.onInit();

          expect(controller.taskEngine, same(engine));
          expect(engine.ownerPath, controller.ownerPath);
          expect(engine.maxConcurrent, controller.maxConcurrentTasks);

          await controller.onClose();
        },
      );

      test('throws a clear error after the controller is closed', () async {
        final controller = TestTasksController();
        controller.onInit();
        await controller.onClose();

        expect(
          () => controller.taskEngine,
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              'taskEngine accessed after the controller was closed.',
            ),
          ),
        );
      });
    });

    group('LevitTasksMixin taskEngine access', () {
      test(
        'lazy-inits engine before onInit for manual test construction',
        () async {
          final controller = TestReactiveTasksController();

          final result = await controller.taskEngine.schedule((_) async => 42);

          expect(result, 42);
          await controller.onClose();
        },
      );

      test('lazy-inits isBusy and totalProgress before onInit', () async {
        final controller = TestReactiveTasksController();

        expect(controller.isBusy.value, isFalse);
        expect(controller.totalProgress.value, 0.0);

        await controller.onClose();
      });

      test(
        'onInit reconfigures an engine created before initialization',
        () async {
          final controller = TestReactiveTasksController();
          final engine = controller.taskEngine;
          expect(engine.ownerPath, '?');

          controller.didAttachToScope(
            LevitScope.root('reactive_test'),
            key: 'test',
          );
          controller.onInit();

          expect(controller.taskEngine, same(engine));
          expect(engine.ownerPath, controller.ownerPath);
          expect(engine.maxConcurrent, controller.maxConcurrentTasks);

          await controller.onClose();
        },
      );

      test('throws a clear error after the controller is closed', () async {
        final controller = TestReactiveTasksController();
        controller.onInit();
        await controller.onClose();

        expect(
          () => controller.isBusy,
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              'Reactive task state accessed after the controller was closed.',
            ),
          ),
        );
      });
    });
  });

  group('utility mixins', () {
    const interval = Duration(milliseconds: 10);
    const delay = Duration(milliseconds: 20);

    group('LevitTimeMixin intervals', () {
      test('an interval fires once per tick until cancelled', () {
        fakeAsync((time) {
          final controller = _TimeController()..onInit();
          var count = 0;
          controller.startInterval('tick', interval, (_) => count++);

          time.elapse(const Duration(milliseconds: 9));
          expect(count, 0);
          time.elapse(const Duration(milliseconds: 1));
          expect(count, 1);
          time.elapse(interval * 4);
          expect(count, 5);

          controller.cancelTimer('tick');
          expect(time.pendingTimers, isEmpty);
          time.elapse(interval * 5);
          expect(count, 5);
          _close(controller, time);
        });
      });

      test('closing the controller stops an active interval', () {
        fakeAsync((time) {
          final controller = _TimeController()..onInit();
          var count = 0;
          controller.startInterval('tick', interval, (_) => count++);

          time.elapse(interval * 2);
          expect(count, 2);
          _close(controller, time);
          time.elapse(interval * 5);
          expect(count, 2);
        });
      });
    });

    group('LevitTimeMixin debounce', () {
      test('only the last callback runs after the full delay', () {
        fakeAsync((time) {
          final controller = _TimeController()..onInit();
          final calls = <int>[];
          controller.debounce('id', delay, () => calls.add(1));
          time.elapse(delay ~/ 2);
          controller.debounce('id', delay, () => calls.add(2));

          time.elapse(const Duration(milliseconds: 19));
          expect(calls, isEmpty);
          time.elapse(const Duration(milliseconds: 1));
          expect(calls, [2]);
          expect(time.pendingTimers, isEmpty);
          _close(controller, time);
        });
      });

      test('cancelTimer prevents a pending callback', () {
        fakeAsync((time) {
          final controller = _TimeController()..onInit();
          var runs = 0;
          controller.debounce('id', delay, () => runs++);
          controller.cancelTimer('id');

          expect(time.pendingTimers, isEmpty);
          time.elapse(delay);
          expect(runs, 0);
          _close(controller, time);
        });
      });

      test('closing the controller cancels a pending callback', () {
        fakeAsync((time) {
          final controller = _TimeController()..onInit();
          var runs = 0;
          controller.debounce('id', delay, () => runs++);

          _close(controller, time);
          time.elapse(delay);
          expect(runs, 0);
        });
      });
    });
  });
}
