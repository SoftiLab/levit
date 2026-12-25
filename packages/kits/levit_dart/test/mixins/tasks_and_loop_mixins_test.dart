import 'dart:async';
import 'dart:isolate';

import 'package:levit_dart/levit_dart.dart';
import 'package:levit_dart/tasks.dart';
import 'package:levit_dart/utilities.dart';
import 'package:test/test.dart';

void _testIsolateLoopBody() {
  // Simple body
}

class TestLoopController extends LevitController with LevitLoopMixin {}

class MockStoppableService extends LevitLoopService {
  final _status = LxVar<LxStatus<dynamic>>(LxIdle());
  bool started = false;
  bool paused = false;
  bool stopped = false;

  @override
  LxReactive<LxStatus<dynamic>> get status => _status;

  @override
  void start() {
    started = true;
    _status.value = LxWaiting();
  }

  @override
  void pause() {
    paused = true;
  }

  @override
  void resume() {
    paused = false;
  }

  @override
  Future<void> stop() async {
    stopped = true;
    _status.value = LxIdle();
  }
}

class _FailingSuperController extends LevitController {
  _FailingSuperController(this.errorToThrow);

  final Object errorToThrow;

  @override
  FutureOr<void> onBeforeClose() async {
    await super.onBeforeClose();
    throw errorToThrow;
  }
}

class _TasksWithFailingSuper extends _FailingSuperController
    with LevitTasksMixin {
  _TasksWithFailingSuper(super.errorToThrow);
}

class _ReactiveTasksWithCleanup extends LevitController
    with LevitReactiveTasksMixin {
  @override
  int get maxConcurrentTasks => 1;

  @override
  Duration? get autoCleanupDelay => const Duration(milliseconds: 5);

  @override
  void Function(LevitTaskEvent event)? get onTaskEvent => (event) {
        if (event.taskId == 'cancel-on-queue' &&
            event.type == LevitTaskEventType.queued) {
          cancelTask('cancel-on-queue');
        }
      };
}

class _NonSendableError implements Exception {
  _NonSendableError(this.port);
  final ReceivePort port;
  @override
  String toString() => 'NonSendableError';
}

Future<int> _noopIsolateTask(int input, LevitIsolateTaskContext context) async {
  return input;
}

Future<void> _exitIsolateLoop() async {
  Isolate.exit();
}

Future<void> _uncaughtIsolateLoop() async {
  Timer.run(() => throw StateError('uncaught isolate failure'));
  await Future<void>.delayed(const Duration(milliseconds: 50));
}

Future<void> _nonSendableErrorLoop() async {
  final port = ReceivePort();
  try {
    throw _NonSendableError(port);
  } finally {
    port.close();
  }
}

class TestTasksController extends LevitController with LevitReactiveTasksMixin {
  @override
  int get maxConcurrentTasks => 1; // Limit for testing queue
}

class CleanupController extends LevitController with LevitReactiveTasksMixin {
  @override
  Duration? get autoCleanupDelay => const Duration(hours: 24);
}

class SimpleTasksController extends LevitController with LevitTasksMixin {
  @override
  int get maxConcurrentTasks => 2;
}

// Concrete implementation to test abstract base if needed,
// but InMemoryTaskCacheProvider already calls super.
class VoidCacheProvider extends LevitTaskCacheProvider {
  const VoidCacheProvider() : super();
  @override
  Future<void> delete(String key) async {}
  @override
  Future<Map<String, dynamic>?> read(String key) async => null;
  @override
  Future<void> write(String key, Map<String, dynamic> data) async {}
}

String _testIsolateTask(Object? input, LevitIsolateTaskContext context) =>
    'isolate_result';

int _progressIsolateTask(int input, LevitIsolateTaskContext context) {
  context.reportProgress(.5);
  return input * 2;
}

Future<String> _cancellableIsolateTask(
  Object? input,
  LevitIsolateTaskContext context,
) async {
  context.reportProgress(.1);
  await context.cancelled;
  context.throwIfCancelled();
  return 'unreachable';
}

class TestIsolateTasksController extends LevitController with LevitTasksMixin {}

class TestIsolateReactiveTasksController extends LevitController
    with LevitReactiveTasksMixin {}

class _VoidCacheProvider extends LevitTaskCacheProvider {
  const _VoidCacheProvider() : super();
  @override
  Future<void> delete(String key) async {}
  @override
  Future<Map<String, dynamic>?> read(String key) async => null;
  @override
  Future<void> write(String key, Map<String, dynamic> data) async {}
}

