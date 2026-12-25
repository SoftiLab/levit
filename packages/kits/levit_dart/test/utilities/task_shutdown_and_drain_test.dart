import 'dart:async';

import 'package:levit_dart/levit_dart.dart';
import 'package:levit_dart/tasks.dart';
import 'package:levit_dart/utilities.dart';
import 'package:test/test.dart';

class _ReactiveTaskController extends LevitController
    with LevitReactiveTasksMixin {}

class _CancelOnQueuedMiddleware extends LevitTaskMiddleware {
  final LevitTaskEngine engine;
  final String targetId;

  _CancelOnQueuedMiddleware(this.engine, this.targetId);

  @override
  void onTaskEvent(LevitTaskEvent event) {
    if (event.taskId == targetId && event.type == LevitTaskEventType.queued) {
      engine.cancel(targetId);
    }
  }
}

class _CorruptCacheProvider implements LevitTaskCacheProvider {
  final Map<String, Map<String, dynamic>> entries = {
    'corrupt': {'expiresAt': 'not-an-int', 'data': {}},
  };

  @override
  Future<void> delete(String key) async {
    entries.remove(key);
  }

  @override
  Future<Map<String, dynamic>?> read(String key) async => entries[key];

  @override
  Future<void> write(String key, Map<String, dynamic> data) async {
    entries[key] = data;
  }
}

FutureOr<void> _noopIsolateLoop() {}

class _ReactiveTasksAsyncMapController extends LevitController
    with LevitReactiveTasksMixin {
  late final items = lxAsyncMap<int, int>((key, _) async => key * 2);
}

class _TimeGuardController extends LevitController with LevitTimeMixin {}

class _CountingLoopService implements LevitLoopService {
  final _status = LxVar<LxStatus<dynamic>>(LxIdle());
  int stopCalls = 0;
  final Completer<void> stopGate = Completer<void>();

  @override
  LxReactive<LxStatus<dynamic>> get status => _status;

  @override
  void start() {}

  @override
  void pause() {}

  @override
  void resume() {}

  @override
  Future<void> stop() async {
    stopCalls++;
    await stopGate.future;
    await _status.close();
  }
}

class _FailingWriteCache implements LevitTaskCacheProvider {
  int writeAttempts = 0;

  @override
  Future<void> delete(String key) async {}

  @override
  Future<Map<String, dynamic>?> read(String key) async => null;

  @override
  Future<void> write(String key, Map<String, dynamic> data) async {
    writeAttempts++;
    throw StateError('disk full');
  }
}

class _LazyClosingTasksController extends LevitController
    with LevitTasksMixin {}

class Owner extends LevitController with LevitReactiveTasksMixin {}

class PlainOwner extends LevitController with LevitTasksMixin {}

class TimeFirstOwner extends LevitController
    with LevitTimeMixin, LevitReactiveTasksMixin {}

class TasksFirstOwner extends LevitController
    with LevitReactiveTasksMixin, LevitTimeMixin {}

class LoopFirstOwner extends LevitController
    with LevitLoopMixin, LevitTasksMixin {}

class TasksBeforeLoopOwner extends LevitController
    with LevitTasksMixin, LevitLoopMixin {}

class ProbeService implements LevitLoopService {
  bool stopped = false;
  @override
  final status = LxVar<LxStatus<dynamic>>(LxIdle());
  @override
  void start() {}
  @override
  void pause() {}
  @override
  void resume() {}
  @override
  Future<void> stop() async {
    stopped = true;
    await status.close();
  }
}

Future<int> cancellableIsolate(int input, LevitIsolateTaskContext task) async {
  task.reportProgress(.5);
  await task.cancelled;
  return input;
}

int _leavesTimerRunning(int input, LevitIsolateTaskContext context) {
  Timer.periodic(const Duration(seconds: 1), (_) {});
  if (input < 0) throw StateError('negative');
  return input * 2;
}

