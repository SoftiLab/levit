import 'dart:async';

import 'package:levit_dart/levit_dart.dart';
import 'package:test/test.dart';
import 'package:levit_dart/tasks.dart';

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

void main() {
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
        engine.schedule<void>((_) => throw StateError('configured'), id: 'err'),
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

      final task = controller.runTask((_) => completer.future, id: 'cancel_me');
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
}
