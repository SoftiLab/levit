part of '../kit_library.dart';

/// A dependency-free summary of one task execution retained by [LevitTaskTracker].
///
/// {@category Tasks & Concurrency}
class LevitTaskExecutionSummary {
  /// Stable logical task ID.
  final String taskId;

  /// Unique admitted execution ID.
  final String executionId;

  /// Diagnostic path of the scheduling owner.
  final String ownerPath;

  /// Owning [LevitTaskGroup] ID, if any.
  final String? groupId;

  /// Parent [LevitTaskGroup] ID, if any.
  final String? parentGroupId;

  /// Effective absolute deadline, if any.
  final DateTime? deadline;

  /// Structured cancellation reason, when cancelled.
  final LevitTaskCancellationReason? cancellationReason;

  /// Latest scheduling phase.
  final LevitTaskPhase phase;

  /// Stable task metadata.
  final LevitTaskMeta metadata;

  /// Assigned scheduling priority.
  final LevitTaskPriority priority;

  /// Latest attempt count (`0` while queued, then 1-based).
  final int attempt;

  /// Timestamp when queued.
  final DateTime queuedAt;

  /// Timestamp when execution started, if started.
  final DateTime? startedAt;

  /// Timestamp when execution finished, if finished.
  final DateTime? finishedAt;

  /// Measured queue wait duration, if available.
  final Duration? queueDuration;

  /// Measured run duration, if available.
  final Duration? runDuration;

  /// Latest progress in `[0.0, 1.0]`.
  final double progress;

  /// Terminal outcome, when complete.
  final LevitTaskOutcome? outcome;

  /// Latest failure error object, if any.
  final Object? error;

  /// Stack trace associated with [error], if any.
  final StackTrace? stackTrace;

  /// Creates a task execution summary.
  const LevitTaskExecutionSummary({
    required this.taskId,
    required this.executionId,
    required this.ownerPath,
    this.groupId,
    this.parentGroupId,
    this.deadline,
    this.cancellationReason,
    required this.phase,
    required this.metadata,
    required this.priority,
    required this.attempt,
    required this.queuedAt,
    this.startedAt,
    this.finishedAt,
    this.queueDuration,
    this.runDuration,
    this.progress = 0,
    this.outcome,
    this.error,
    this.stackTrace,
  });

  /// Creates an initial [LevitTaskExecutionSummary] from [event].
  factory LevitTaskExecutionSummary.fromEvent(LevitTaskEvent event) =>
      _fromEvent(event);

  /// Returns an updated summary incorporating [event] while preserving earlier
  /// timestamps, durations, progress, and outcome when omitted in [event].
  LevitTaskExecutionSummary apply(LevitTaskEvent event) =>
      _fromEvent(event, this);

  // Let AOT specialize the previous-summary checks for creation and updates.
  @pragma('vm:prefer-inline')
  static LevitTaskExecutionSummary _fromEvent(LevitTaskEvent event,
      [LevitTaskExecutionSummary? previous]) {
    return LevitTaskExecutionSummary(
      taskId: previous?.taskId ?? event.taskId,
      executionId: previous?.executionId ?? event.executionId,
      ownerPath: event.ownerPath,
      groupId: event.groupId,
      parentGroupId: event.parentGroupId,
      deadline: event.deadline,
      cancellationReason: event.cancellationReason,
      phase: event.phase,
      metadata: event.metadata,
      priority: event.priority,
      attempt: event.attempt,
      queuedAt: event.queuedAt,
      startedAt: event.startedAt ?? previous?.startedAt,
      finishedAt: event.finishedAt ?? previous?.finishedAt,
      queueDuration: event.queueDuration ?? previous?.queueDuration,
      runDuration: event.runDuration ?? previous?.runDuration,
      progress: event.progress ?? previous?.progress ?? 0,
      outcome: event.outcome ?? previous?.outcome,
      error: event.error,
      stackTrace: event.stackTrace,
    );
  }
}

final class _TaskSlot {
  final int order;
  LevitTaskExecutionSummary summary;
  _TaskSlot(this.order, this.summary);
}

// Keep indexes in the backing map so direct edits, bulk updates and
// synchronous observers all see the same state as the tracker. A task
// finishing late keeps its original insertion position for eviction.
final class _TaskExecutions extends MapBase<String, LevitTaskExecutionSummary> {
  final _entries = <String, _TaskSlot>{};
  final _completed = SplayTreeMap<int, String>();
  int _nextOrder = 0;
  int _blocking = 0;

  // onTaskEvent reads a summary immediately before writing the same key.
  // Keep one live slot so the write can skip a second hash table lookup.
  String? _lastKey;
  _TaskSlot? _lastSlot;

  @pragma('vm:prefer-inline')
  _TaskSlot? _lookup(Object? key) {
    if (identical(key, _lastKey)) return _lastSlot;
    final slot = _entries[key];
    if (slot != null && key is String) {
      _lastKey = key;
      _lastSlot = slot;
    }
    return slot;
  }

  @override
  Iterable<String> get keys => _entries.keys;

  @override
  bool containsKey(Object? key) => _entries.containsKey(key);

