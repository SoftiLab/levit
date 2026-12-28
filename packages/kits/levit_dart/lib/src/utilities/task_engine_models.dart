part of '../kit_library.dart';

/// Priority levels for task execution.
///
/// {@category Tasks & Concurrency}
enum LevitTaskPriority {
  /// High priority tasks are processed before normal tasks.
  high,

  /// Default priority for tasks.
  normal,

  /// Low priority tasks are processed after other tasks.
  low,
}

/// Defines what happens when a logical task ID already has pending work.
///
/// {@category Tasks & Concurrency}
enum LevitTaskPolicy {
  /// Synchronously rejects the new submission with a
  /// [LevitTaskConflictException].
  reject,

  /// Shares the result of the latest outstanding execution.
  join,

  /// Ignores the new submission; its handle completes with a
  /// [LevitTaskDroppedException].
  drop,

  /// Cooperatively cancels outstanding work (completing prior handles with a
  /// [LevitTaskSupersededException]) and admits the replacement.
  restart,

  /// Runs every submission in FIFO order for the same logical task ID.
  enqueue,

  /// Retains one trailing execution and replaces it with the latest submission.
  coalesceLatest,
}

/// The scheduling phase of a tracked task execution (exposed via
/// [LevitTaskDetails.phase] and `LevitTaskEvent.phase` in `tasks.dart`).
///
/// {@category Tasks & Concurrency}
enum LevitTaskPhase {
  /// Admitted and waiting in the priority queue for a worker slot.
  queued,

  /// Currently executing an attempt on a worker slot.
  running,

  /// Waiting for its retry backoff delay before the next attempt.
  retryWaiting,

  /// Reached a terminal state (succeeded, failed, cancelled, dropped, or rejected).
  completed,
}

/// Terminal outcomes for task executions and rejected submissions.
///
/// {@category Tasks & Concurrency}
enum LevitTaskOutcome {
  /// Task completed normally and produced a result.
  succeeded,

  /// Task exhausted retries (or failed with a non-retryable error).
  failed,

  /// Task was cooperatively cancelled (requested, owner closed, deadline, etc.).
  cancelled,

  /// Execution was replaced by a newer submission under
  /// [LevitTaskPolicy.restart].
  superseded,

  /// Submission was ignored under [LevitTaskPolicy.drop].
  dropped,

  /// Submission was rejected synchronously under
  /// [LevitTaskPolicy.reject] or when [LevitTaskEngine.maxPending]
  /// queue capacity was exceeded ([LevitTaskQueueFullException]).
  rejected,

  /// Task returned a fresh result directly from cache without running.
  cacheHit,
}

/// Describes a logical task conflict rejected by the engine.
///
/// {@category Tasks & Concurrency}
class LevitTaskConflictException implements Exception {
  /// The logical ID that already has outstanding work.
  final String taskId;

  /// Creates a conflict exception for [taskId].
  const LevitTaskConflictException(this.taskId);

  @override
  String toString() =>
      'LevitTaskConflictException: task "$taskId" already has outstanding work.';
}

/// Exception indicating that a task execution was cooperatively cancelled.
///
/// Thrown by [LevitTaskContext.throwIfCancelled] as well as by the task engine
/// or task group when an execution is cancelled while queued, before start,
/// after run, on deadline expiration, or on owner/engine disposal.
///
/// {@category Tasks & Concurrency}
class LevitTaskCancelledException implements Exception {
  /// The logical task ID.
  final String taskId;

  /// The unique execution ID.
  final String executionId;

  /// Structured reason explaining why cancellation occurred.
  final LevitTaskCancellationReason reason;

  /// Creates a cooperative cancellation exception.
  const LevitTaskCancelledException(
    this.taskId,
    this.executionId, {
    this.reason = const LevitTaskCancellationReason(
      LevitTaskCancellationKind.requested,
    ),
  });

  @override
  String toString() => 'LevitTaskCancelledException: execution "$executionId" '
      'for task "$taskId" was cancelled.';
}

/// Stable, low-cardinality metadata attached to task executions.
///
/// {@category Tasks & Concurrency}
class LevitTaskMeta {
  /// A stable human-readable operation name.
  final String? debugName;

  /// A stable task category used for filtering and aggregate UI.
  final String? category;

  /// Whether this task may drive blocking user-interface state.
  final bool blocksUserInteraction;

  /// Whether task diagnostics must be treated as sensitive.
  final bool sensitive;

  /// Additional application-defined, low-cardinality attributes.
  final Map<String, Object?> attributes;

