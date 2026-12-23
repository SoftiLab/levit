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
enum LevitTaskConflictPolicy {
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
  /// [LevitTaskConflictPolicy.restart].
  superseded,

  /// Submission was ignored under [LevitTaskConflictPolicy.drop].
  dropped,

  /// Submission was rejected synchronously under
  /// [LevitTaskConflictPolicy.reject] or when [LevitTaskEngine.maxPending]
  /// queue capacity was exceeded ([LevitTaskQueueFullException]).
  rejected,

  /// Task returned a fresh result directly from cache without running.
  cacheHit,
}

/// Lifecycle event types emitted by [LevitTaskEngine].
///
/// {@category Tasks & Concurrency}
enum LevitTaskEventType {
  /// Execution was admitted and added to the priority queue.
  queued,

  /// Execution acquired a worker slot and started an attempt.
  started,

  /// The host received the native worker's startup handshake.
  isolateStarted,

  /// An offload exited or failed to start. Its parent attempt may continue.
  isolateFinished,

  /// Running execution reported a progress update.
  progress,

  /// Attempt failed with a retryable error and a retry timer was scheduled.
  retryScheduled,

  /// Execution completed successfully.
  finished,

  /// Execution terminated with an unhandled error.
  failed,

  /// Execution was skipped (cache hit, cancelled, superseded, or dropped).
  skipped,

  /// Submission was rejected due to a conflict or full queue.
  rejected,

  /// Submission replaced a pending trailing task under `coalesceLatest`.
  coalesced,
}

/// Reasons why a task execution was skipped without completing normally.
///
/// {@category Tasks & Concurrency}
enum LevitTaskSkipReason {
  /// Served directly from [LevitTaskCacheProvider].
  cacheHit,

  /// Cancelled while still waiting in the queue.
  cancelledWhileQueued,

  /// Cancelled after dequeueing but before the task body started.
  cancelledBeforeStart,

  /// Cancelled while or after the task body ran.
  cancelledAfterRun,

  /// Superseded by a newer submission for the same logical task ID.
  superseded,

  /// Ignored under [LevitTaskConflictPolicy.drop].
  dropped,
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
class LevitTaskMetadata {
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
  const LevitTaskMetadata({
    this.debugName,
    this.category,
    this.blocksUserInteraction = false,
    this.sensitive = false,
    this.attributes = const {},
  });

  /// Empty task metadata.
  static const none = LevitTaskMetadata();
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

/// Message-safe context provided inside a task isolate.
///
/// {@category Tasks & Concurrency}
class LevitIsolateTaskContext {
  /// The stable logical task ID.
  final String taskId;

  /// A unique ID for this admitted execution.
  final String executionId;

  /// The one-based attempt number.
  final int attempt;

  final LevitIsolateReceivePort _cancellationPort;
  final LevitIsolateSendPort _eventPort;
  bool _isCancelled = false;

  /// Structured cancellation reason received by the isolate, or `null` if not
  /// cancelled.
  LevitTaskCancellationReason? cancellationReason;
  final Completer<void> _cancelled = Completer<void>();

  LevitIsolateTaskContext._({
    required this.taskId,
    required this.executionId,
    required this.attempt,
    required LevitIsolateReceivePort cancellationPort,
    required LevitIsolateSendPort eventPort,
  })  : _cancellationPort = cancellationPort,
        _eventPort = eventPort {
    _cancellationPort.listen((reason) {
      if (_isCancelled) return;
      _isCancelled = true;
      cancellationReason = reason as LevitTaskCancellationReason? ??
          const LevitTaskCancellationReason(
            LevitTaskCancellationKind.requested,
          );
      _cancelled.complete();
    });
  }

  /// Whether cooperative cancellation has reached the isolate.
  bool get isCancelled => _isCancelled;

  /// Completes when cooperative cancellation reaches the isolate.
  Future<void> get cancelled => _cancelled.future;

