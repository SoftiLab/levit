part of '../kit_library.dart';

// Retain one visible record per logical ID. Executions still draining or
// queued behind that record are tracked separately and cannot be evicted.
final class _TaskHistory {
  _TaskHistory(this._owner);
  final LevitTasksMixin _owner;
  final _plain = <String, LevitTaskDetails>{};
  final _overlapping = <String, (String, LevitTaskDetails)>{};
  final _cleanupTimers = <String, Timer>{};
  LxMap<String, LevitTaskDetails>? _observed;

  // Reads for bookkeeping must never subscribe the submitting computation.
  // Writes always use the current map, even if observation began mid-run.
  Map<String, LevitTaskDetails> get _store => _observed ?? _plain;
  Map<String, LevitTaskDetails> get _entries =>
      _observed == null ? _plain : Lx.untracked(() => _observed!.value);

  bool hasOverlap(String id) =>
      _overlapping.values.any((entry) => entry.$1 == id);

  Iterable<LevitTaskDetails> includingOverlaps(
          Iterable<LevitTaskDetails> visible) =>
      _overlapping.isEmpty
          ? visible
          : visible.followedBy(_overlapping.values.map((entry) => entry.$2));

  LxMap<String, LevitTaskDetails> observe() {
    final map = LxMap<String, LevitTaskDetails>.from(
      _plain,
      name: 'tasks',
      isSensitive: true,
    );
    _plain.clear();
    return _observed = map;
  }

  void record<T>({
    required String taskId,
    required LevitTaskExecution<T> execution,
    required LevitTaskEvent? initialEvent,
    required LevitTaskMeta metadata,
    required LevitTaskPriority priority,
    required double weight,
  }) {
    _cleanupTimers.remove(taskId)?.cancel();
    _pruneTaskHistoryFor(taskId);
    final previous = _entries[taskId];
    // Coalescing can promote a queued execution previously hidden by a sibling.
    _overlapping.remove(execution.executionId);
    final sameGroup = previous?.groupId == initialEvent?.groupId;
    final previousStatus =
        sameGroup ? previous?.status ?? LxIdle<dynamic>() : LxIdle<dynamic>();
    final initialPhase = initialEvent?.phase ?? LevitTaskPhase.queued;
    final initialStatus = initialPhase == LevitTaskPhase.completed
        ? LxIdle<dynamic>.fromPrevious(previousStatus)
        : LxWaiting<dynamic>.fromPrevious(previousStatus);
    final details = LevitTaskDetails(
      status: initialStatus,
      executionId: execution.executionId,
      ownerPath: initialEvent?.ownerPath ?? _owner.ownerPath,
      groupId: initialEvent?.groupId,
      parentGroupId: initialEvent?.parentGroupId,
      deadline: initialEvent?.deadline,
      cancellationReason: initialEvent?.cancellationReason,
      phase: initialPhase,
      metadata: metadata,
      priority: priority,
      attempt: initialEvent?.attempt ?? 0,
      weight: weight,
      progress: 0,
      started: initialPhase == LevitTaskPhase.running,
      queuedAt: initialEvent?.queuedAt ?? DateTime.now(),
      finishedAt: initialEvent?.finishedAt,
      outcome: initialEvent?.outcome,
    );
    // A restart owns the visible status immediately, even while a cancelled
    // runner still holds its slot. Ordinary queued siblings wait their turn.
    final keepPreviousPrimary =
        execution.disposition != LevitTaskSubmissionDisposition.restarted &&
            previous != null &&
            sameGroup &&
            previous.executionId != null &&
            previous.executionId != execution.executionId &&
            previous.phase == LevitTaskPhase.running &&
            initialPhase == LevitTaskPhase.queued;
    if (keepPreviousPrimary) {
      _overlapping[execution.executionId] = (taskId, details);
      _observed?.refresh();
      return;
    }
    if (previous != null &&
        previous.phase != LevitTaskPhase.completed &&
        previous.executionId != null &&
        previous.executionId != execution.executionId) {
      _overlapping[previous.executionId!] = (taskId, previous);
    }
    _store[taskId] = details;
    if (initialPhase == LevitTaskPhase.completed) {
      _scheduleCleanup(taskId);
    }
  }