  /// Creates task metadata.
  const LevitTaskMeta({
    this.debugName,
    this.category,
    this.blocksUserInteraction = false,
    this.sensitive = false,
    this.attributes = const {},
  });

  /// Empty task metadata.
  static const none = LevitTaskMeta();
}

class _LevitTaskCancellation {
  bool _isCancelled = false;
  Completer<void>? _cancelled;
  void Function(LevitTaskCancellationReason)? _cancelIsolate;

  bool get isCancelled => _isCancelled;
  Future<void> get cancelled {
    final completed = _cancelled ??=
        LxSpi.applicationZone.run<Completer<void>>(Completer<void>.new);
    if (_isCancelled && !completed.isCompleted) completed.complete();
    return completed.future;
  }

  LevitTaskCancellationReason? reason;

  void cancel([
    LevitTaskCancellationReason reason = const LevitTaskCancellationReason(
      LevitTaskCancellationKind.requested,
    ),
  ]) {
    if (_isCancelled) return;
    _isCancelled = true;
    this.reason = reason;
    _cancelled?.complete();
    _cancelIsolate?.call(reason);
  }
}

/// Context passed to every task attempt.
///
/// {@category Tasks & Concurrency}
class LevitTaskContext {
  /// The stable logical task ID.
  final String taskId;

  /// A unique ID for this admitted execution.
  final String executionId;

  /// The one-based attempt number.
  final int attempt;

  final _LevitTaskCancellation _cancellation;

  /// The [LevitTaskGroup] owning this task execution.
  final LevitTaskGroup group;

  /// Effective absolute deadline for this execution, if any.
  final DateTime? deadline;
  final void Function(double value) _reportProgress;
  final void Function(LevitTaskEventType, int, Duration?, LevitTaskOutcome?)
      _reportIsolate;
  int _isolateSteps = 0;
  bool _attemptEnded = false;
  Future<dynamic>? _offload;

  LevitTaskContext._({
    required this.taskId,
    required this.executionId,
    required this.attempt,
    required this.group,
    this.deadline,
    required _LevitTaskCancellation cancellation,
    required void Function(double value) reportProgress,
    required void Function(
            LevitTaskEventType, int, Duration?, LevitTaskOutcome?)
        reportIsolate,
  })  : _cancellation = cancellation,
        _reportProgress = reportProgress,
        _reportIsolate = reportIsolate;

  /// Whether cooperative cancellation has been requested.
  bool get isCancelled => _cancellation.isCancelled;

  /// Structured reason for cancellation, or `null` if not cancelled.
  LevitTaskCancellationReason? get cancellationReason => _cancellation.reason;

  /// Completes when cooperative cancellation is requested.
  ///
  /// The runner may still be awaiting external I/O. Forward this signal to
  /// the transport if it supports abort. Racing a read against this future
  /// leaves the underlying read and any detached continuations running.
  Future<void> get cancelled => _cancellation.cancelled;

  /// Throws [LevitTaskCancelledException] when cancellation was requested.
  ///
  /// Check after I/O and before publishing side effects. If a transport
  /// exception arrives after cancellation, checking inside its handler
  /// converts it to cancellation. Other errors escaping a cancelled runner
  /// can be reported as cleanup failures when the engine drains.
  void throwIfCancelled() {
    if (isCancelled) {
      throw LevitTaskCancelledException(
        taskId,
        executionId,
        reason: _cancellation.reason!,
      );
    }
  }

  /// Runs a CPU-bound step in a native isolate using this attempt's worker slot,
  /// task ID and execution ID. Supply a top-level or static [task] and sendable
  /// input and result types. On web the returned future fails with [UnsupportedError].
  ///
  /// Await each step before starting another. Overlapping steps and calls after
  /// the attempt callback has returned fail with [StateError]. The engine waits
  /// for isolate exit before releasing the slot or starting a retry. If the
  /// callback throws with a step in flight, the engine cancels and drains it.
  ///
  /// Isolate progress maps linearly into the inclusive interval from
  /// [progressStart] to [progressEnd], defaulting to the full task range.
  /// The bounds must satisfy `0 <= progressStart <= progressEnd <= 1`.
  /// Cancellation, including a deadline, reaches the isolate cooperatively.
  Future<T> offload<I, T>(
    LevitIsolateTask<I, T> task,
    I input, {
    double progressStart = 0,
    double progressEnd = 1,
  }) {
    if (_attemptEnded || _offload != null) {
      return Future.error(StateError(
          'Offload requires a running attempt with no active isolate step.'));
    }
    if (!(0 <= progressStart &&
        progressStart <= progressEnd &&
        progressEnd <= 1)) {
      return Future.error(
          ArgumentError('Expected 0 <= progressStart <= progressEnd <= 1.'));
    }
    final work = _offloadStep(task, input, progressStart, progressEnd);
    _offload = work;
    // Keep the original result available both to the caller and to the engine
    // if the attempt returns while this step is still running.
    void clear() {
      _offload = null;
    }

    work.then<void>((_) => clear(),
        onError: (Object _, StackTrace __) => clear());
    return work;
  }

