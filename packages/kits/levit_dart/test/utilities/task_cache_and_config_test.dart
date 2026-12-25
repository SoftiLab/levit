import 'dart:async';
import 'dart:mirrors';

import 'package:levit_dart/levit_dart.dart';
import 'package:levit_dart/tasks.dart';
import 'package:test/test.dart';

class MockCacheProvider extends LevitTaskCacheProvider {
  final Map<String, Map<String, dynamic>> storage = {};
  int readCount = 0;
  int writeCount = 0;

  @override
  Future<void> write(String key, Map<String, dynamic> data) async {
    writeCount++;
    storage[key] = data;
  }

  @override
  Future<Map<String, dynamic>?> read(String key) async {
    readCount++;
    return storage[key];
  }

  @override
  Future<void> delete(String key) async {
    storage.remove(key);
  }
}

class CustomCacheController extends LevitController with LevitTasksMixin {
  final MockCacheProvider mockCache = MockCacheProvider();

  @override
  LevitTaskCacheProvider? get taskCacheProvider => mockCache;
}

class CustomReactiveCacheController extends LevitController
    with LevitReactiveTasksMixin {
  final MockCacheProvider mockCache = MockCacheProvider();

  @override
  LevitTaskCacheProvider? get taskCacheProvider => mockCache;
}

class CacheController extends LevitController with LevitTasksMixin {
  int callCount = 0;

  Future<int> fetchData() async {
    callCount++;
    return 42;
  }
}

class ReactiveCacheController extends LevitController
    with LevitReactiveTasksMixin {
  int callCount = 0;

  Future<int> fetchData() async {
    callCount++;
    return 42;
  }
}

class MockCache extends LevitTaskCacheProvider {
  final Map<String, Map<String, dynamic>> storage = {};
  @override
  Future<void> write(String key, Map<String, dynamic> data) async =>
      storage[key] = data;
  @override
  Future<Map<String, dynamic>?> read(String key) async => storage[key];
  @override
  Future<void> delete(String key) async => storage.remove(key);
}

class TestTaskController extends LevitController with LevitReactiveTasksMixin {
  @override
  Duration? get autoCleanupDelay => const Duration(milliseconds: 50);
}