  /// Throws [LevitTaskCancelledException] when cancellation was requested.
  void throwIfCancelled() {
    if (_isCancelled) {
      throw LevitTaskCancelledException(
        taskId,
        executionId,
        reason: cancellationReason!,
      );
    }
  }

  /// Reports progress in the inclusive `0.0` to `1.0` range back to the host
  /// isolate.
  ///
  /// Throws a [RangeError] if [value] is non-finite or outside `[0.0, 1.0]`,
  /// and throws [LevitTaskCancelledException] if cancellation was requested.
  void reportProgress(double value) {
    if (!value.isFinite || value < 0 || value > 1) {
      throw RangeError.range(value, 0, 1, 'value');
    }
    throwIfCancelled();
    _eventPort.send((_IsolateTaskMessage.progress, value));
  }

  void _close() => _cancellationPort.close();
}

/// A top-level or static task entrypoint suitable for isolate execution.
///
/// {@category Tasks & Concurrency}
typedef LevitIsolateTask<I, T> = FutureOr<T> Function(
    I input, LevitIsolateTaskContext context);

/// Structured lifecycle event emitted by [LevitTaskEngine].
///
/// {@category Tasks & Concurrency}
class LevitTaskEvent {
  /// The kind of lifecycle transition represented by this event.
  final LevitTaskEventType type;

  /// Identifier of the owning [LevitTaskGroup], if any.
  final String? groupId;

  /// Identifier of the parent [LevitTaskGroup], if any.
  final String? parentGroupId;

  /// Effective absolute deadline for this execution, if any.
  final DateTime? deadline;

  /// Structured cancellation reason, when cancelled.
  final LevitTaskCancellationReason? cancellationReason;

  /// Stable logical task ID.
  final String taskId;

  /// Unique admitted execution ID.
  final String executionId;

  /// Diagnostic path of the owner that scheduled the execution.
  final String ownerPath;

  /// Scheduling phase after this transition.
  final LevitTaskPhase phase;

  /// Low-cardinality task metadata.
  final LevitTaskMetadata metadata;

  /// Assigned scheduling priority.
  final LevitTaskPriority priority;

  /// Attempt counter (`0` while queued, then 1-based).
  final int attempt;

  /// Configured maximum retry count for this execution.
  final int maxRetries;

  /// Timestamp when this event was emitted.
  final DateTime timestamp;

  /// Timestamp when this execution was queued.
  final DateTime queuedAt;

  /// Timestamp when execution started, if started.
  final DateTime? startedAt;

  /// Timestamp when execution reached a terminal state, if finished.
  final DateTime? finishedAt;

  /// Time spent waiting in the queue before starting, if measured.
  final Duration? queueDuration;

  /// Elapsed execution time from start to finish, if measured.
  final Duration? runDuration;

  /// Scheduled delay before the next retry attempt, for [LevitTaskEventType.retryScheduled].
  final Duration? retryIn;

  /// Reported progress in `[0.0, 1.0]`, if available.
  final double? progress;

  /// Reason the execution was skipped, for [LevitTaskEventType.skipped].
  final LevitTaskSkipReason? skipReason;

  /// Terminal outcome, when complete.
  final LevitTaskOutcome? outcome;

  /// Unhandled error object, for [LevitTaskEventType.failed] or retryable failures.
  final Object? error;

  /// Stack trace associated with [error], if available.
  final StackTrace? stackTrace;

  /// One-based offload number within this attempt, for isolate transitions.
  final int? isolateStep;

  /// Observed worker lifetime, from handshake through exit. Absent for startup failures.
  final Duration? isolateDuration;

  /// Outcome of this offload, independently of the parent task's outcome.
  final LevitTaskOutcome? isolateOutcome;

  bool _engineGeneratedIds = false;