void main() {
  group('task and loop drain contracts', () {
    test(
      'LevitTaskEngine.drain and LevitTaskGroup.drain complete without prior requestCancel',
      () async {
        final engine = LevitTaskEngine(maxConcurrent: 1);
        final group = LevitTaskGroup(engine: engine);

        await group.drain().timeout(const Duration(seconds: 2));
        await engine.drain().timeout(const Duration(seconds: 2));
        await engine.dispose();
      },
    );

    test('parent LevitTaskGroup body can dispose a child group', () async {
      final engine = LevitTaskEngine(maxConcurrent: 2);
      await engine.rootGroup.runGroup((parent) async {
        final child = LevitTaskGroup(engine: engine, parent: parent);
        await child.dispose();
        expect(child.isComplete, isTrue);
      });
      await engine.dispose();
    });

    test(
      'LevitTaskGroup.runGroup rejects inside a leaf task without leaking a child group',
      () async {
        final engine = LevitTaskEngine(maxConcurrent: 1);
        await engine.schedule((context) async {
          await expectLater(
            context.group.runGroup(
              (_) {},
              deadline: DateTime.now().add(const Duration(hours: 1)),
            ),
            throwsStateError,
          );
        });

        expect(engine.taskTree.value.children, isEmpty);
        await engine.dispose();
      },
    );

    test(
      'LevitTaskConflictPolicy.restart preserves running task when queue is at maxPending',
      () async {
        final engine = LevitTaskEngine(maxConcurrent: 1, maxPending: 1);
        final started = Completer<void>();
        final release = Completer<void>();

        final first = engine.submit<int>((ctx) async {
          started.complete();
          await release.future;
          ctx.throwIfCancelled();
          return 1;
        }, id: 'job');
        await started.future;

        final queued = engine.submit<int>((_) => 2, id: 'other');

        expect(
          () => engine.submit<int>(
            (_) => 3,
            id: 'job',
            conflictPolicy: LevitTaskConflictPolicy.restart,
          ),
          throwsA(isA<LevitTaskQueueFullException>()),
        );

        release.complete();
        expect(await first.result, 1);
        expect(await queued.result, 2);
        await engine.dispose();
      },
    );

    test(
      'corrupt expiresAt in task cache is deleted and falls back to execution',
      () async {
        final cache = _CorruptCacheProvider();
        final engine = LevitTaskEngine(maxConcurrent: 1, cacheProvider: cache);

        final result = await engine.schedule<int>(
          (_) => 42,
          id: 'corrupt',
          cachePolicy: LevitTaskCachePolicy<int>(
            key: 'corrupt',
            ttl: const Duration(minutes: 5),
            toJson: (v) => {'v': v},
            fromJson: (json) => json['v'] as int,
          ),
        );

        expect(result, 42);
        expect(cache.entries['corrupt']?['expiresAt'], isA<int>());
        await engine.dispose();
      },
    );

    test(
      'LevitLoopEngine ignores pause and resume after requestCancel and stop',
      () async {
        final engine = LevitLoopEngine();
        engine.startLoop('tick', () async {},
            delay: const Duration(seconds: 1));
        engine.pauseService('tick');

        final stopping = engine.stopService('tick');
        expect(() => engine.resumeService('tick'), returnsNormally);
        expect(() => engine.pauseService('tick'), returnsNormally);
        await stopping;
        await engine.dispose();
      },
    );

    test('isolate loop pause before handshake does not overwrite stop',
        () async {
      final engine = LevitLoopEngine();
      engine.startIsolateLoop(
        'iso',
        _noopIsolateLoop,
        delay: const Duration(milliseconds: 50),
      );
      final stopping = engine.stopService('iso');
      engine.pauseService('iso');
      engine.resumeService('iso');

      await stopping.timeout(const Duration(seconds: 5));
      await engine.dispose();
    });

    test(
      'LevitAsyncMap.isFresh is true during LxSuccess notification and false while closing',
      () async {
        final gate = Completer<int>();
        late LevitAsyncMap<String, int> map;
        map = LevitAsyncMap<String, int>((_, __) => gate.future);

        bool? freshInsideListener;
        final entry = map.entry('k');
        entry.addListener(() {
          if (entry.value is LxSuccess<int>) {
            freshInsideListener = map.isFresh('k');
          }
        });

        gate.complete(7);
        await Future<void>.delayed(Duration.zero);
        expect(freshInsideListener, isTrue);

        map.requestCancel();
        expect(map.isFresh('k'), isFalse);
        await map.dispose();
      },
    );

    test(
      'LevitReactiveTasksMixin does not leave isBusy true on synchronous cancel during submit',
      () async {
        final scope = LevitScope.root('sync_cancel');
        final controller = scope.put(_ReactiveTaskController.new);
        final middleware = _CancelOnQueuedMiddleware(
          controller.taskEngine,
          'cancel_me',
        );
        LevitTaskMiddleware.add(middleware);
        addTearDown(() => LevitTaskMiddleware.remove(middleware));

        await expectLater(
          controller.runTask((_) => 1, id: 'cancel_me'),
          throwsA(isA<LevitTaskCancelledException>()),
        );

        expect(controller.isBusy.value, isFalse);
        expect(controller.tasks['cancel_me']?.phase, LevitTaskPhase.completed);
        await scope.dispose();
      },
    );
  });

  group('task and loop reliability', () {
    test(
      'LevitRetryPolicy.delayFor never overflows 64-bit integers at high attempts',
      () {
        final policy = LevitRetryPolicy(
          maxRetries: 60,
          shouldRetry: (_, __) => true,
          initialDelay: const Duration(milliseconds: 500),
          maxDelay: const Duration(seconds: 30),
          jitter: 0.0,
        );
        expect(
            policy.delayFor(46, randomValue: 0.5), const Duration(seconds: 30));
        expect(
            policy.delayFor(55, randomValue: 0.5), const Duration(seconds: 30));

        final powerOfTwo = LevitRetryPolicy(
          maxRetries: 60,
          shouldRetry: (_, __) => true,
          initialDelay: const Duration(milliseconds: 1024),
          maxDelay: const Duration(seconds: 10),
          jitter: 0.0,
        );
        expect(
          powerOfTwo.delayFor(52, randomValue: 0.5),
          const Duration(seconds: 10),
        );
      },
    );

    test(
      'LevitTaskCacheProvider.inMemory evicts oldest entries and isolates mutations',
      () async {
        expect(
          () => LevitTaskCacheProvider.inMemory(maxEntries: 0),
          throwsRangeError,
        );
        final cache = LevitTaskCacheProvider.inMemory(maxEntries: 2);
        await cache.write('a', {
          'nested': {'v': 1},
          'list': [1, 2],
        });
        await cache.write('b', {'v': 2});
        await cache.write('c', {'v': 3});

        expect(await cache.read('a'), isNull);
        final readB = await cache.read('b');
        expect(readB, {'v': 2});
        readB!['v'] = 999;
        expect(await cache.read('b'), {'v': 2});
      },
    );

    test(
      'cache write failures do not trigger task retries and child group cache keys are isolated',
      () async {
        final failingCache = _FailingWriteCache();
        final engine1 = LevitTaskEngine(
          maxConcurrent: 2,
          cacheProvider: failingCache,
        );
        var runs = 0;
        final value = await engine1.schedule<int>(
          (_) async {
            runs++;
            return 7;
          },
          id: 'save',
          retryPolicy: LevitRetryPolicy(
            maxRetries: 3,
            shouldRetry: (_, __) => true,
            initialDelay: const Duration(milliseconds: 1),
          ),
          cachePolicy: LevitTaskCachePolicy<int>(
            ttl: const Duration(minutes: 1),
            toJson: (v) => {'v': v},
            fromJson: (m) => m['v'] as int,
          ),
        );
        expect(value, 7);
        expect(runs, 1);
        expect(failingCache.writeAttempts, 1);
        await engine1.dispose();

        // Two child groups with the same taskId and null explicit key do not collide.
        final engine2 = LevitTaskEngine(maxConcurrent: 2);
        final policy = LevitTaskCachePolicy<String>(
          ttl: const Duration(minutes: 1),
          toJson: (v) => {'v': v},
          fromJson: (m) => m['v'] as String,
        );
        final r1 = await engine2.rootGroup.runGroup(
          (g) => g.schedule((_) => 'one', id: 'shared', cachePolicy: policy),
        );
        final r2 = await engine2.rootGroup.runGroup(
          (g) => g.schedule((_) => 'two', id: 'shared', cachePolicy: policy),
        );
        expect(r1, 'one');
        expect(r2, 'two');
        await engine2.dispose();
      },
    );

    test(
      'LevitTaskGroup deduplicates awaited failing child errors in LevitTaskGroupException',
      () async {
        final engine = LevitTaskEngine(maxConcurrent: 2);
        final boom = StateError('child boom');
        try {
          await engine.rootGroup.runGroup((group) async {
            await group.schedule<int>((_) async => throw boom);
          });
          fail('Expected LevitTaskGroupException');
        } on LevitTaskGroupException catch (e) {
          expect(e.failures.length, 1);
          expect(e.failures.single.error, same(boom));
        }
        await engine.dispose();
      },
    );

    test(
      'LevitLoopEngine rejects self-stop, deduplicates concurrent stopService, ignores unknown pauseService, and respects rapid resume-pause',
      () async {
        final engine = LevitLoopEngine();
        final service = _CountingLoopService();
        engine.pauseService('unknown');
        engine.registerService('svc', service);
        engine.pauseAllServices();
        engine.resumeAllServices();

        final s1 = engine.stopService('svc');
        final s2 = engine.stopService('svc');
        expect(identical(s1, s2), isTrue);
        service.stopGate.complete();
        await s1;
        expect(service.stopCalls, 1);

        // Self-stop inside a loop body throws StateError instead of deadlocking.
        final threwSelfStop = Completer<Object>();
        engine.startLoop('self', () async {
          try {
            await engine.stopService('self');
          } catch (e) {
            if (!threwSelfStop.isCompleted) threwSelfStop.complete(e);
          }
        }, delay: const Duration(milliseconds: 5));
        expect(await threwSelfStop.future, isA<StateError>());
        await engine.dispose();
      },
    );

    test(
      'LevitTimeMixin guards re-entrant throttle, ignores timers after close, and prunes disposed countdowns',
      () async {
        final controller = _TimeGuardController();
        var calls = 0;
        void runThrottled() {
          controller.throttle('t', const Duration(milliseconds: 50), () {
            calls++;
            if (calls < 3) runThrottled();
          });
        }

        runThrottled();
        expect(calls, 1);

        final cd = controller.startCountdown(
          duration: const Duration(milliseconds: 10),
          interval: const Duration(milliseconds: 5),
        );
        await cd.dispose();

        await controller.onClose();
        controller.debounce(
            'd', const Duration(milliseconds: 1), () => calls++);
        controller.throttle(
            't2', const Duration(milliseconds: 1), () => calls++);
        controller.startInterval(
          'i',
          const Duration(milliseconds: 1),
          (_) => calls++,
        );
        await Future<void>.delayed(const Duration(milliseconds: 15));
        expect(calls, 1);
      },
    );

    test(
      'lxAsyncMap shares LevitReactiveTasksMixin.taskEngine, isFresh does not track reactives, and invalidateAll visits every key',
      () async {
        final scope = LevitScope.root('reactive_tasks_map');
        final controller = scope.put(_ReactiveTasksAsyncMapController.new);
        expect(await controller.items.fetch(3), 6);

        // isFresh does not register reactive dependencies inside LxComputed.
        var recomputes = 0;
        final probe = LxComputed(() {
          recomputes++;
          return controller.items.isFresh(3);
        });
        void noop() {}
        probe.addListener(noop);
        expect(probe.value, isTrue);
        expect(recomputes, 1);
        await controller.items.refresh(3);
        expect(recomputes, 1);
        probe.removeListener(noop);
        await probe.close();

        // invalidateAll attempts all keys even if the first active key throws.
        var failKey1 = false;
        var key2Loads = 0;
        final map = LevitAsyncMap<int, int>((key, _) async {
          if (key == 1 && failKey1) throw StateError('key1 failed');
          if (key == 2) key2Loads++;
          return key;
        });
        final e1 = map.entry(1);
        final e2 = map.entry(2);
        e1.addListener(noop);
        e2.addListener(noop);
        await map.fetch(1);
        await map.fetch(2);
        expect(key2Loads, 1);

        failKey1 = true;
        await expectLater(map.invalidateAll(), throwsStateError);
        expect(key2Loads, 2);

        e1.removeListener(noop);
        e2.removeListener(noop);
        await map.close();
        await scope.dispose();
      },
    );

    test(
      'LevitTaskEngine emits group-tagged events and invokes onEvent on reject, drop, queue-full, and isolates throwing onStart',
      () async {
        final engine = LevitTaskEngine(maxConcurrent: 1, maxPending: 1);
        final gate = Completer<void>();
        final group = LevitTaskGroup(engine: engine, name: 'grp-1');
        final subGroup = LevitTaskGroup(
          engine: engine,
          parent: group,
          name: 'grp-2',
        );

        final running = subGroup.schedule<int>(
          (_) async {
            await gate.future;
            return 1;
          },
          id: 'work',
        );

        final rejectEvents = <LevitTaskEvent>[];
        expect(
          () => engine.schedule<int>(
            (_) async => 2,
            id: 'work',
            group: subGroup,
            conflictPolicy: LevitTaskConflictPolicy.reject,
            onEvent: rejectEvents.add,
          ),
          throwsA(isA<LevitTaskConflictException>()),
        );
        expect(rejectEvents, hasLength(1));
        expect(rejectEvents.single.type, LevitTaskEventType.rejected);
        expect(rejectEvents.single.groupId, subGroup.id);
        expect(rejectEvents.single.parentGroupId, group.id);

        final dropEvents = <LevitTaskEvent>[];
        final dropped = engine.submit<int>(
          (_) async => 3,
          id: 'work',
          group: subGroup,
          conflictPolicy: LevitTaskConflictPolicy.drop,
          onEvent: dropEvents.add,
        );
        await expectLater(
            dropped.result, throwsA(isA<LevitTaskDroppedException>()));
        expect(dropEvents, hasLength(1));
        expect(dropEvents.single.outcome, LevitTaskOutcome.dropped);
        expect(dropEvents.single.groupId, subGroup.id);

        // Fill the single pending queue slot.
        final queued = engine.schedule<int>(
          (_) async => 4,
          id: 'other',
          onStart: () => throw StateError('observer boom'),
        );

        // General queue-full emits rejected event before throwing.
        final fullEvents = <LevitTaskEvent>[];
        expect(
          () => engine.schedule<int>(
            (_) async => 5,
            id: 'third',
            group: subGroup,
            onEvent: fullEvents.add,
          ),
          throwsA(isA<LevitTaskQueueFullException>()),
        );
        expect(fullEvents, hasLength(1));
        expect(fullEvents.single.type, LevitTaskEventType.rejected);

        // Restart queue-full (when running task cannot free a queued slot) also emits rejected.
        final restartFullEvents = <LevitTaskEvent>[];
        expect(
          () => engine.schedule<int>(
            (_) async => 6,
            id: 'work',
            group: subGroup,
            conflictPolicy: LevitTaskConflictPolicy.restart,
            onEvent: restartFullEvents.add,
          ),
          throwsA(isA<LevitTaskQueueFullException>()),
        );
        expect(restartFullEvents, hasLength(1));
        expect(restartFullEvents.single.type, LevitTaskEventType.rejected);

        gate.complete();
        expect(await running, 1);
        // Throwing onStart observer does not fail or strand the queued task.
        expect(await queued, 4);
        await engine.dispose();
      },
    );

    test(
      'LevitTasksMixin rejects first lazy taskEngine access while controller is closing',
      () async {
        final scope = LevitScope.root('closing_tasks_mixin');
        final controller = scope.put(_LazyClosingTasksController.new);
        controller.requestCancel();
        expect(() => controller.taskEngine, throwsStateError);
        await scope.dispose();
      },
    );
  });

  group('task shutdown contract', () {
    test(
        'a timer left behind in a task isolate delays neither result nor close',
        () async {
      const limit = Duration(seconds: 5);
      final engine = LevitTaskEngine(maxConcurrent: 2);
      expect(
          await engine.scheduleIsolate(_leavesTimerRunning, 2).timeout(limit),
          4);
      await expectLater(
        engine.scheduleIsolate(_leavesTimerRunning, -1).timeout(limit),
        throwsA(isNot(isA<TimeoutException>())),
      );
      await engine.dispose().timeout(limit);
    });

    test(
      'disposal waits for the body before releasing later-owned resources',
      () async {
        final scope = LevitScope.root();
        final owner = scope.put(Owner.new);
        final state = owner.own(0.lx);
        final started = Completer<void>();
        final release = Completer<void>();
        final result = owner.runTask((task) async {
          started.complete();
          await release
              .future; // Deliberately ignores cancellation until released.
          expect(state.isDisposed, isFalse);
          state.value = 1;
          return 42;
        });
        await started.future;
        var closed = false;
        final cleanup = scope.dispose();
        cleanup.then((_) => closed = true);
        await Future<void>.value();
        expect(owner.isClosing, isTrue);
        expect(closed, isFalse);
        expect(state.isDisposed, isFalse);
        expect(() => owner.runTask((_) => 1), throwsStateError);
        release.complete();
        await expectLater(result, throwsA(isA<LevitTaskCancelledException>()));
        await cleanup;
        expect(state.isDisposed, isTrue);
        expect(owner.isDisposed, isTrue);
      },
    );

    for (final create in <LevitController Function()>[
      TimeFirstOwner.new,
      TasksFirstOwner.new,
      LoopFirstOwner.new,
      TasksBeforeLoopOwner.new,
    ]) {
      test(
        'task draining composes with other resource mixins: $create',
        () async {
          final controller = create();
          final service = controller is LevitLoopMixin
              ? controller.loopEngine.registerService('probe', ProbeService())
              : null;
          final timeOwner = controller is LevitTimeMixin ? controller : null;
          final countdown = timeOwner?.startCountdown(
            duration: const Duration(hours: 1),
          );
          final engine = controller is LevitReactiveTasksMixin
              ? controller.taskEngine
              : (controller as LevitTasksMixin).taskEngine;
          final release = Completer<void>();
          final started = Completer<void>();
          final result = engine.schedule((_) async {
            started.complete();
            await release.future;
            if (countdown != null) {
              expect(countdown.remaining.isDisposed, isFalse);
            }
            if (service != null) expect(service.stopped, isFalse);
          });
          await started.future;
          final closing = controller.onClose();
          release.complete();
          await closing;
          await expectLater(
              result, throwsA(isA<LevitTaskCancelledException>()));
          if (countdown != null) expect(countdown.remaining.isDisposed, isTrue);
          if (service != null) expect(service.stopped, isTrue);
        },
      );
    }

    test(
      'plain mixin drains and repeated engine disposal shares completion',
      () async {
        final scope = LevitScope.root();
        final owner = scope.put(PlainOwner.new);
        final engine = owner.taskEngine;
        final started = Completer<void>();
        final result = engine.schedule((task) async {
          started.complete();
          await task.cancelled;
          return 1;
        });
        await started.future;
        final first = engine.dispose();
        expect(identical(first, engine.dispose()), isTrue);
        expect(() => engine.schedule((_) => 2), throwsStateError);
        await first;
        await expectLater(result, throwsA(isA<LevitTaskCancelledException>()));
        await scope.dispose();
      },
    );

    test('queued work is cancelled without executing', () async {
      final engine = LevitTaskEngine(maxConcurrent: 1);
      final started = Completer<void>();
      final running = engine.schedule((task) async {
        started.complete();
        await task.cancelled;
      });
      await started.future;
      var queuedRan = false;
      final queued = engine.schedule((_) => queuedRan = true);
      await engine.dispose();
      await expectLater(running, throwsA(isA<LevitTaskCancelledException>()));
      await expectLater(queued, throwsA(isA<LevitTaskCancelledException>()));
      expect(queuedRan, isFalse);
    });

    test('retry waiting is interrupted without waiting for its timer',
        () async {
      final retry = Completer<void>();
      final engine = LevitTaskEngine(
        maxConcurrent: 1,
        onTaskEvent: (event) {
          if (event.type == LevitTaskEventType.retryScheduled) retry.complete();
        },
      );
      var attempts = 0;
      final result = engine.schedule(
        (_) {
          attempts++;
          throw StateError('retry');
        },
        retryPolicy: LevitRetryPolicy(
          shouldRetry: (error, stack) => true,
          maxRetries: 1,
          initialDelay: const Duration(hours: 1),
          maxDelay: const Duration(hours: 1),
          jitter: 0,
        ),
      );
      await retry.future;
      await engine.dispose();
      await expectLater(result, throwsA(isA<LevitTaskCancelledException>()));
      expect(attempts, 1);
    });

    test('isolate cancellation drains its runner and port cleanup', () async {
      final progress = Completer<void>();
      final engine = LevitTaskEngine(
        maxConcurrent: 1,
        onTaskEvent: (event) {
          if (event.type == LevitTaskEventType.progress) progress.complete();
        },
      );
      final result = engine.scheduleIsolate(cancellableIsolate, 42);
      await progress.future;
      await engine.dispose();
      await expectLater(result, throwsA(isA<LevitTaskCancelledException>()));
    });

    test('task failure remains on its result, not the disposal future',
        () async {
      final engine = LevitTaskEngine(maxConcurrent: 1);
      await expectLater(
        engine.schedule((_) => throw StateError('task')),
        throwsStateError,
      );
      await engine.dispose();
    });
  });
}