  @override
  LevitTaskExecutionSummary? operator [](Object? key) => _lookup(key)?.summary;

  @override
  void operator []=(String key, LevitTaskExecutionSummary value) {
    final slot = _lookup(key);
    final int order;
    if (slot == null) {
      order = _nextOrder++;
      _entries[key] = _TaskSlot(order, value);
    } else {
      final previous = slot.summary;
      slot.summary = value;
      // Progress updates typically change neither index.
      if (previous.phase == value.phase &&
          identical(previous.metadata, value.metadata)) {
        return;
      }
      order = slot.order;
      _unindex(order, previous);
    }
    if (value.phase == LevitTaskPhase.completed) {
      _completed[order] = key;
    } else if (value.metadata.blocksUserInteraction) {
      _blocking++;
    }
  }

  void _unindex(int order, LevitTaskExecutionSummary value) {
    if (value.phase == LevitTaskPhase.completed) {
      _completed.remove(order);
    } else if (value.metadata.blocksUserInteraction) {
      _blocking--;
    }
  }

  @override
  LevitTaskExecutionSummary? remove(Object? key) {
    final previous = _entries.remove(key);
    if (previous == null) return null;
    if (identical(_lastSlot, previous)) {
      _lastSlot = null;
      _lastKey = null;
    }
    _unindex(previous.order, previous.summary);
    return previous.summary;
  }

  @override
  void clear() {
    _entries.clear();
    _completed.clear();
    _lastKey = null;
    _lastSlot = null;
    _nextOrder = 0;
    _blocking = 0;
  }
}

/// Optional reactive middleware for application-level aggregate task UI.
///
/// Registration is explicit:
/// `own(LevitTaskTracker()..attach())`.
///
/// {@category Tasks & Concurrency}
class LevitTaskTracker extends LevitTaskMiddleware implements LevitDisposable {
  /// Maximum number of terminal summaries retained. Eviction follows initial
  /// insertion order, skipping active executions even if they started earlier.
  final int maxHistory;

  /// Summaries keyed by execution ID.
  final executions = LxSpi.wrapStandardMap(_TaskExecutions()).named(
    'taskExecutions',
  );

  /// Reactive flag that is `true` while any non-completed tracked execution
  /// has `metadata.blocksUserInteraction == true`.
  late final LxComputed<bool> hasBlockingTasks = LxComputed<bool>(() {
    final summaries = executions.value;
    if (summaries is _TaskExecutions) return summaries._blocking != 0;
    return summaries.values.any(
      (summary) =>
          summary.phase != LevitTaskPhase.completed &&
          summary.metadata.blocksUserInteraction,
    );
  }).named('hasBlockingTasks');

  bool _attached = false;
  bool _disposed = false;

  /// Creates a detached tracker retaining up to [maxHistory] terminal summaries
  /// (defaults to `100`; throws [RangeError] if negative).
  LevitTaskTracker({this.maxHistory = 100}) {
    if (maxHistory < 0) {
      throw RangeError.range(maxHistory, 0, null, 'maxHistory');
    }
  }

  /// Registers this tracker as global [LevitTaskMiddleware] (optionally under
  /// [token]) and returns `this` for cascade chaining.
  ///
  /// Throws a [StateError] if already disposed.
  LevitTaskTracker attach({Object? token}) {
    if (_disposed) {
      throw StateError('A disposed LevitTaskTracker cannot be attached.');
    }
    LevitTaskMiddleware.add(this, token: token);
    _attached = true;
    return this;
  }

  @override
  void onTaskEvent(LevitTaskEvent event) {
    if (_disposed) return;
    final current = executions[event.executionId];
    executions[event.executionId] = current == null
        ? LevitTaskExecutionSummary.fromEvent(event)
        : current.apply(event);
    // Progress, retries and admissions cannot increase terminal history.
    if (event.phase == LevitTaskPhase.completed) _prune();
  }

  void _prune() {
    final summaries = executions.value;
    if (summaries is _TaskExecutions) {
      final completed = summaries._completed;
      final count = completed.length - maxHistory;
      if (count == 1) {
        executions.remove(completed.values.first);
      } else if (count > 1) {
        // External edits may have added several completed tasks. Snapshot
        // their IDs before remove() can synchronously notify observers.
        final ids = completed.values.take(count).toList(growable: false);
        for (final id in ids) {
          executions.remove(id);
        }
      }
      return;
    }
    // The public reactive map allows replacement with arbitrary backing maps.
    final excess = summaries.length - maxHistory;
    if (excess <= 0) return;
    // Retain only possible eviction candidates, in original insertion order.
    // Finish scanning before notifying listeners through remove().
    final terminalIds = <String>[];
    var completed = 0;
    summaries.forEach((id, summary) {
      if (summary.phase != LevitTaskPhase.completed) return;
      if (completed < excess) terminalIds.add(id);
      completed++;
    });
    final removeCount = completed - maxHistory;
    for (var index = 0; index < removeCount; index++) {
      executions.remove(terminalIds[index]);
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (_attached) LevitTaskMiddleware.remove(this);
    _attached = false;
    hasBlockingTasks.dispose();
    executions.dispose();
  }
}