  /// Creates a structured [LevitTaskEvent].
  ///
  /// When omitted, [executionId] defaults to [taskId], [phase] is inferred
  /// from [type], [metadata] defaults to [LevitTaskMetadata.none], [timestamp]
  /// defaults to `DateTime.now()`, and [queuedAt] defaults to
  /// `timestamp ?? DateTime.now()`.
  LevitTaskEvent({
    required this.type,
    this.groupId,
    this.parentGroupId,
    this.deadline,
    this.cancellationReason,
    required this.taskId,
    String? executionId,
    this.ownerPath = '?',
    LevitTaskPhase? phase,
    LevitTaskMetadata? metadata,
    this.priority = LevitTaskPriority.normal,
    this.attempt = 0,
    this.maxRetries = 0,
    DateTime? queuedAt,
    this.startedAt,
    this.finishedAt,
    this.queueDuration,
    this.runDuration,
    this.retryIn,
    this.progress,
    this.skipReason,
    this.outcome,
    this.error,
    this.stackTrace,
    this.isolateStep,
    this.isolateDuration,
    this.isolateOutcome,
    DateTime? timestamp,
  })  : executionId = executionId ?? taskId,
        phase = phase ?? _phaseForEvent(type),
        metadata = metadata ?? LevitTaskMetadata.none,
        timestamp = timestamp ?? DateTime.now(),
        queuedAt = queuedAt ?? timestamp ?? DateTime.now();

  static LevitTaskPhase _phaseForEvent(LevitTaskEventType type) {
    return switch (type) {
      LevitTaskEventType.queued ||
      LevitTaskEventType.coalesced =>
        LevitTaskPhase.queued,
      LevitTaskEventType.started ||
      LevitTaskEventType.isolateStarted ||
      LevitTaskEventType.isolateFinished ||
      LevitTaskEventType.progress =>
        LevitTaskPhase.running,
      LevitTaskEventType.retryScheduled => LevitTaskPhase.retryWaiting,
      LevitTaskEventType.finished ||
      LevitTaskEventType.failed ||
      LevitTaskEventType.skipped ||
      LevitTaskEventType.rejected =>
        LevitTaskPhase.completed,
    };
  }
}

/// Receives structured task events from every [LevitTaskEngine] in this isolate.
///
/// Registrations are isolate-global; pass a stable `token` to [add] and remove
/// it via [removeByToken] during teardown. Exceptions thrown inside
/// [onTaskEvent] are isolated so instrumentation cannot disrupt application work.
///
/// {@category Tasks & Concurrency}
abstract class LevitTaskMiddleware {
  /// Creates a task middleware.
  const LevitTaskMiddleware();

  static List<LevitTaskMiddleware> _middlewares = const [];
  static final Map<Object, LevitTaskMiddleware> _middlewaresByToken = {};

  /// Handles one structured task event.
  void onTaskEvent(LevitTaskEvent event);

  /// Registers [middleware] globally, optionally replacing the same [token].
  static T add<T extends LevitTaskMiddleware>(T middleware, {Object? token}) {
    if (token != null) {
      final previous = _middlewaresByToken[token];
      if (identical(previous, middleware)) return middleware;
      if (previous != null) _unregister(previous);
      _middlewaresByToken[token] = middleware;
    }
    if (!_middlewares.contains(middleware)) {
      _middlewares = [..._middlewares, middleware];
    }
    return middleware;
  }

  static bool _unregister(LevitTaskMiddleware middleware) {
    final index = _middlewares.indexOf(middleware);
    if (index < 0) return false;
    _middlewares = List.of(_middlewares)..removeAt(index);
    return true;
  }

  /// Removes [middleware] and any tokens attached to it.
  static bool remove(LevitTaskMiddleware middleware) {
    final removed = _unregister(middleware);
    _middlewaresByToken.removeWhere(
      (_, current) => identical(current, middleware),
    );
    return removed;
  }

  /// Removes the middleware registered for [token].
  static bool removeByToken(Object token) {
    final middleware = _middlewaresByToken.remove(token);
    return middleware != null && _unregister(middleware);
  }

  /// Whether [middleware] is registered.
  static bool contains(LevitTaskMiddleware middleware) =>
      _middlewares.contains(middleware);

