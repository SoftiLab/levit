import 'dart:async';

import 'package:test/test.dart';
import 'package:levit_dart/tasks.dart';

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

void main() {
  test('middleware replacement takes effect on the next task event', () async {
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
          metadata: const LevitTaskMetadata(blocksUserInteraction: true),
          type:
              active ? LevitTaskEventType.started : LevitTaskEventType.finished,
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

  test('progress preserves prior summaries and updates blocking metadata', () {
    final tracker = LevitTaskTracker();
    addTearDown(tracker.dispose);
    void progress(double value, LevitTaskMetadata metadata) {
      tracker.onTaskEvent(LevitTaskEvent(
        taskId: 'upload',
        type: LevitTaskEventType.progress,
        metadata: metadata,
        progress: value,
      ));
    }

    const blocking = LevitTaskMetadata(blocksUserInteraction: true);
    progress(0.1, blocking);
    final first = tracker.executions['upload'];
    progress(0.5, blocking);
    expect(first?.progress, 0.1);
    expect(tracker.executions['upload']?.progress, 0.5);
    expect(tracker.hasBlockingTasks.value, isTrue);
    progress(0.9, LevitTaskMetadata.none);
    expect(tracker.hasBlockingTasks.value, isFalse);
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
        metadata: const LevitTaskMetadata(blocksUserInteraction: true),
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
          metadata: const LevitTaskMetadata(blocksUserInteraction: true),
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

  test('removing an instance clears its tokens and preserves others', () async {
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

    final result = await LevitTaskEngine(maxConcurrent: 1).schedule((_) => 42);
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
        metadata: const LevitTaskMetadata(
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
}