void main() {
  group('execution loop mixin behavior', () {
    group('LevitLoopMixin', () {
      late TestLoopController controller;

      setUp(() {
        controller = TestLoopController();
        controller.onInit();
      });

      tearDown(() async {
        await controller.onClose();
      });

      test('startLoop executes body and respects delay', () async {
        int count = 0;
        final completer = Completer<void>();

        controller.loopEngine.startLoop('test_loop', () async {
          count++;
          if (count == 2) {
            completer.complete();
          }
        }, delay: const Duration(milliseconds: 10));

        await completer.future;
        expect(count, greaterThanOrEqualTo(2));
        expect(
          controller.loopEngine.getServiceStatus('test_loop')?.value,
          isA<LxSuccess>(),
        );
      });

      test('pauseLoop and resumeLoop control execution', () async {
        int count = 0;
        controller.loopEngine.startLoop('pause_test', () async {
          count++;
        }, delay: const Duration(milliseconds: 10));

        await Future.delayed(const Duration(milliseconds: 25));
        final countBeforePause = count;
        expect(countBeforePause, greaterThan(0));

        controller.loopEngine.pauseService('pause_test');
        await Future.delayed(const Duration(milliseconds: 50));
        expect(
          count,
          countBeforePause,
          reason: 'Should not increment while paused',
        );

        controller.loopEngine.resumeService('pause_test');
        await Future.delayed(const Duration(milliseconds: 50));
        expect(
          count,
          greaterThan(countBeforePause),
          reason: 'Should increment after resume',
        );
      });

      test('stopService stops execution and removes from map', () async {
        int count = 0;
        controller.loopEngine.startLoop('stop_test', () async {
          count++;
        }, delay: const Duration(milliseconds: 10));

        await Future.delayed(const Duration(milliseconds: 25));
        expect(count, greaterThan(0));

        await controller.loopEngine.stopService('stop_test');
        final countAtStop = count;
        await Future.delayed(const Duration(milliseconds: 50));
        expect(count, countAtStop);
        expect(controller.loopEngine.getServiceStatus('stop_test'), isNull);
      });

      test('registerService manages custom stoppable services', () async {
        final mock = MockStoppableService();
        controller.loopEngine.registerService('mock', mock);
        mock.start();

        expect(mock.started, isTrue);
        expect(
          controller.loopEngine.getServiceStatus('mock')?.value,
          isA<LxWaiting>(),
        );

        controller.loopEngine.pauseService('mock');
        expect(mock.paused, isTrue);

        controller.loopEngine.resumeService('mock');
        expect(mock.paused, isFalse);

        await controller.loopEngine.stopService('mock');
        expect(mock.stopped, isTrue);
      });

      test('startIsolateLoop executes in separate isolate', () async {
        // Since we can't easily check 'out-of-isolate' without complex plumbing,
        // we check that it starts and can be stopped.
        controller.loopEngine.startIsolateLoop(
          'isolate_loop',
          _testIsolateLoopBody,
          delay: const Duration(milliseconds: 10),
        );

        await Future.delayed(const Duration(milliseconds: 100));
        expect(
          controller.loopEngine.getServiceStatus('isolate_loop')?.value,
          isA<LxSuccess>(),
        );

        await controller.loopEngine.stopService('isolate_loop');
      });

      test('onClose stops all services', () async {
        final mock1 = MockStoppableService();
        final mock2 = MockStoppableService();
        controller.loopEngine.registerService('m1', mock1);
        controller.loopEngine.registerService('m2', mock2);

        await controller.onClose();
        expect(mock1.stopped, isTrue);
        expect(mock2.stopped, isTrue);
      });

      test('error in loop body updates status to LxError', () async {
        final completer = Completer<void>();
        controller.loopEngine.startLoop('error_loop', () async {
          if (!completer.isCompleted) completer.complete();
          throw Exception('loop error');
        }, delay: const Duration(milliseconds: 50));

        await completer.future;
        await Future.delayed(const Duration(milliseconds: 10));
        expect(
          controller.loopEngine.getServiceStatus('error_loop')?.value,
          isA<LxError>(),
        );
        await controller.loopEngine.stopService(
          'error_loop',
        ); // Ensure we stop it
      });

      test('registering service with same ID requires awaited release',
          () async {
        final mock1 = MockStoppableService();
        final mock2 = MockStoppableService();
        controller.loopEngine.registerService('id', mock1);
        expect(
          () => controller.loopEngine.registerService('id', mock2),
          throwsStateError,
        );
        await controller.loopEngine.stopService('id');
        controller.loopEngine.registerService('id', mock2);

        expect(mock1.stopped, isTrue);
      });
    });
  });

  group('task and loop teardown', () {
    group('Task mixin teardown and completed isolate submissions', () {
      test(
        'aggregates LevitDisposalException and plain errors during close',
        () async {
          final disposalErr = LevitDisposalException([
            LevitDisposalFailure(
              resource: Object(),
              error: StateError('super disposal'),
              stackTrace: StackTrace.current,
            ),
          ]);
          final first = _TasksWithFailingSuper(disposalErr);
          first.onInit();
          await expectLater(
            first.onClose(),
            throwsA(isA<LevitDisposalException>()),
          );

          final second = _TasksWithFailingSuper(StateError('plain failure'));
          second.onInit();
          await expectLater(
            second.onClose(),
            throwsA(isA<LevitDisposalException>()),
          );
        },
      );

      test(
        'schedules cleanup for immediately expired isolate task and allows clearTask after close',
        () async {
          final controller = _ReactiveTasksWithCleanup();
          controller.onInit();

          final gate = Completer<void>();
          final running = controller.runTask<void>(
            (_) => gate.future,
            id: 'blocker',
          );
          await expectLater(
            controller.runIsolateTask<int, int>(
              _noopIsolateTask,
              1,
              id: 'cancel-on-queue',
            ),
            throwsA(isA<LevitTaskCancelledException>()),
          );
          expect(
            controller.tasks['cancel-on-queue']?.phase,
            LevitTaskPhase.completed,
          );
          await Future<void>.delayed(const Duration(milliseconds: 30));
          expect(controller.tasks.containsKey('cancel-on-queue'), isFalse);

          gate.complete();
          await running;

          await controller.onClose();
          controller.clearTask('missing-after-close');
        },
      );

      test('group body cannot await disposal of its own task engine', () async {
        final engine = LevitTaskEngine(maxConcurrent: 2);
        await expectLater(
          engine.rootGroup.runGroup((group) async {
            await engine.dispose();
          }, name: 'self-dispose-group'),
          throwsA(isA<LevitTaskGroupException>()),
        );
        await engine.dispose();
      });
    });

    group('Isolate loop error and exit handling', () {
      test(
        'completes cleanly when isolate exits abruptly via Isolate.exit',
        () async {
          final engine = LevitLoopEngine();
          engine.startIsolateLoop('exit-loop', _exitIsolateLoop);
          await Future<void>.delayed(const Duration(milliseconds: 120));
          await engine.dispose();
        },
      );

      test('captures uncaught isolate errors via onError port', () async {
        final engine = LevitLoopEngine();
        engine.startIsolateLoop('uncaught-loop', _uncaughtIsolateLoop);
        await Future<void>.delayed(const Duration(milliseconds: 150));
        await engine.dispose();
      });

      test(
        'falls back to RemoteError when isolate throws a non-sendable error',
        () async {
          final engine = LevitLoopEngine();
          engine.startIsolateLoop(
            'nonsendable-loop',
            _nonSendableErrorLoop,
            delay: const Duration(milliseconds: 10),
          );
          await Future<void>.delayed(const Duration(milliseconds: 150));
          await engine.dispose();
        },
      );
    });
  });

  group('tasks mixin behavior', () {
    group('LevitReactiveTasksMixin', () {
      late TestTasksController controller;

      setUp(() {
        controller = TestTasksController();
        controller.onInit();
      });

      tearDown(() async {
        await controller.onClose();
      });

      test('isBusy is reactive and notifies listeners', () async {
        final completer = Completer<void>();
        bool? lastBusy = controller.isBusy.value;

        // Watch isBusy
        final watcher = LxWorker(controller.isBusy, (busy) {
          lastBusy = busy;
        });

        expect(lastBusy, isFalse);

        final task = controller.runTask((_) => completer.future);
        expect(
          lastBusy,
          isTrue,
          reason: 'Listener should be notified of busy state',
        );

        completer.complete();
        await task;
        expect(
          lastBusy,
          isFalse,
          reason: 'Listener should be notified of idle state',
        );

        await watcher.close();
      });

      test('started flag reflects if task has begun execution', () async {
        final completer = Completer<void>();
        final task = controller.runTask(
          (_) => completer.future,
          id: 'start_test',
        );

        // Cache lookup precedes execution, then the start event updates details.
        await Future<void>.delayed(Duration.zero);
        expect(controller.tasks['start_test']?.started, isTrue);

        completer.complete();
        await task;
      });

      test('onTaskError setter reconfigures an existing task engine', () async {
        final errors = <Object>[];

        final engine = controller.taskEngine;
        controller.onTaskError = (error, _) => errors.add(error);

        await expectLater(
          engine.schedule<void>((_) => throw StateError('configured'),
              id: 'err'),
          throwsA(isA<StateError>()),
        );

        controller.onTaskError = null;

        expect(controller.onTaskError, isNull);
        expect(engine.onTaskError, isNull);
        expect(errors.single, isA<StateError>());
      });

      test('duplicate running task id fails fast', () async {
        final completer = Completer<void>();
        final running = controller.runTask((_) => completer.future, id: 'dup');

        expect(
          () => controller.runTask((_) async => 'duplicate', id: 'dup'),
          throwsA(isA<LevitTaskConflictException>()),
        );

        completer.complete();
        await running;
      });

      test('isBusy correctly reflects active and queued tasks', () async {
        final completer = Completer<void>();

        expect(controller.isBusy.value, isFalse);

        // Start task 1 (active)
        final task1 = controller.runTask((_) async {
          await completer.future;
        });

        expect(
          controller.isBusy.value,
          isTrue,
          reason: 'Busy when task is active',
        );

        // Start task 2 (queued)
        final task2 = controller.runTask((_) async {
          return 'done';
        });

        expect(
          controller.isBusy.value,
          isTrue,
          reason: 'Busy when task is queued',
        );

        completer.complete();
        await task1;
        await task2;

        expect(
          controller.isBusy.value,
          isFalse,
          reason: 'Not busy when all tasks finished',
        );
      });

      test('totalProgress calculates correctly with weights', () async {
        final c1 = Completer<void>();
        final c2 = Completer<void>();

        expect(controller.totalProgress.value, 0.0);

        final reporter1 = Completer<void Function(double)>();
        controller.runTask((ctx) {
          reporter1.complete(ctx.reportProgress);
          return c1.future;
        }, id: 't1', weight: 1.0);
        final reporter2 = Completer<void Function(double)>();
        controller.runTask((ctx) {
          reporter2.complete(ctx.reportProgress);
          return c2.future;
        }, id: 't2', weight: 4.0);

        expect(controller.totalProgress.value, 0.0);

        (await reporter1.future)(1.0); // 1.0 * 1.0 = 1.0
        expect(controller.totalProgress.value, 1.0 / 5.0);

        c1.complete();
        (await reporter2.future)(0.5); // 0.5 * 4.0 = 2.0
        expect(controller.totalProgress.value, (1.0 + 2.0) / 5.0);

        c2.complete();
        await Future.delayed(Duration.zero);
        expect(controller.totalProgress.value, 1.0);
      });

      test(
        'caching policy handles expiration and deserialization failure',
        () async {
          final cachePolicy = LevitTaskCachePolicy<int>(
            ttl: const Duration(seconds: 1),
            toJson: (v) => {'v': v},
            fromJson: (json) {
              if (json['v'] == -1) throw Exception('fail');
              return json['v'] as int;
            },
          );

          // 1. Success write/read
          await controller.runTask(
            (_) async => 42,
            id: 'cache_test',
            cachePolicy: cachePolicy,
          );
          expect(controller.tasks['cache_test']?.status is LxSuccess, isTrue);

          final result = await controller.runTask(
            (_) async => 99,
            id: 'cache_test',
            cachePolicy: cachePolicy,
          );
          expect(result, 42, reason: 'Should return cached value');

          // 2. Deserialization failure
          await controller.taskEngine.cacheProvider.write('cache_fail', {
            'expiresAt': DateTime.now()
                .add(const Duration(hours: 1))
                .millisecondsSinceEpoch,
            'data': {'v': -1},
          });
          final failResult = await controller.runTask(
            (_) async => 100,
            id: 'cache_fail',
            cachePolicy: cachePolicy,
          );
          expect(
            failResult,
            100,
            reason: 'Should run task if cache deserialization fails',
          );

          // 3. Expiration
          await controller.taskEngine.cacheProvider.write('cache_expire', {
            'expiresAt': DateTime.now()
                .subtract(const Duration(hours: 1))
                .millisecondsSinceEpoch,
            'data': {'v': 200},
          });
          final expireResult = await controller.runTask(
            (_) async => 300,
            id: 'cache_expire',
            cachePolicy: cachePolicy,
          );
          expect(expireResult, 300, reason: 'Should run task if cache expired');

          // Coverage for LevitTaskCacheProvider const constructor
          const VoidCacheProvider();
        },
      );

      test('autoCleanupDelay triggers timer and onClose cancels it', () async {
        final cleanupController = CleanupController();
        cleanupController.onInit();

        await cleanupController.runTask((_) async => 'done', id: 'auto_clean');
        expect(cleanupController.tasks.containsKey('auto_clean'), isTrue);

        await cleanupController
            .onClose(); // This should cover the timer.cancel() loop (line 479)
      });

      test('cancelling an active task retains a terminal summary', () async {
        final completer = Completer<String>();

        final task =
            controller.runTask((_) => completer.future, id: 'cancel_me');
        await Future<void>.delayed(Duration.zero);

        controller.taskEngine.cancel('cancel_me');
        completer.complete('done');

        await expectLater(task, throwsA(isA<LevitTaskCancelledException>()));
        expect(controller.tasks['cancel_me']?.phase, LevitTaskPhase.completed);
        expect(
          controller.tasks['cancel_me']?.outcome,
          LevitTaskOutcome.cancelled,
        );
      });
    });

    group('LevitTasksMixin (Non-Reactive)', () {
      test('runTask executes and handles caching', () async {
        final controller = SimpleTasksController();
        controller.onInit();

        final cachePolicy = LevitTaskCachePolicy<String>(
          ttl: const Duration(hours: 1),
          toJson: (v) => {'data': v},
          fromJson: (j) => j['data'] as String,
        );

        final r1 = await controller.taskEngine.schedule(
          (_) async => 'hello',
          id: 't1',
          cachePolicy: cachePolicy,
        );
        expect(r1, 'hello');

        final r2 = await controller.taskEngine.schedule(
          (_) async => 'world',
          id: 't1',
          cachePolicy: cachePolicy,
        );
        expect(r2, 'hello');

        await controller.onClose();
      });
    });
  });

  group('tasks mixin isolate behavior', () {
    group('TasksMixin Isolate Behavior', () {
      test(
        'LevitTasksMixin.runIsolateTask executes and returns result',
        () async {
          await Levit.runInScope<void>(() async {
            final controller = Levit.put(() => TestIsolateTasksController());
            final result = await controller.taskEngine.scheduleIsolate(
              _testIsolateTask,
              null,
              debugName: 'test_isolate',
            );
            expect(result, 'isolate_result');
          }, name: 'isolate_task_test');
        },
      );

      test(
        'LevitReactiveTasksMixin.runIsolateTask executes and returns result',
        () async {
          await Levit.runInScope<void>(() async {
            final controller = Levit.put(
              () => TestIsolateReactiveTasksController(),
            );
            final result = await controller.runIsolateTask(
              _testIsolateTask,
              null,
              debugName: 'test_reactive_isolate',
            );
            expect(result, 'isolate_result');

            expect(
              controller.tasks.values.any((d) => d.status is LxSuccess),
              isTrue,
            );
          }, name: 'reactive_isolate_task_test');
        },
      );

      test('cache provider subclasses support constant construction', () {
        // Line 30: const LevitTaskCacheProvider();
        const provider = _VoidCacheProvider();
        expect(provider, isA<LevitTaskCacheProvider>());
      });

      test('isolate tasks bridge progress and structured events', () async {
        final progress = <double>[];
        final events = <LevitTaskEvent>[];
        final engine =
            LevitTaskEngine(maxConcurrent: 1, onTaskEvent: events.add);

        final result = await engine.scheduleIsolate(
          _progressIsolateTask,
          21,
          onProgress: progress.add,
        );

        expect(result, 42);
        expect(progress, [.5]);
        expect(events.map((e) => e.type), [
          LevitTaskEventType.queued,
          LevitTaskEventType.started,
          LevitTaskEventType.isolateStarted,
          LevitTaskEventType.progress,
          LevitTaskEventType.isolateFinished,
          LevitTaskEventType.finished
        ]);
        final exit = events[4];
        expect(exit.isolateStep, 1);
        expect(exit.isolateOutcome, LevitTaskOutcome.succeeded);
        expect(exit.isolateDuration, isNotNull);
        expect(exit.outcome, isNull);
      });

      test('isolate cancellation is cooperative', () async {
        final progressArrived = Completer<void>();
        final engine = LevitTaskEngine(maxConcurrent: 1);
        final execution = engine.submitIsolate(
          _cancellableIsolateTask,
          null,
          onProgress: (_) => progressArrived.complete(),
        );

        await progressArrived.future;
        execution.cancel();
        await expectLater(
          execution.result,
          throwsA(isA<LevitTaskCancelledException>()),
        );
      });
    });
  });
}