  static void _emit(LevitTaskEvent event) {
    // Registration replaces the list, preserving this dispatch even when an
    // observer removes itself or starts another task synchronously.
    for (final middleware in _middlewares) {
      try {
        middleware.onTaskEvent(event);
      } catch (_) {
        // Instrumentation is isolated from application work by design.
      }
    }
  }
}

/// Bridges task transitions from every engine in this isolate to a monitor.
///
/// At application bootstrap call
/// `LevitTaskTelemetry.attach(emit: LevitMonitor.emitCustomEvent)`.
/// Only execution metadata is published; arguments and results stay local.
/// {@category Tasks & Concurrency}
final class LevitTaskTelemetry extends LevitTaskMiddleware {
  final void Function(
      {required String namespace,
      required String name,
      required Map<String, Object?> attributes}) _emit;
  LevitTaskTelemetry._(this._emit);

  // A fresh secret per attachment avoids retaining a lookup table of keys.
  late final crypto.Hmac _mac = _createMac();

  static crypto.Hmac _createMac() {
    final random = math.Random.secure();
    return crypto.Hmac(
        crypto.sha256, List.generate(32, (_) => random.nextInt(256)));
  }

  String _opaque(String domain, String key) =>
      '$domain-${_mac.convert(utf8.encode(jsonEncode([domain, key])))}';

  /// Installs one bridge. Reattaching replaces its destination and rotates
  /// the secret used for sensitive identifiers. Reconnects keep correlation.
  /// Sensitive transitions expose opaque task and owner IDs, engine-generated
  /// execution/group IDs, timing, progress and lifecycle enums. Caller-supplied
  /// correlation IDs are opaque. The emitter receives only the sanitized map.
  static void attach(
      {required void Function(
              {required String namespace,
              required String name,
              required Map<String, Object?> attributes})
          emit}) {
    LevitTaskMiddleware.add(LevitTaskTelemetry._(emit),
        token: LevitTaskTelemetry);
  }

  /// Stops forwarding transitions while leaving other task middleware active.
  static void detach() => LevitTaskMiddleware.removeByToken(LevitTaskTelemetry);

  @override
  void onTaskEvent(LevitTaskEvent event) {
    final private = event.metadata.sensitive;
    String correlation(String kind, String id) =>
        private && (!event._engineGeneratedIds || id == event.taskId)
            ? _opaque(kind, id)
            : id;

    _emit(namespace: 'levit.tasks', name: 'transition', attributes: {
      if (private) 'taskSensitive': true,
      'transition': event.type.name,
      'isolateActivityVersion': 1,
      if (event.isolateStep != null) 'isolateStep': event.isolateStep,
      if (event.isolateDuration != null)
        'isolateDurationUs': event.isolateDuration!.inMicroseconds,
      if (event.isolateOutcome != null)
        'isolateOutcome': event.isolateOutcome!.name,
      'taskId': private ? _opaque('task', event.taskId) : event.taskId,
      'executionId': correlation('execution', event.executionId),
      'ownerPath':
          private ? _opaque('owner', event.ownerPath) : event.ownerPath,
      if (event.groupId != null)
        'groupId': correlation('group', event.groupId!),
      if (event.parentGroupId != null)
        'parentGroupId': correlation('group', event.parentGroupId!),
      'phase': event.phase.name,
      'attempt': event.attempt,
      'maxRetries': event.maxRetries,
      'timestamp': event.timestamp.toUtc().toIso8601String(),
      'queuedAt': event.queuedAt.toUtc().toIso8601String(),
      if (event.startedAt != null)
        'startedAt': event.startedAt!.toUtc().toIso8601String(),
      if (event.finishedAt != null)
        'finishedAt': event.finishedAt!.toUtc().toIso8601String(),
      if (event.runDuration != null)
        'runDurationUs': event.runDuration!.inMicroseconds,
      if (event.queueDuration != null)
        'queueDurationUs': event.queueDuration!.inMicroseconds,
      if (event.retryIn != null) 'retryInUs': event.retryIn!.inMicroseconds,
      if (event.progress != null) 'progress': event.progress,
      if (event.outcome != null) 'outcome': event.outcome!.name,
      if (event.skipReason != null) 'skipReason': event.skipReason!.name,
      if (event.cancellationReason != null)
        'cancellationReason': event.cancellationReason!.kind.name,
    });
  }
}

/// How a submitted task related to existing work for the same logical task ID.
///
/// {@category Tasks & Concurrency}
enum LevitTaskSubmissionDisposition {
  /// Admitted as a fresh independent execution.
  admitted,

