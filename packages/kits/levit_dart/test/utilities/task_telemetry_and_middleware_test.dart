import 'dart:async';

import 'package:levit_dart/levit_dart.dart';
import 'package:levit_dart/tasks.dart';
import 'package:test/test.dart';

class TestController extends LevitController {
  bool isClosedCalled = false;
  late final value = own(0.lx);

  @override
  Future<void> onClose() async {
    isClosedCalled = true;
    await super.onClose();
  }
}

// Test custom disposable to verify LevitAutoDispose integration
class TestDisposable implements LevitDisposable {
  bool isDisposed = false;

  @override
  void dispose() {
    isDisposed = true;
  }
}

class _RecordingTaskMiddleware extends LevitTaskMiddleware {
  final events = <LevitTaskEvent>[];
  void Function()? onEvent;

  @override
  void onTaskEvent(LevitTaskEvent event) {
    events.add(event);
    onEvent?.call();
  }
}

class _ThrowingTaskMiddleware extends LevitTaskMiddleware {
  @override
  void onTaskEvent(LevitTaskEvent event) => throw StateError('observer');
}

String _process(String input, LevitIsolateTaskContext ctx) => 'private result';

void main() {
  group('levit state engine', () {
    test('LevitStore should own LevitTaskEngine', () async {
      final tasksState = LevitStore((ref) {
        final engine = ref.own(LevitTaskEngine(maxConcurrent: 2));
        return engine;
      });

      final scope = LevitScope.root('task_scope');
      final engine = tasksState.findIn(scope);

      // Run a task to make sure it works
      final result = await engine.schedule(
        (_) async => 'success',
        id: 'task1',
        priority: LevitTaskPriority.normal,
        retryPolicy: LevitRetryPolicy(
          shouldRetry: (error, stack) => true,
          maxRetries: 0,
          initialDelay: const Duration(milliseconds: 500),
          maxDelay: const Duration(seconds: 30),
          jitter: 0,
        ),
        onError: (e, s) {},
      );

      expect(result, equals('success'));

      // Dispose scope
      await scope.dispose();
    });

    test('LevitStore should own LevitController', () async {
      late TestController capturedController;

      final controllerState = LevitStore((ref) {
        final controller = ref.own(TestController());
        capturedController = controller;
        // Initialize manually since it's not being put in scope as a controller
        controller.onInit();
        return controller;
      });

      final scope = LevitScope.root('controller_scope');
      final controller = controllerState.findIn(scope);

      expect(controller, isA<TestController>());
      expect(controller.isClosedCalled, isFalse);
      expect(controller.value.value, equals(0));

      // Dispose scope which disposes state which disposes controller
      await scope.dispose();

      expect(capturedController.isClosedCalled, isTrue);
    });

    test('LevitStore should own custom LevitAutoDispose object', () async {
      late TestDisposable capturedDisposable;

      final disposableState = LevitStore((ref) {
        final disposable = ref.own(TestDisposable());
        capturedDisposable = disposable;
        return disposable;
      });

      final scope = LevitScope.root('disposable_scope');
      disposableState.findIn(scope);

      expect(capturedDisposable.isDisposed, isFalse);

      // Dispose scope
      await scope.dispose();

      expect(capturedDisposable.isDisposed, isTrue);
    });
  });

  group('task engine instrumentation', () {
    group('LevitTaskEngine instrumentation', () {
      test('emits queued/started/finished lifecycle events', () async {
        final events = <LevitTaskEvent>[];
        final engine =
            LevitTaskEngine(maxConcurrent: 1, onTaskEvent: events.add);
        final blocker = Completer<void>();

        final first = engine.schedule(
          (_) async {
            await blocker.future;
            return 'first';
          },
          id: 'first',
          priority: LevitTaskPriority.normal,
        );

        final second = engine.schedule(
          (_) async => 'second',
          id: 'second',
          priority: LevitTaskPriority.high,
        );

        await Future<void>.delayed(Duration.zero);
        blocker.complete();
        await Future.wait([first, second]);

        final secondQueuedIndex = events.indexWhere(
          (event) =>
              event.taskId == 'second' &&
              event.type == LevitTaskEventType.queued,
        );
        final secondStartedIndex = events.indexWhere(
          (event) =>
              event.taskId == 'second' &&
              event.type == LevitTaskEventType.started,
        );
        final secondFinishedIndex = events.indexWhere(
          (event) =>
              event.taskId == 'second' &&
              event.type == LevitTaskEventType.finished,
        );

        expect(secondQueuedIndex, greaterThanOrEqualTo(0));
        expect(secondStartedIndex, greaterThan(secondQueuedIndex));
        expect(secondFinishedIndex, greaterThan(secondStartedIndex));
      });

      test('emits retryScheduled with attempt and delay metadata', () async {
        final events = <LevitTaskEvent>[];
        final engine =
            LevitTaskEngine(maxConcurrent: 1, onTaskEvent: events.add);
        var count = 0;

        final result = await engine.schedule<String>(
          (_) {
            count++;
            if (count == 1) throw StateError('fail first');
            return 'ok';
          },
          id: 'retry_task',
          retryPolicy: LevitRetryPolicy(
            shouldRetry: (error, stack) => true,
            maxRetries: 1,
            initialDelay: const Duration(milliseconds: 1),
            maxDelay: const Duration(milliseconds: 1),
            jitter: 0,
          ),
        );

        expect(result, 'ok');
        final retryEvent = events.singleWhere(
          (event) => event.type == LevitTaskEventType.retryScheduled,
        );
        expect(retryEvent.taskId, 'retry_task');
        expect(retryEvent.attempt, 2);
        expect(retryEvent.retryIn, const Duration(milliseconds: 1));
        expect(retryEvent.error, isA<StateError>());
      });

      test('emits skipped(cacheHit) when result is served from cache',
          () async {
        final events = <LevitTaskEvent>[];
        final engine =
            LevitTaskEngine(maxConcurrent: 1, onTaskEvent: events.add);
        final policy = LevitTaskCachePolicy<int>(
          ttl: const Duration(minutes: 1),
          toJson: (value) => {'value': value},
          fromJson: (json) => json['value'] as int,
        );

        await engine.schedule<int>(
          (_) => 10,
          id: 'cached_task',
          cachePolicy: policy,
        );

        final second = await engine.schedule<int>(
          (_) => 999,
          id: 'cached_task',
          cachePolicy: policy,
        );

        expect(second, 10);
        expect(
          events.any(
            (event) =>
                event.taskId == 'cached_task' &&
                event.type == LevitTaskEventType.skipped &&
                event.skipReason == LevitTaskSkipReason.cacheHit,
          ),
          isTrue,
        );
      });

      test(
        'emits skipped(cancelledWhileQueued) for queued cancellations',
        () async {
          final events = <LevitTaskEvent>[];
          final engine = LevitTaskEngine(
            maxConcurrent: 1,
            onTaskEvent: events.add,
          );
          final blocker = Completer<void>();

          final active = engine.schedule((_) async {
            await blocker.future;
            return 'active';
          }, id: 'active_task');
          final queued = engine.schedule(
            (_) async => 'queued',
            id: 'queued_task',
          );

          await Future<void>.delayed(Duration.zero);
          engine.cancel('queued_task');
          await expectLater(
              queued, throwsA(isA<LevitTaskCancelledException>()));

          blocker.complete();
          await active;

          expect(
            events.any(
              (event) =>
                  event.taskId == 'queued_task' &&
                  event.type == LevitTaskEventType.skipped &&
                  event.skipReason == LevitTaskSkipReason.cancelledWhileQueued,
            ),
            isTrue,
          );
        },
      );

      test(
        'emits skipped(cancelledBeforeStart) when onStart cancels the task',
        () async {
          final events = <LevitTaskEvent>[];
          late final LevitTaskEngine engine;
          engine = LevitTaskEngine(maxConcurrent: 1, onTaskEvent: events.add);
          var cancelled = false;

          final task = engine.schedule<String>(
            (_) async => 'should-not-run',
            id: 'cancelled_before_start',
            onStart: () => engine.cancel('cancelled_before_start'),
            onCancel: () => cancelled = true,
          );

          await expectLater(task, throwsA(isA<LevitTaskCancelledException>()));
          expect(cancelled, isTrue);
          expect(
            events.any(
              (event) =>
                  event.taskId == 'cancelled_before_start' &&
                  event.type == LevitTaskEventType.skipped &&
                  event.skipReason == LevitTaskSkipReason.cancelledBeforeStart,
            ),
            isTrue,
          );
        },
      );

      test('emits skipped(cancelledAfterRun) for active cancellation',
          () async {
        final events = <LevitTaskEvent>[];
        final engine =
            LevitTaskEngine(maxConcurrent: 1, onTaskEvent: events.add);
        final blocker = Completer<void>();
        var cancelled = false;

        final active = engine.schedule<String>(
          (_) async {
            await blocker.future;
            return 'done';
          },
          id: 'cancelled_active_task',
          onCancel: () => cancelled = true,
        );

        await Future<void>.delayed(Duration.zero);
        engine.cancel('cancelled_active_task');
        blocker.complete();

        await expectLater(active, throwsA(isA<LevitTaskCancelledException>()));
        expect(cancelled, isTrue);
        expect(
          events.any(
            (event) =>
                event.taskId == 'cancelled_active_task' &&
                event.type == LevitTaskEventType.skipped &&
                event.skipReason == LevitTaskSkipReason.cancelledAfterRun,
          ),
          isTrue,
        );
      });

      test(
        'emits skipped(cancelledAfterRun) when cancelled task fails',
        () async {
          final events = <LevitTaskEvent>[];
          late final LevitTaskEngine engine;
          engine = LevitTaskEngine(maxConcurrent: 1, onTaskEvent: events.add);
          var cancelled = false;

          final task = engine.schedule<String>(
            (_) {
              engine.cancel('cancelled_failed_task');
              throw StateError('cancelled failure');
            },
            id: 'cancelled_failed_task',
            onCancel: () => cancelled = true,
          );

          await expectLater(task, throwsA(isA<LevitTaskCancelledException>()));
          expect(cancelled, isTrue);
          expect(
            events.any(
              (event) =>
                  event.taskId == 'cancelled_failed_task' &&
                  event.type == LevitTaskEventType.skipped &&
                  event.skipReason == LevitTaskSkipReason.cancelledAfterRun &&
                  event.error is StateError,
            ),
            isTrue,
          );
        },
      );
    });
  });

  group('task middleware tracker', () {
    test('middleware replacement takes effect on the next task event',
        () async {
      final first = _RecordingTaskMiddleware();
      final replaced = _RecordingTaskMiddleware();
      final replacement = _RecordingTaskMiddleware();
      final token = Object();
      first.onEvent = () => LevitTaskMiddleware.add(replacement, token: token);
      LevitTaskMiddleware.add(first);
      LevitTaskMiddleware.add(replaced, token: token);
      addTearDown(() {
        LevitTaskMiddleware.remove(first);
        LevitTaskMiddleware.removeByToken(token);
      });
      final engine = LevitTaskEngine(maxConcurrent: 1);
      addTearDown(engine.dispose);
      await engine.schedule((_) => 1);
      expect(replaced.events.single, same(first.events.first));
      expect(replacement.events, first.events.skip(1).toList());
    });

    test('terminal history preserves active entries and insertion order', () {
      for (final limit in [0, 2]) {
        final tracker = LevitTaskTracker(maxHistory: limit);
        addTearDown(tracker.dispose);
        void emit(String id, LevitTaskEventType type) =>
            tracker.onTaskEvent(LevitTaskEvent(taskId: id, type: type));
        emit('active', LevitTaskEventType.started);
        emit('slow', LevitTaskEventType.queued);
        emit('fast', LevitTaskEventType.finished);
        emit('error', LevitTaskEventType.failed);
        emit('active', LevitTaskEventType.progress);
        emit('slow', LevitTaskEventType.finished);
        expect(tracker.executions.keys, [
          'active',
          if (limit > 0) ...['fast', 'error']
        ]);
      }
    });

    test('task history and blocking follow edits through the reactive map', () {
      final tracker = LevitTaskTracker(maxHistory: 1);
      addTearDown(tracker.dispose);
      final tasks = tracker.executions;
      final flag = tracker.hasBlockingTasks;
      final changes = <bool>[];
      flag.addListener(() => changes.add(flag.value));
      LevitTaskExecutionSummary summary(String id, {bool active = false}) =>
          LevitTaskExecutionSummary.fromEvent(LevitTaskEvent(
            taskId: id,
            metadata: const LevitTaskMeta(blocksUserInteraction: true),
            type: active
                ? LevitTaskEventType.started
                : LevitTaskEventType.finished,
          ));
      tasks['a'] = summary('a', active: true);
      tasks['b'] = summary('b', active: true);
      tasks.remove('a');
      expect(flag.value, isTrue);
      tasks['b'] = summary('b');
      expect(flag.value, isFalse);
      tasks['b'] = summary('b', active: true);
      expect(flag.value, isTrue);
      tasks.clear();
      expect(changes, [true, true, true, false, true, false]);
      tasks.addAll({'old': summary('old'), 'late': summary('late')});
      tracker.onTaskEvent(LevitTaskEvent(
        taskId: 'last',
        type: LevitTaskEventType.finished,
      ));
      expect(tasks.keys, ['last']);
      expect(tasks.value.remove('missing'), isNull);
    });

    test('progress preserves prior summaries and updates blocking metadata',
        () {
      final tracker = LevitTaskTracker();
      addTearDown(tracker.dispose);
      void progress(double value, LevitTaskMeta metadata) {
        tracker.onTaskEvent(LevitTaskEvent(
          taskId: 'upload',
          type: LevitTaskEventType.progress,
          metadata: metadata,
          progress: value,
        ));
      }

      const blocking = LevitTaskMeta(blocksUserInteraction: true);
      progress(0.1, blocking);
      final first = tracker.executions['upload'];
      final observed = <(bool, double)>[];
      final busy = tracker.hasBlockingTasks;
      busy.addListener(() {
        observed.add((busy.value, tracker.executions['upload']!.progress));
      });
      progress(0.5, blocking);
      expect(first?.progress, 0.1);
      expect(tracker.executions['upload']?.progress, 0.5);
      expect(tracker.hasBlockingTasks.value, isTrue);
      progress(0.9, LevitTaskMeta.none);
      expect(tracker.hasBlockingTasks.value, isFalse);
      expect(observed, [(true, 0.5), (false, 0.9)]);
    });

    test('summary updates retain identity and timing but clear stale failures',
        () {
      final started = DateTime.utc(2026);
      final summary = LevitTaskExecutionSummary.fromEvent(LevitTaskEvent(
        type: LevitTaskEventType.retryScheduled,
        taskId: 'upload',
        executionId: 'run-1',
        startedAt: started,
        queueDuration: const Duration(seconds: 1),
        progress: 0.4,
        error: StateError('retry'),
        stackTrace: StackTrace.current,
      ));
      expect(summary.error, isA<StateError>());
      final update = summary.apply(LevitTaskEvent(
        type: LevitTaskEventType.started,
        taskId: 'other',
        attempt: 2,
        ownerPath: 'editor',
      ));
      expect([update.taskId, update.executionId], ['upload', 'run-1']);
      expect([update.attempt, update.ownerPath], [2, 'editor']);
      expect(update.startedAt, started);
      expect(update.queueDuration, const Duration(seconds: 1));
      expect(update.progress, 0.4);
      expect(update.error, isNull);
      expect(update.stackTrace, isNull);
    });

    test('reused IDs start fresh after removal, eviction and clearing', () {
      final tracker = LevitTaskTracker(maxHistory: 0);
      addTearDown(tracker.dispose);
      final tasks = tracker.executions;
      void emit(String id, LevitTaskEventType type, {double? progress}) {
        tracker.onTaskEvent(LevitTaskEvent(
          taskId: id,
          type: type,
          progress: progress,
          metadata: const LevitTaskMeta(blocksUserInteraction: true),
        ));
      }

      const id = 'upload';
      final equalId = String.fromCharCodes(id.codeUnits);
      emit(id, LevitTaskEventType.progress, progress: 0.4);
      emit('download', LevitTaskEventType.progress, progress: 0.8);
      emit(equalId, LevitTaskEventType.progress, progress: 0.6);
      expect(tasks[id]?.progress, 0.6);
      tasks.remove(equalId);
      expect(tasks[id], isNull);
      expect(tasks['download']?.progress, 0.8);
      emit(id, LevitTaskEventType.started);
      expect(tasks[id]?.progress, 0);
      emit(id, LevitTaskEventType.finished);
      expect(tasks[id], isNull);
      expect(tracker.hasBlockingTasks.value, isTrue);
      expect(tasks['download']?.progress, 0.8);
      tasks.clear();
      expect(tasks['download'], isNull);
      expect(tracker.hasBlockingTasks.value, isFalse);
      emit('download', LevitTaskEventType.started);
      expect(tasks['download']?.progress, 0);
      expect(tracker.hasBlockingTasks.value, isTrue);
    });

    test('a replacement map preserves active tasks and terminal limits', () {
      final tracker = LevitTaskTracker(maxHistory: 1);
      addTearDown(tracker.dispose);
      tracker.executions.value = {};
      void emit(String id, LevitTaskEventType type) =>
          tracker.onTaskEvent(LevitTaskEvent(
            type: type,
            taskId: id,
            metadata: const LevitTaskMeta(blocksUserInteraction: true),
          ));
      emit('old', LevitTaskEventType.finished);
      emit('active', LevitTaskEventType.started);
      emit('new', LevitTaskEventType.finished);
      expect(tracker.hasBlockingTasks.value, isTrue);
      expect(tracker.executions.keys, ['active', 'new']);
      emit('active', LevitTaskEventType.finished);
      expect(tracker.hasBlockingTasks.value, isFalse);
      expect(tracker.executions.keys, ['new']);
    });

    test('removing an instance clears its tokens and preserves others',
        () async {
      final removed = _RecordingTaskMiddleware();
      final retained = _RecordingTaskMiddleware();
      final token = Object();
      final alias = Object();
      final retainedToken = Object();
      addTearDown(() {
        LevitTaskMiddleware.remove(removed);
        LevitTaskMiddleware.remove(retained);
        LevitTaskMiddleware.removeByToken(token);
        LevitTaskMiddleware.removeByToken(alias);
        LevitTaskMiddleware.removeByToken(retainedToken);
      });
      final engine = LevitTaskEngine(maxConcurrent: 1);
      addTearDown(engine.dispose);

      LevitTaskMiddleware.add(removed, token: token);
      LevitTaskMiddleware.add(removed, token: alias);
      LevitTaskMiddleware.add(retained, token: retainedToken);
      expect(LevitTaskMiddleware.remove(removed), isTrue);
      expect(LevitTaskMiddleware.contains(removed), isFalse);
      expect(await engine.schedule((_) => 42), 42);
      expect(removed.events, isEmpty);
      expect(retained.events, isNotEmpty);

      // Old tokens must not remove a later registration of the same instance.
      LevitTaskMiddleware.add(removed);
      expect(LevitTaskMiddleware.removeByToken(token), isFalse);
      expect(LevitTaskMiddleware.removeByToken(alias), isFalse);
      expect(LevitTaskMiddleware.contains(removed), isTrue);
      expect(LevitTaskMiddleware.removeByToken(retainedToken), isTrue);
      expect(LevitTaskMiddleware.contains(retained), isFalse);
    });

    test('global middleware is tokenized and failures are isolated', () async {
      final first = _RecordingTaskMiddleware();
      final replacement = _RecordingTaskMiddleware();
      final throwing = _ThrowingTaskMiddleware();
      addTearDown(() {
        LevitTaskMiddleware.remove(first);
        LevitTaskMiddleware.remove(replacement);
        LevitTaskMiddleware.remove(throwing);
      });

      expect(LevitTaskMiddleware.add(first, token: 'monitor'), same(first));
      LevitTaskMiddleware.add(throwing);
      LevitTaskMiddleware.add(replacement, token: 'monitor');
      expect(LevitTaskMiddleware.contains(first), isFalse);
      expect(LevitTaskMiddleware.contains(replacement), isTrue);

      final result =
          await LevitTaskEngine(maxConcurrent: 1).schedule((_) => 42);
      expect(result, 42);
      expect(first.events, isEmpty);
      expect(replacement.events, isNotEmpty);
      expect(LevitTaskMiddleware.removeByToken('monitor'), isTrue);
      expect(LevitTaskMiddleware.removeByToken('monitor'), isFalse);
      expect(LevitTaskMiddleware.remove(throwing), isTrue);
      expect(LevitTaskMiddleware.remove(throwing), isFalse);
    });

    test(
      'tracker exposes reactive blocking summaries and bounded history',
      () async {
        final tracker = LevitTaskTracker(maxHistory: 1)..attach();
        addTearDown(tracker.dispose);
        final blocker = Completer<void>();
        final engine = LevitTaskEngine(maxConcurrent: 1);
        final active = engine.submit(
          (_) async {
            await blocker.future;
            return 'done';
          },
          id: 'blocking',
          metadata: const LevitTaskMeta(
            category: 'foreground',
            blocksUserInteraction: true,
          ),
        );

        expect(tracker.hasBlockingTasks.value, isTrue);
        expect(
          tracker.executions[active.executionId]?.metadata.category,
          'foreground',
        );
        blocker.complete();
        await active.result;
        expect(tracker.hasBlockingTasks.value, isFalse);
        expect(
          tracker.executions[active.executionId]?.outcome,
          LevitTaskOutcome.succeeded,
        );

        await engine.schedule((_) => 2, id: 'second');
        expect(tracker.executions, hasLength(1));
        tracker.dispose();
        expect(LevitTaskMiddleware.contains(tracker), isFalse);
        expect(() => tracker.attach(), throwsStateError);
      },
    );

    test('tracker validates history size', () {
      expect(() => LevitTaskTracker(maxHistory: -1), throwsRangeError);
    });
  });

  group('task telemetry', () {
    test('sensitive nested tasks keep correlation until the bridge rotates',
        () async {
      final events = <Map<String, Object?>>[];
      void emit(
          {required String namespace,
          required String name,
          required Map<String, Object?> attributes}) {
        events.add(attributes);
      }

      final engine =
          LevitTaskEngine(maxConcurrent: 1, ownerPath: 'private-owner');
      final parent = LevitTaskGroup(engine: engine);
      final child = LevitTaskGroup(engine: engine, parent: parent);
      addTearDown(engine.dispose);
      addTearDown(parent.dispose);
      addTearDown(LevitTaskTelemetry.detach);

      // A generated group ID can coincide with the caller's sensitive key.
      Future<int> run() => engine.schedule((_) => 1,
          id: child.id, group: child, metadata: LevitTaskMeta(sensitive: true));
      LevitTaskTelemetry.attach(emit: emit);
      await run();
      expect(events.map((e) => e['transition']),
          ['queued', 'started', 'finished']);
      final first = events.first;
      for (final event in events) {
        expect(event['taskSensitive'], isTrue);
        expect(event.values, isNot(contains('private-owner')));
        expect(event.values, isNot(contains(child.id)));
        expect(event['parentGroupId'], parent.id);
        expect(event['groupId'], isNot(event['taskId']));
        for (final key in ['taskId', 'ownerPath', 'groupId', 'executionId']) {
          expect(event[key], isA<String>());
          expect(event[key], first[key]);
        }
      }

      LevitTaskTelemetry.attach(emit: emit);
      await run();
      for (final key in ['taskId', 'ownerPath', 'groupId']) {
        expect(events.last[key], isNot(first[key]));
      }
    });

    test(
        'one bridge captures distinct executions across engines until detached',
        () async {
      final events = <Map<String, Object?>>[];
      void emit(
          {required String namespace,
          required String name,
          required Map<String, Object?> attributes}) {
        expect(namespace, 'levit.tasks');
        expect(name, 'transition');
        events.add(attributes);
      }

      final first = LevitTaskEngine(maxConcurrent: 1);
      LevitTaskTelemetry.attach(emit: emit);
      LevitTaskTelemetry.attach(emit: emit);
      final second = LevitTaskEngine(maxConcurrent: 1);
      addTearDown(first.dispose);
      addTearDown(second.dispose);
      addTearDown(LevitTaskTelemetry.detach);
      var attempt = 0;
      await first.schedule((_) {
        if (++attempt == 1) throw StateError('private failure');
        return 'private result';
      },
          id: 'same',
          retryPolicy: LevitRetryPolicy(
              shouldRetry: (_, __) => true, initialDelay: Duration.zero));
      await second.scheduleIsolate(_process, 'private input', id: 'same');
      expect(events.map((e) => e['executionId']).toSet().length, 2);
      expect(events.map((e) => e['transition']), [
        'queued',
        'started',
        'retryScheduled',
        'started',
        'finished',
        'queued',
        'started',
        'isolateStarted',
        'isolateFinished',
        'finished'
      ]);
      final exit =
          events.singleWhere((e) => e['transition'] == 'isolateFinished');
      expect(exit['isolateActivityVersion'], 1);
      expect(exit['isolateStep'], 1);
      expect(exit['isolateOutcome'], 'succeeded');
      expect(exit['isolateDurationUs'], isNonNegative);
      expect(exit.containsKey('outcome'), isFalse);
      expect(events.map((e) => e['attempt']).toList().sublist(0, 5),
          [0, 1, 2, 2, 2]);
      expect(events.toString(), isNot(contains('private')));
      final blocker = Completer<void>();
      final active = first.schedule((_) => blocker.future);
      final queued = first.schedule((_) => 42, id: 'cancel-me');
      await Future<void>.delayed(Duration.zero);
      first.cancel('cancel-me');
      await expectLater(queued, throwsA(isA<LevitTaskCancelledException>()));
      final terminal = events.lastWhere((e) => e['taskId'] == 'cancel-me');
      expect(terminal['outcome'], 'cancelled');
      expect(terminal['cancellationReason'], isA<String>());
      blocker.complete();
      await active;
      final eventCount = events.length;
      LevitTaskTelemetry.detach();
      LevitTaskTelemetry.detach();
      await first.schedule((_) => 42);
      expect(events.length, eventCount);
    });
  });
}