void main() {
  group('cache provider override', () {
    test('LevitTasksMixin uses overridden taskCacheProvider', () async {
      final controller = CustomCacheController();
      controller.onInit();

      final policy = LevitTaskCachePolicy<int>(
        ttl: const Duration(minutes: 5),
        toJson: (v) => {'val': v},
        fromJson: (j) => j['val'] as int,
      );

      // Initial run
      await controller.taskEngine.schedule(
        (_) async => 100,
        id: 'key1',
        cachePolicy: policy,
      );
      expect(controller.mockCache.writeCount, 1);

      // Second run should hit the mock cache
      final result = await controller.taskEngine.schedule(
        (_) async => 200,
        id: 'key1',
        cachePolicy: policy,
      );
      expect(result, 100);
      expect(controller.mockCache.readCount, 2);

      await controller.onClose();
    });

    test('LevitReactiveTasksMixin uses overridden taskCacheProvider', () async {
      final controller = CustomReactiveCacheController();
      controller.onInit();

      final policy = LevitTaskCachePolicy<int>(
        ttl: const Duration(minutes: 5),
        toJson: (v) => {'val': v},
        fromJson: (j) => j['val'] as int,
      );

      // Initial run
      await controller.runTask((_) async => 300,
          id: 'key2', cachePolicy: policy);
      expect(controller.mockCache.writeCount, 1);

      // Second run should hit the mock cache
      final result = await controller.runTask(
        (_) async => 400,
        id: 'key2',
        cachePolicy: policy,
      );
      expect(result, 300);
      expect(controller.mockCache.readCount, 2);

      await controller.onClose();
    });
  });

  group('task cache', () {
    group('Task Caching - LevitTasksMixin', () {
      test('returns cached result on second call', () async {
        final controller = CacheController();
        controller.onInit();

        final policy = LevitTaskCachePolicy<int>(
          ttl: const Duration(minutes: 5),
          toJson: (v) => {'val': v},
          fromJson: (j) => j['val'] as int,
        );

        // First call - execution
        final r1 = await controller.taskEngine.schedule(
          (_) => controller.fetchData(),
          id: 'task1',
          cachePolicy: policy,
        );

        expect(r1, 42);
        expect(controller.callCount, 1);

        // Second call - cache hit
        final r2 = await controller.taskEngine.schedule(
          (_) => controller.fetchData(),
          id: 'task1',
          cachePolicy: policy,
        );

        expect(r2, 42);
        expect(
            controller.callCount, 1); // Should NOT have called fetchData again

        await controller.onClose();
      });

      test('re-executes after TTL expiry', () async {
        final controller = CacheController();
        controller.onInit();

        final policy = LevitTaskCachePolicy<int>(
          ttl: const Duration(milliseconds: 10),
          toJson: (v) => {'val': v},
          fromJson: (j) => j['val'] as int,
        );

        await controller.taskEngine.schedule(
          (_) => controller.fetchData(),
          id: 'task_ttl',
          cachePolicy: policy,
        );
        expect(controller.callCount, 1);

        await Future.delayed(const Duration(milliseconds: 20));

        await controller.taskEngine.schedule(
          (_) => controller.fetchData(),
          id: 'task_ttl',
          cachePolicy: policy,
        );
        expect(controller.callCount, 2); // Should have re-executed

        await controller.onClose();
      });
    });

    group('Task Caching - LevitReactiveTasksMixin', () {
      test('updates reactive state on cache hit', () async {
        final controller = ReactiveCacheController();
        controller.onInit();

        final policy = LevitTaskCachePolicy<int>(
          ttl: const Duration(minutes: 5),
          toJson: (v) => {'val': v},
          fromJson: (j) => j['val'] as int,
        );

        // Fill cache
        await controller.runTask(
          (_) => controller.fetchData(),
          id: 'shared_key',
          cachePolicy: policy,
        );

        // Verify reactive state is success
        expect(controller.tasks['shared_key']?.status, isA<LxSuccess<int>>());
        expect(controller.callCount, 1);

        // Clear local state but keep cache (since it's static/shared in this test instance)
        controller.tasks.clear();

        // Trigger cache hit
        final result = await controller.runTask(
          (_) async =>
              999, // Different task content, but same ID/Key should hit cache
          id: 'shared_key',
          cachePolicy: policy,
        );

        expect(result, 42); // Should be the CACHED 42, not 999
        expect(controller.callCount, 1); // fetchData not called again

        // Verify reactive state was updated to success despite cache hit
        expect(controller.tasks['shared_key']?.status, isA<LxSuccess<int>>());
        expect((controller.tasks['shared_key']?.status as LxSuccess).value, 42);

        await controller.onClose();
      });
    });

    group('Task Caching - Deserialization Error', () {
      test(
        'treats deserialization failure as cache miss and deletes entry',
        () async {
          final controller = CacheController();
          controller.onInit();

          final policy = LevitTaskCachePolicy<int>(
            ttl: const Duration(minutes: 5),
            toJson: (v) => {'val': v},
            fromJson: (j) => throw FormatException('Bad data'),
          );

          // First call sets cache
          await controller.taskEngine.schedule(
            (_) => controller.fetchData(),
            id: 'task_fail',
            cachePolicy: policy,
          );

          // Second call fails to deserialize
          final result = await controller.taskEngine.schedule(
            (_) => controller.fetchData(),
            id: 'task_fail',
            cachePolicy: policy,
          );

          expect(result, 42);
          expect(controller.callCount, 2); // Should have re-called fetchData

          await controller.onClose();
        },
      );
    });
  });

  group('task engine config', () {
    group('LevitTaskEngine.config', () {
      late LevitTaskEngine engine;

      setUp(() {
        engine = LevitTaskEngine(maxConcurrent: 1);
      });

      test('updates maxConcurrent and processes queue', () async {
        final c1 = Completer<void>();
        final c2 = Completer<void>();
        final c3 = Completer<void>();

        int runningCount = 0;

        Future<void> task(Completer<void> c) async {
          runningCount++;
          await c.future;
          runningCount--;
        }

        engine.schedule((_) => task(c1));
        engine.schedule((_) => task(c2));
        engine.schedule((_) => task(c3));

        await Future.delayed(Duration.zero);
        expect(runningCount, 1, reason: 'Only 1 task should run initially');

        engine.config(maxConcurrent: 2);
        await Future.delayed(Duration.zero);
        expect(
          runningCount,
          2,
          reason: '2 tasks should run after updating maxConcurrent',
        );

        engine.config(maxConcurrent: 3);
        await Future.delayed(Duration.zero);
        expect(runningCount, 3, reason: 'All 3 tasks should run eventually');

        c1.complete();
        c2.complete();
        c3.complete();
      });

      test('updates onTaskError', () async {
        Object? lastError;
        engine.config(onTaskError: (e, s) => lastError = e);

        try {
          await engine.schedule((_) => throw 'error1');
        } catch (_) {}
        expect(lastError, 'error1');

        engine.config(onTaskError: (e, s) => lastError = 'new_$e');
        try {
          await engine.schedule((_) => throw 'error2');
        } catch (_) {}
        expect(lastError, 'new_error2');
      });

      test('accepts null onTaskError to clear handler', () async {
        Object? lastError;
        engine.config(onTaskError: (e, s) => lastError = e);

        try {
          await engine.schedule((_) => throw 'error_before_clear');
        } catch (_) {}
        expect(lastError, 'error_before_clear');

        lastError = null;
        engine.config(onTaskError: null);

        try {
          await engine.schedule((_) => throw 'error_after_clear');
        } catch (_) {}
        expect(lastError, isNull);
      });

      test('updates cacheProvider', () async {
        final cache1 = MockCache();
        final cache2 = MockCache();

        final policy = LevitTaskCachePolicy<int>(
          ttl: const Duration(minutes: 1),
          toJson: (v) => {'v': v},
          fromJson: (j) => j['v'] as int,
        );

        engine.config(cacheProvider: cache1);
        await engine.schedule((_) => 42, id: 't1', cachePolicy: policy);
        expect(cache1.storage.containsKey('t1'), isTrue);
        expect(cache2.storage.containsKey('t1'), isFalse);

        engine.config(cacheProvider: cache2);
        await engine.schedule((_) => 99, id: 't2', cachePolicy: policy);
        expect(cache2.storage.containsKey('t2'), isTrue);
      });

      test('unset error handlers accept errors without throwing', () {
        final classMirror = reflectClass(LevitTaskEngine);
        final lib = classMirror.owner as LibraryMirror;
        final symbol = MirrorSystem.getSymbol('_onTaskErrorUnset', lib);

        expect(
          () => classMirror.invoke(symbol, [
            StateError('noop'),
            StackTrace.current,
          ]),
          returnsNormally,
        );
      });

      test('unset event handlers accept task events without throwing', () {
        final classMirror = reflectClass(LevitTaskEngine);
        final lib = classMirror.owner as LibraryMirror;
        final symbol = MirrorSystem.getSymbol('_onTaskEventUnset', lib);

        expect(
          () => classMirror.invoke(symbol, [
            LevitTaskEvent(
              type: LevitTaskEventType.started,
              taskId: 'noop',
              priority: LevitTaskPriority.normal,
              maxRetries: 0,
            ),
          ]),
          returnsNormally,
        );
      });
    });
  });

  group('task engine queue', () {
    test('queued tasks respect priority order with maxConcurrent=1', () async {
      final engine = LevitTaskEngine(maxConcurrent: 1);
      final order = <String>[];
      final blocker = Completer<void>();

      final f1 = engine.schedule((_) async {
        await blocker.future;
        order.add('first');
      }, priority: LevitTaskPriority.normal);

      final f2 = engine.schedule((_) async {
        order.add('high');
      }, priority: LevitTaskPriority.high);

      final f3 = engine.schedule((_) async {
        order.add('low');
      }, priority: LevitTaskPriority.low);

      blocker.complete();

      await Future.wait([f1, f2, f3]);

      expect(order, ['first', 'high', 'low']);
    });

    test('cancel() resolves queued future and triggers onCancel', () async {
      final engine = LevitTaskEngine(maxConcurrent: 1);
      final blocker = Completer<void>();

      final activeFuture = engine.schedule((_) async {
        await blocker.future;
        return 'active';
      }, id: 'active');

      var cancelled = false;
      final queuedFuture = engine.schedule(
        (_) async => 'queued',
        id: 'queued',
        onCancel: () => cancelled = true,
      );

      await Future<void>.delayed(Duration.zero);
      engine.cancel('queued');

      await expectLater(
        queuedFuture,
        throwsA(isA<LevitTaskCancelledException>()),
      );
      expect(cancelled, isTrue);

      blocker.complete();
      expect(await activeFuture, isNotNull);
    });

    test('cancelAll() resolves queued futures and triggers onCancel', () async {
      final engine = LevitTaskEngine(maxConcurrent: 1);
      final blocker = Completer<void>();
      final cancels = <String>[];

      final activeFuture = engine.schedule((_) async {
        await blocker.future;
        return 'active';
      }, id: 'active');

      final queued1 = engine.schedule(
        (_) async => 'q1',
        id: 'q1',
        onCancel: () => cancels.add('q1'),
      );
      final queued2 = engine.schedule(
        (_) async => 'q2',
        id: 'q2',
        onCancel: () => cancels.add('q2'),
      );

      await Future<void>.delayed(Duration.zero);
      engine.cancelAll();

      await expectLater(queued1, throwsA(isA<LevitTaskCancelledException>()));
      await expectLater(queued2, throwsA(isA<LevitTaskCancelledException>()));
      expect(cancels, containsAll(<String>['q1', 'q2']));

      blocker.complete();
      await expectLater(
        activeFuture,
        throwsA(isA<LevitTaskCancelledException>()),
      );
    });
  });

  group('tasks cleanup', () {
    test('Auto-cleanup removes tasks after delay', () async {
      final controller = TestTaskController();
      controller.onInit();

      // Run a task
      await controller.runTask((_) async => 'success', id: 'task1');

      // Immediately after, it should exist and be success
      expect(controller.tasks.containsKey('task1'), isTrue);
      expect(controller.tasks['task1']?.status, isA<LxSuccess>());

      // Wait for cleanup delay (50ms) + buffer
      await Future.delayed(const Duration(milliseconds: 100));

      // Should be gone
      expect(controller.tasks.containsKey('task1'), isFalse);

      await controller.onClose();
    });
  });
}