  /// Attached to an existing in-flight execution under [LevitTaskConflictPolicy.join].
  joined,

  /// Ignored under [LevitTaskConflictPolicy.drop].
  dropped,

  /// Replaced prior outstanding execution(s) under [LevitTaskConflictPolicy.restart].
  restarted,

  /// Replaced an already-queued trailing execution under
  /// [LevitTaskConflictPolicy.coalesceLatest].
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
  final Future<T> result;

  /// Observes every terminal state without throwing.
  late final Future<LevitTaskResult<T>> outcome =
      _observedResult.then<LevitTaskResult<T>>(
    LevitTaskSuccess<T>.new,
    onError: (Object error, StackTrace stack) => switch (error) {
      LevitTaskSupersededException() => LevitTaskSuperseded<T>(),
      LevitTaskCancelledException(:final reason) =>
        LevitTaskCancelled<T>(reason),
      LevitTaskDroppedException() => LevitTaskDropped<T>(),
      _ => LevitTaskFailure<T>(error, stack),
    },
  );

  final void Function() _cancel;
  final LevitDisposalFailure? Function()? _takeCleanupFailure;
  final _TaskExecution? _execution;

  Future<T> get _observedResult {
    _execution?.resultObserved = true;
    return result;
  }

  // Skipped submissions have no execution and nothing to report.
  Future<T> get _scheduledResult => switch (_execution) {
        final execution? => _ScheduledResult<T>(result, execution),
        null => result,
      };

  LevitTaskExecution._({
    required this.taskId,
    required this.executionId,
    required this.disposition,
    required this.result,
    required void Function() cancel,
    LevitDisposalFailure? Function()? takeCleanupFailure,
    _TaskExecution? execution,
  })  : _cancel = cancel,
        _execution = execution,
        _takeCleanupFailure = takeCleanupFailure {
    // A handle may be observed through outcome later. Mark the source handled
    // immediately, without eagerly allocating an unused outcome future/value.
    // ignore() retains the result/error for later result and outcome listeners.
    result.ignore();
  }

  /// Cooperatively cancels this execution.
  void cancel() => _cancel();
}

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
  final LevitTaskMetadata metadata;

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
  factory LevitTaskExecutionSummary.fromEvent(LevitTaskEvent event) {
    return LevitTaskExecutionSummary(
      taskId: event.taskId,
      executionId: event.executionId,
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
      startedAt: event.startedAt,
      finishedAt: event.finishedAt,
      queueDuration: event.queueDuration,
      runDuration: event.runDuration,
      progress: event.progress ?? 0,
      outcome: event.outcome,
      error: event.error,
      stackTrace: event.stackTrace,
    );
  }

  /// Returns an updated summary incorporating [event] while preserving earlier
  /// timestamps, durations, progress, and outcome when omitted in [event].
  LevitTaskExecutionSummary apply(LevitTaskEvent event) {
    return LevitTaskExecutionSummary(
      taskId: taskId,
      executionId: executionId,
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
      startedAt: event.startedAt ?? startedAt,
      finishedAt: event.finishedAt ?? finishedAt,
      queueDuration: event.queueDuration ?? queueDuration,
      runDuration: event.runDuration ?? runDuration,
      progress: event.progress ?? progress,
      outcome: event.outcome ?? outcome,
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
  late final LxComputed<bool> hasBlockingTasks = (() {
    final summaries = executions.value;
    if (summaries is _TaskExecutions) return summaries._blocking != 0;
    return summaries.values.any(
      (summary) =>
          summary.phase != LevitTaskPhase.completed &&
          summary.metadata.blocksUserInteraction,
    );
  }).lx.named('hasBlockingTasks');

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
    hasBlockingTasks.close();
    executions.close();
  }
}

/// Interface for task result caching.
///
/// Ships with [LevitTaskCacheProvider.inMemory] for in-memory caching. Custom
/// or persistent storage adapters can implement this interface.
///
/// {@category Tasks & Concurrency}
abstract class LevitTaskCacheProvider {
  /// Base constructor.
  const LevitTaskCacheProvider();