  Future<T> _offloadStep<I, T>(LevitIsolateTask<I, T> task, I input,
      double progressStart, double progressEnd) async {
    throwIfCancelled();
    final step = ++_isolateSteps;
    Stopwatch? running;
    var outcome = LevitTaskOutcome.failed;
    try {
      final result = await _runInTaskIsolate(
          task: task,
          input: input,
          context: this,
          progressStart: progressStart,
          progressEnd: progressEnd,
          onStarted: () {
            running = Stopwatch()..start();
            _reportIsolate(LevitTaskEventType.isolateStarted, step, null, null);
          });
      outcome = LevitTaskOutcome.succeeded;
      return result;
    } on LevitTaskCancelledException {
      outcome = LevitTaskOutcome.cancelled;
      rethrow;
    } finally {
      _reportIsolate(
          LevitTaskEventType.isolateFinished, step, running?.elapsed, outcome);
    }
  }

  /// Reports progress for this execution in the inclusive `0.0` to `1.0` range.
  /// Pass this method to external work that reports progress asynchronously.
  ///
  /// Throws a [RangeError] if [value] is non-finite or outside `[0.0, 1.0]`,
  /// and throws [LevitTaskCancelledException] if cancellation was requested.
  void reportProgress(double value) {
    if (!value.isFinite || value < 0 || value > 1) {
      throw RangeError.range(value, 0, 1, 'value');
    }
    throwIfCancelled();
    _reportProgress(value);
  }
}

/// How a submitted task related to existing work for the same logical task ID.
///
/// {@category Tasks & Concurrency}
enum LevitTaskSubmissionDisposition {
  /// Admitted as a fresh independent execution.
  admitted,

  /// Attached to an existing in-flight execution under [LevitTaskPolicy.join].
  joined,

  /// Ignored under [LevitTaskPolicy.drop].
  dropped,

  /// Replaced prior outstanding execution(s) under [LevitTaskPolicy.restart].
  restarted,

  /// Replaced an already-queued trailing execution under
  /// [LevitTaskPolicy.coalesceLatest].
  ///
  /// The first trailing submission queued behind a running execution receives
  /// [admitted]; subsequent submissions that overwrite that queued trailing
  /// slot receive [coalesced].
  coalesced,
}

/// A lightweight handle for one scheduled or joined execution.
///
/// [result] is pre-marked with `.ignore()` internally so callers that only
/// await [outcome] will not trigger unhandled zone errors. A caller that keeps
/// neither must pass `onError` or use [LevitTaskEngine.schedule], which reports
/// failures nobody observes. Calling [cancel] on
/// a [LevitTaskSubmissionDisposition.joined] handle cancels the shared
/// underlying execution.
///
/// {@category Tasks & Concurrency}
class LevitTaskExecution<T> {
  /// Stable logical task ID.
  final String taskId;

  /// Unique admitted execution ID.
  final String executionId;

  /// How this submission was handled.
  final LevitTaskSubmissionDisposition disposition;

  /// Successful nullable values are preserved. Skipped work throws a typed exception.
  /// Listening here or to [outcome] observes the shared execution's failure
  /// for all joined callers, including [LevitTaskEngine.schedule] callers.
  final Future<T> result;

  /// Observes every terminal state without throwing.
  late final Future<LevitTaskResult<T>> outcome =
      result.then<LevitTaskResult<T>>(
    LevitTaskSuccess<T>.new,
    onError: (Object error, StackTrace stack) => switch (error) {
      LevitTaskSupersededException() => LevitTaskSuperseded<T>(),
      LevitTaskCancelledException(:final reason) =>
        LevitTaskCancelled<T>(reason),
      LevitTaskDroppedException() => LevitTaskDropped<T>(),
      _ => LevitTaskFailure<T>(error, stack),
    },
  );

  final _TaskResultState? _state;