  void update(
    String taskId,
    String executionId,
    LevitTaskDetails Function(LevitTaskDetails current) update,
  ) {
    final store = _store;
    final current = _entries[taskId];
    if (current != null && current.executionId == executionId) {
      store[taskId] = update(current);
    } else if (_overlapping[executionId] case final active?) {
      final next = update(active.$2);
      if (next.phase == LevitTaskPhase.completed) {
        _overlapping.remove(executionId);
        _observed?.refresh();
      } else if (next.phase == LevitTaskPhase.running &&
          (current == null || current.phase == LevitTaskPhase.completed)) {
        _overlapping.remove(executionId);
        final promotedStatus = current != null &&
                next.groupId == current.groupId &&
                next.status is LxWaiting
            ? LxWaiting<dynamic>.fromPrevious(current.status)
            : next.status;
        store[taskId] = next.copyWith(status: promotedStatus);
      } else {
        _overlapping[executionId] = (taskId, next);
        _observed?.refresh();
      }
    }
  }

  void apply(
    LevitTaskEvent event, {
    LxStatus<dynamic> Function(LxStatus<dynamic> previous)? statusOverride,
    double? progressOverride,
  }) {
    update(event.taskId, event.executionId, (current) {
      return current.copyWith(
        status: statusOverride?.call(current.status),
        ownerPath: event.ownerPath,
        groupId: event.groupId,
        parentGroupId: event.parentGroupId,
        deadline: event.deadline,
        cancellationReason: event.cancellationReason,
        phase: event.phase,
        metadata: event.metadata,
        priority: event.priority,
        attempt: event.attempt,
        outcome: event.outcome,
        progress: progressOverride ?? event.progress,
        started: event.startedAt != null,
        queuedAt: event.queuedAt,
        startedAt: event.startedAt,
        finishedAt: event.finishedAt,
        queueDuration: event.queueDuration,
        runDuration: event.runDuration,
      );
    });
    if (event.phase == LevitTaskPhase.completed &&
        _entries[event.taskId]?.executionId == event.executionId) {
      _scheduleCleanup(event.taskId);
    }
  }

  void _pruneTaskHistoryFor(String taskId) {
    final store = _entries;
    if (store.length < _owner.maxTaskHistory || store.containsKey(taskId)) {
      return;
    }
    final removable = store.keys.cast<String?>().firstWhere(
          (key) => key != null && store[key]?.phase == LevitTaskPhase.completed,
          orElse: () => null,
        );
    if (removable != null) forget(removable);
  }

  void _scheduleCleanup(String id) {
    if (_owner.isClosed) return;
    final delay = _owner.autoCleanupDelay;
    if (delay == null) return;
    _cleanupTimers.remove(id)?.cancel();
    _cleanupTimers[id] = Timer(delay, () {
      _cleanupTimers.remove(id);
      if (_owner.isClosed) return;
      if (_entries[id]?.phase == LevitTaskPhase.completed) forget(id);
    });
  }

  void forget(String id) {
    _store.remove(id);
    _cleanupTimers.remove(id)?.cancel();
  }

  void clearCompleted() {
    final store = _entries;
    final keys = store.keys.where((id) {
      final details = store[id];
      return details != null &&
          details.phase == LevitTaskPhase.completed &&
          details.status is! LxWaiting;
    }).toList(growable: false);
    for (final id in keys) {
      forget(id);
    }
  }

  void cancelTimers() {
    for (final timer in _cleanupTimers.values) {
      timer.cancel();
    }
    _cleanupTimers.clear();
  }
}
