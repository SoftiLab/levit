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