  LevitDisposalFailure? _takeCleanupFailure() {
    final failure = _state?.cleanupFailure;
    _state?.cleanupFailure = null;
    return failure;
  }

  Future<T> get _scheduledResult {
    if (result case _TaskResultFuture<T> future) {
      future._result
          .then<void>((_) {}, onError: future._state.reportUnobserved);
    }
    return result;
  }

  LevitTaskExecution._({
    required this.taskId,
    required this.executionId,
    required this.disposition,
    required Future<T> result,
    _TaskResultState? state,
  })  : _state = state,
        result = state == null ? result : _TaskResultFuture<T>(result, state) {
    // Silence only the source. Listening on the wrapper would falsely mark
    // the submission observed before any caller chose to handle it.
    result.ignore();
  }

  /// Cooperatively cancels this execution.
  void cancel() => _state?.engine?.cancelExecution(executionId);
}

/// Represents the latest tracked execution of a logical task.
///
/// {@category Tasks & Concurrency}
class LevitTaskDetails {
  /// The current reactive status of the task.
  final LxStatus<dynamic> status;

  /// Unique admitted execution ID, when known.
  final String? executionId;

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

  /// Current scheduling phase.
  final LevitTaskPhase phase;

  /// Stable task metadata.
  final LevitTaskMeta metadata;

  /// Scheduling priority.
  final LevitTaskPriority priority;

  /// Current attempt number (`0` while queued before execution starts, then
  /// 1-based: `1`, `2`, ...).
  final int attempt;

  /// Terminal outcome, when complete.
  final LevitTaskOutcome? outcome;

  /// The weight used for aggregate progress.
  final double weight;

  /// Progress from `0.0` to `1.0`.
  final double progress;

  /// Whether the task has started executing.
  final bool started;

  /// Timestamp when this execution was queued, if known.
  final DateTime? queuedAt;

  /// Timestamp when this execution started, if started.
  final DateTime? startedAt;

  /// Timestamp when this execution reached a terminal state, if finished.
  final DateTime? finishedAt;

  /// Measured duration spent waiting in the queue, if available.
  final Duration? queueDuration;

  /// Measured duration spent running, if available.
  final Duration? runDuration;

  /// Creates task details.
  const LevitTaskDetails({
    required this.status,
    this.executionId,
    this.ownerPath = '?',
    this.groupId,
    this.parentGroupId,
    this.deadline,
    this.cancellationReason,
    this.phase = LevitTaskPhase.completed,
    this.metadata = LevitTaskMeta.none,
    this.priority = LevitTaskPriority.normal,
    this.attempt = 0,
    this.outcome,
    this.weight = 1.0,
    this.progress = 0.0,
    this.started = false,
    this.queuedAt,
    this.startedAt,
    this.finishedAt,
    this.queueDuration,
    this.runDuration,
  });

  /// Creates a copy with selected fields replaced.
  LevitTaskDetails copyWith({
    LxStatus<dynamic>? status,
    String? executionId,
    String? ownerPath,
    String? groupId,
    String? parentGroupId,
    DateTime? deadline,
    LevitTaskCancellationReason? cancellationReason,
    LevitTaskPhase? phase,
    LevitTaskMeta? metadata,
    LevitTaskPriority? priority,
    int? attempt,
    LevitTaskOutcome? outcome,
    double? weight,
    double? progress,
    bool? started,
    DateTime? queuedAt,
    DateTime? startedAt,
    DateTime? finishedAt,
    Duration? queueDuration,
    Duration? runDuration,
  }) {
    return LevitTaskDetails(
      status: status ?? this.status,
      executionId: executionId ?? this.executionId,
      ownerPath: ownerPath ?? this.ownerPath,
      groupId: groupId ?? this.groupId,
      parentGroupId: parentGroupId ?? this.parentGroupId,
      deadline: deadline ?? this.deadline,
      cancellationReason: cancellationReason ?? this.cancellationReason,
      phase: phase ?? this.phase,
      metadata: metadata ?? this.metadata,
      priority: priority ?? this.priority,
      attempt: attempt ?? this.attempt,
      outcome: outcome ?? this.outcome,
      weight: weight ?? this.weight,
      progress: progress ?? this.progress,
      started: started ?? this.started,
      queuedAt: queuedAt ?? this.queuedAt,
      startedAt: startedAt ?? this.startedAt,
      finishedAt: finishedAt ?? this.finishedAt,
      queueDuration: queueDuration ?? this.queueDuration,
      runDuration: runDuration ?? this.runDuration,
    );
  }
}
