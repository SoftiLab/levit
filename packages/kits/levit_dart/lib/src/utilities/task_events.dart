part of '../kit_library.dart';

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

  /// Ignored under [LevitTaskPolicy.drop].
  dropped,
}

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
  final LevitTaskMeta metadata;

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
  /// from [type], [metadata] defaults to [LevitTaskMeta.none], [timestamp]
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
    LevitTaskMeta? metadata,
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
        metadata = metadata ?? LevitTaskMeta.none,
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
