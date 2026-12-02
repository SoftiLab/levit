import 'dart:async';

import 'package:levit_dart/levit_dart.dart';
import 'package:levit_dart/tasks.dart';
import 'package:levit_dart/utilities.dart';
import 'package:test/test.dart';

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

void main() {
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
      controller.debounce('d', const Duration(milliseconds: 1), () => calls++);
      controller.throttle('t2', const Duration(milliseconds: 1), () => calls++);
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
}

class _LazyClosingTasksController extends LevitController
    with LevitTasksMixin {}