  /// Writes [data] to the cache under [key].
  Future<void> write(String key, Map<String, dynamic> data);

  /// Reads cached data for [key]. Returns `null` if not found.
  Future<Map<String, dynamic>?> read(String key);

  /// Deletes cached data for [key].
  Future<void> delete(String key);

  /// Creates a default in-memory [LevitTaskCacheProvider] with LRU eviction.
  ///
  /// [maxEntries] defaults to `512` and must be at least `1` (throws a
  /// [RangeError] otherwise). Nested `Map` and `List` values are deep-cloned
  /// on both [write] and [read] so caller mutations cannot corrupt cached
  /// entries.
  factory LevitTaskCacheProvider.inMemory({int maxEntries}) =
      _InMemoryTaskCacheProvider;
}

/// A default in-memory implementation of [LevitTaskCacheProvider].
class _InMemoryTaskCacheProvider implements LevitTaskCacheProvider {
  _InMemoryTaskCacheProvider({this.maxEntries = 512}) {
    if (maxEntries < 1) {
      throw RangeError.value(maxEntries, 'maxEntries', 'Must be at least 1.');
    }
  }

  final int maxEntries;
  final Map<String, Map<String, dynamic>> _cache = {};

  static dynamic _cloneValue(dynamic value) {
    if (value is Map) {
      return <String, dynamic>{
        for (final entry in value.entries)
          entry.key.toString(): _cloneValue(entry.value),
      };
    }
    if (value is List) {
      return [for (final item in value) _cloneValue(item)];
    }
    return value;
  }

  @override
  Future<void> write(String key, Map<String, dynamic> data) async {
    _cache.remove(key);
    while (_cache.length >= maxEntries) {
      _cache.remove(_cache.keys.first);
    }
    _cache[key] = _cloneValue(data) as Map<String, dynamic>;
  }

  @override
  Future<Map<String, dynamic>?> read(String key) async {
    final stored = _cache.remove(key);
    if (stored == null) return null;
    _cache[key] = stored;
    return _cloneValue(stored) as Map<String, dynamic>;
  }

  @override
  Future<void> delete(String key) async {
    _cache.remove(key);
  }
}

/// Configuration for caching a task's result.
///
/// Reads bypass the cache during writes to the same provider object and key.
/// Within one isolate, the last writer to finish reconciles the newest
/// payload or removes a cancelled result. Writes remain best effort.
///
/// {@category Tasks & Concurrency}
class LevitTaskCachePolicy<T> {
  /// Unique key for the cached result.
  ///
  /// When `null`, root-group tasks use the logical task ID directly, while
  /// tasks in a child [LevitTaskGroup] scope the key as
  /// `'${group.id}::$taskId'`.
  final String? key;

  /// Time-to-live for the cached result.
  final Duration ttl;

  /// Function to serialize the task result to JSON.
  final Map<String, dynamic> Function(T value) toJson;

  /// Function to deserialize the task result from JSON.
  final T Function(Map<String, dynamic> json) fromJson;

  /// Creates a caching policy.
  const LevitTaskCachePolicy({
    this.key,
    required this.ttl,
    required this.toJson,
    required this.fromJson,
  });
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
  final LevitTaskMetadata metadata;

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
    this.metadata = LevitTaskMetadata.none,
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
    LevitTaskMetadata? metadata,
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
