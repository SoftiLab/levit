part of '../kit_library.dart';

final _taskEngines = Expando<LevitTaskEngine>();

LevitTaskEngine _resolveTasksEngine(
  LevitController controller, {
  required int maxConcurrentTasks,
  LevitTaskCacheProvider? cacheProvider,
  void Function(Object error, StackTrace stackTrace)? onTaskError,
  void Function(LevitTaskEvent event)? onTaskEvent,
  bool reconfigure = false,
}) {
  var engine = _taskEngines[controller];
  if (engine == null) {
    final created = controller.own(
      LevitTaskEngine(
        maxConcurrent: maxConcurrentTasks,
        cacheProvider: cacheProvider,
        onTaskError: onTaskError,
        onTaskEvent: onTaskEvent,
        ownerPath: controller.ownerPath,
      ),
    );
    _taskEngines[controller] = created;
    return created;
  }

  if (reconfigure) {
    engine.config(
      maxConcurrent: maxConcurrentTasks,
      cacheProvider: cacheProvider,
      onTaskError: onTaskError,
      onTaskEvent: onTaskEvent,
      ownerPath: controller.ownerPath,
    );
  }

  return engine;
}

LevitTaskEngine _tasksEngineFor(
  LevitController controller, {
  required int maxConcurrentTasks,
  LevitTaskCacheProvider? cacheProvider,
  void Function(Object error, StackTrace stackTrace)? onTaskError,
  void Function(LevitTaskEvent event)? onTaskEvent,
}) {
  if (controller.isClosing || controller.isClosed) {
    throw StateError('taskEngine accessed after the controller was closed.');
  }

  return _resolveTasksEngine(
    controller,
    maxConcurrentTasks: maxConcurrentTasks,
    cacheProvider: cacheProvider,
    onTaskError: onTaskError,
    onTaskEvent: onTaskEvent,
  );
}

Future<void> _drainTaskEngineBeforeClose(
  LevitController controller,
  FutureOr<void> Function() superOnBeforeClose,
) async {
  final failures = <LevitDisposalFailure>[];
  Future<void> runStep(Object resource, FutureOr<void> Function() step) async {
    try {
      await step();
    } on LevitDisposalException catch (error) {
      failures.addAll(error.failures);
    } catch (error, stackTrace) {
      failures.add(
        LevitDisposalFailure(
          resource: resource,
          error: error,
          stackTrace: stackTrace,
        ),
      );
    }
  }

  final engine = _taskEngines[controller];
  if (engine != null) await runStep(engine, engine.dispose);
  await runStep(controller, superOnBeforeClose);
  if (failures.isNotEmpty) throw LevitDisposalException.aggregate(failures);
}

typedef _TrackedTaskSubmission<T> = ({
  String taskId,
  LevitTaskMeta metadata,
  void Function(LevitTaskEvent event) onEvent,
  void Function(T result) onSuccess,
  void Function(Object error, StackTrace stackTrace) onFailure,
  void Function() onCancel,
});

/// Adds named task execution, conflict policies, retries, cancellation, and
/// lazy reactive task state to a [LevitController].
///
/// Reactive projections ([tasks], [isBusy], [hasBlockingTasks], and
/// [totalProgress]) are allocated lazily on first access, so controllers that
/// run background tasks without exposing UI task state pay zero reactive
/// allocation or listener overhead. This controller owns the projections
/// even when another controller first reads them. Recording task history
/// never subscribes the submitting computation to the history.
///
/// The owned [taskEngine] drains and disposes in [onBeforeClose] before other
/// owned resources close. Subclasses overriding [onInit] or [onBeforeClose]
/// must delegate to `super` (`super.onInit()` and `await super.onBeforeClose()`).
///
/// To reference advanced task types such as `LevitTaskEngine`,
/// `LevitTaskGroup`, or `LevitTaskCachePolicy` directly, import
/// `package:levit_dart/tasks.dart` (or `package:levit/tasks.dart` /
/// `package:levit_flutter/tasks.dart`).
///
/// ```dart
/// class ReportsController extends LevitController with LevitTasksMixin {
///   Future<String> generateReport() => runTask<String>(
///     (ctx) async {
///       ctx.reportProgress(0.5);
///       ctx.throwIfCancelled();
///       return await api.buildReport();
///     },
///     id: 'report',
///     conflictPolicy: LevitTaskPolicy.restart,
///     retryPolicy: LevitRetryPolicy(
///       maxRetries: 2,
///       shouldRetry: (error, _) => error is TimeoutException,
///     ),
///   );
/// }
/// ```
///
/// {@category Tasks & Concurrency}
mixin LevitTasksMixin on LevitController {
  /// The controller-owned task engine.
  ///
  /// Throws a [StateError] if accessed while this controller is closing or
  /// after it is closed.
  LevitTaskEngine get taskEngine => _tasksEngineFor(
        this,
        maxConcurrentTasks: maxConcurrentTasks,
        cacheProvider: taskCacheProvider,
        onTaskError: onTaskError,
        onTaskEvent: onTaskEvent,
      );

  /// Supervisor boundary (`taskEngine.rootGroup`) for independent workflows
  /// owned by this controller.
  LevitTaskGroup get taskGroup => taskEngine.rootGroup;

  /// Maximum number of concurrent task executions.
  int get maxConcurrentTasks => 8;

  /// Target cap on the total number of entries retained in [tasks].
  ///
  /// When adding a new logical task ID at or above this limit, at most one
  /// oldest completed entry is evicted.
  int get maxTaskHistory => 50;

  /// Optional custom task cache provider. Defaults to an in-memory cache.
  LevitTaskCacheProvider? get taskCacheProvider => null;

  /// Optional delay before terminal entries are removed.
  Duration? get autoCleanupDelay => null;

  void Function(Object error, StackTrace stackTrace)? _onTaskError;

  /// Optional default error handler for terminal task failures in this controller.
  void Function(Object error, StackTrace stackTrace)? get onTaskError =>
      _onTaskError;

  /// Optional controller-local task event observer.
  void Function(LevitTaskEvent event)? get onTaskEvent => null;

  /// Updates the default error handler and reconfigures the active [taskEngine]
  /// if already initialized.
  set onTaskError(void Function(Object, StackTrace)? value) {
    _onTaskError = value;
    _taskEngines[this]?.config(onTaskError: value);
  }

  _TaskHistory? _records;
  _TaskHistory get _history => _records ??= _TaskHistory(this);
  late final _projections = _TaskProjections(this, _history);

  /// Latest execution details keyed by logical task ID.
  ///
  /// Lazily allocated on first access and marked sensitive because its keys can
  /// include private task identifiers. Throws a [StateError] if first accessed
  /// after this controller is closed.
  LxMap<String, LevitTaskDetails> get tasks => _projections.tasks;

  /// Weighted progress (`0.0` to `1.0`) across all retained tasks.
  ///
  /// Computes the weighted average where [LxSuccess] contributes `1.0`,
  /// [LxWaiting] contributes its `progress`, and other statuses contribute
  /// `0.0` (returns `0.0` when total weight is `0`). Lazily allocated on first
  /// access. Throws a [StateError] if accessed after this controller is closed.
  LxComputed<double> get totalProgress => _projections.totalProgress;

  /// Whether any execution across groups is queued, running, or waiting to retry.
  ///
  /// Lazily allocated on first access. Throws a [StateError] if accessed after
  /// this controller is closed.
  LxComputed<bool> get isBusy => _projections.isBusy;

  /// Whether any active task is marked as blocking user interaction.
  ///
  /// Lazily allocated on first access. Throws a [StateError] if accessed after
  /// this controller is closed.
  LxComputed<bool> get hasBlockingTasks => _projections.hasBlockingTasks;

  /// Returns the latest details for logical [id].
  LevitTaskDetails? taskDetails(String id) => _projections.taskDetails(id);

  /// Returns the latest status for [id], or an idle status when absent.
  LxStatus<T> taskStatus<T>(String id) => _projections.taskStatus<T>(id);

  /// Whether logical [id] is queued, running, or waiting to retry.
  bool isTaskRunning(String id) => _projections.isTaskRunning(id);

  /// Latest progress for logical [id].
  double taskProgress(String id) => _projections.taskProgress(id);

  /// Whether matching tasks contain any queued, running, or retry-waiting work.
  bool isBusyWhere({String? category, bool? blocksUserInteraction}) =>
      _projections.isBusyWhere(
          category: category, blocksUserInteraction: blocksUserInteraction);

  /// Weighted progress across tasks matching category/blocking filters.
  double progressWhere({String? category, bool? blocksUserInteraction}) =>
      _projections.progressWhere(
          category: category, blocksUserInteraction: blocksUserInteraction);

  @override
  void onInit() {
    super.onInit();
    _resolveTasksEngine(
      this,
      maxConcurrentTasks: maxConcurrentTasks,
      cacheProvider: taskCacheProvider,
      onTaskError: onTaskError,
      onTaskEvent: onTaskEvent,
      reconfigure: true,
    );
  }

  /// Executes [task] and tracks the latest execution for its logical [id].
  ///
  /// [weight] must be finite and non-negative (defaults to `1.0`); throws a
  /// [RangeError] otherwise. Joined and dropped submissions preserve the
  /// existing [tasks] entry without overwriting it. Cancellation reverts the
  /// status to [LxIdle] while retaining the last successful value. A restart
  /// immediately takes over the visible status, even if the superseded
  /// execution keeps running during cancellation.
  ///
  /// A failure is always recorded in [tasks]. If it also has no [onError] or
  /// [onTaskError] handler and nobody listens to the returned [Future], it is
  /// reported to the current [Zone] as well.
  ///
  /// If both [metadata] and [debugName] are supplied, [metadata] takes
  /// precedence.
  Future<T> runTask<T>(
    FutureOr<T> Function(LevitTaskContext context) task, {
    String? id,
    LevitTaskPriority priority = LevitTaskPriority.normal,
    LevitTaskPolicy conflictPolicy = LevitTaskPolicy.reject,
    LevitRetryPolicy? retryPolicy,
    LevitTaskGroup? group,
    DateTime? deadline,
    double weight = 1.0,
    void Function(Object error, StackTrace stackTrace)? onError,
    LevitTaskCachePolicy<T>? cachePolicy,
    LevitTaskMeta? metadata,
    String? debugName,
  }) {
    return _runTrackedTask<T>(
      id: id,
      priority: priority,
      weight: weight,
      onError: onError,
      metadata: metadata,
      debugName: debugName,
      submit: (submission) => taskEngine.submit<T>(
        task,
        id: submission.taskId,
        priority: priority,
        conflictPolicy: conflictPolicy,
        retryPolicy: retryPolicy,
        group: group,
        deadline: deadline,
        cachePolicy: cachePolicy,
        metadata: submission.metadata,
        onEvent: submission.onEvent,
        onSuccess: submission.onSuccess,
        onError: submission.onFailure,
        onCancel: submission.onCancel,
      ),
    );
  }

  /// Runs a keyed [task] under [LevitTaskPolicy.restart], cancelling
  /// any in-flight execution for [id].
  Future<T> runLatest<T>(
    String id,
    FutureOr<T> Function(LevitTaskContext context) task, {
    LevitTaskPriority priority = LevitTaskPriority.normal,
    LevitRetryPolicy? retryPolicy,
    LevitTaskGroup? group,
    DateTime? deadline,
    double weight = 1.0,
    void Function(Object error, StackTrace stackTrace)? onError,
    LevitTaskCachePolicy<T>? cachePolicy,
    LevitTaskMeta? metadata,
    String? debugName,
  }) =>
      runTask<T>(
        task,
        id: id,
        priority: priority,
        conflictPolicy: LevitTaskPolicy.restart,
        retryPolicy: retryPolicy,
        group: group,
        deadline: deadline,
        weight: weight,
        onError: onError,
        cachePolicy: cachePolicy,
        metadata: metadata,
        debugName: debugName,
      );

  /// Runs a keyed [task] under [LevitTaskPolicy.restart] and returns `null`
  /// instead of throwing when superseded or cancelled.
  ///
  /// Ideal for UI-driven refresh or search actions where cancelling an earlier
  /// request is expected behavior.
  Future<T?> runLatestOrNull<T>(
    String id,
    FutureOr<T> Function(LevitTaskContext context) task, {
    LevitTaskPriority priority = LevitTaskPriority.normal,
    LevitRetryPolicy? retryPolicy,
    LevitTaskGroup? group,
    DateTime? deadline,
    double weight = 1.0,
    void Function(Object error, StackTrace stackTrace)? onError,
    LevitTaskCachePolicy<T>? cachePolicy,
    LevitTaskMeta? metadata,
    String? debugName,
  }) async {
    try {
      return await runLatest<T>(
        id,
        task,
        priority: priority,
        retryPolicy: retryPolicy,
        group: group,
        deadline: deadline,
        weight: weight,
        onError: onError,
        cachePolicy: cachePolicy,
        metadata: metadata,
        debugName: debugName,
      );
    } on LevitTaskCancelledException {
      return null;
    }
  }

  /// Runs a keyed [task] under [LevitTaskPolicy.drop], dropping new
  /// submissions while [id] is already active.
  Future<T> runDrop<T>(
    String id,
    FutureOr<T> Function(LevitTaskContext context) task, {
    LevitTaskPriority priority = LevitTaskPriority.normal,
    LevitRetryPolicy? retryPolicy,
    LevitTaskGroup? group,
    DateTime? deadline,
    double weight = 1.0,
    void Function(Object error, StackTrace stackTrace)? onError,
    LevitTaskCachePolicy<T>? cachePolicy,
    LevitTaskMeta? metadata,
    String? debugName,
  }) =>
      runTask<T>(
        task,
        id: id,
        priority: priority,
        conflictPolicy: LevitTaskPolicy.drop,
        retryPolicy: retryPolicy,
        group: group,
        deadline: deadline,
        weight: weight,
        onError: onError,
        cachePolicy: cachePolicy,
        metadata: metadata,
        debugName: debugName,
      );

  /// Runs a keyed [task] under [LevitTaskPolicy.enqueue], queuing new
  /// submissions behind active executions for [id].
  Future<T> runQueued<T>(
    String id,
    FutureOr<T> Function(LevitTaskContext context) task, {
    LevitTaskPriority priority = LevitTaskPriority.normal,
    LevitRetryPolicy? retryPolicy,
    LevitTaskGroup? group,
    DateTime? deadline,
    double weight = 1.0,
    void Function(Object error, StackTrace stackTrace)? onError,
    LevitTaskCachePolicy<T>? cachePolicy,
    LevitTaskMeta? metadata,
    String? debugName,
  }) =>
      runTask<T>(
        task,
        id: id,
        priority: priority,
        conflictPolicy: LevitTaskPolicy.enqueue,
        retryPolicy: retryPolicy,
        group: group,
        deadline: deadline,
        weight: weight,
        onError: onError,
        cachePolicy: cachePolicy,
        metadata: metadata,
        debugName: debugName,
      );

  /// Runs a keyed [task] under [LevitTaskPolicy.join], sharing the result of
  /// any already-running execution for [id].
  Future<T> runJoin<T>(
    String id,
    FutureOr<T> Function(LevitTaskContext context) task, {
    LevitTaskPriority priority = LevitTaskPriority.normal,
    LevitRetryPolicy? retryPolicy,
    LevitTaskGroup? group,
    DateTime? deadline,
    double weight = 1.0,
    void Function(Object error, StackTrace stackTrace)? onError,
    LevitTaskCachePolicy<T>? cachePolicy,
    LevitTaskMeta? metadata,
    String? debugName,
  }) =>
      runTask<T>(
        task,
        id: id,
        priority: priority,
        conflictPolicy: LevitTaskPolicy.join,
        retryPolicy: retryPolicy,
        group: group,
        deadline: deadline,
        weight: weight,
        onError: onError,
        cachePolicy: cachePolicy,
        metadata: metadata,
        debugName: debugName,
      );

  /// Runs a keyed [task] under [LevitTaskPolicy.coalesceLatest], letting the
  /// current execution finish and coalescing subsequent calls into at most one
  /// trailing run for [id].
  Future<T> runCoalesceLatest<T>(
    String id,
    FutureOr<T> Function(LevitTaskContext context) task, {
    LevitTaskPriority priority = LevitTaskPriority.normal,
    LevitRetryPolicy? retryPolicy,
    LevitTaskGroup? group,
    DateTime? deadline,
    double weight = 1.0,
    void Function(Object error, StackTrace stackTrace)? onError,
    LevitTaskCachePolicy<T>? cachePolicy,
    LevitTaskMeta? metadata,
    String? debugName,
  }) =>
      runTask<T>(
        task,
        id: id,
        priority: priority,
        conflictPolicy: LevitTaskPolicy.coalesceLatest,
        retryPolicy: retryPolicy,
        group: group,
        deadline: deadline,
        weight: weight,
        onError: onError,
        cachePolicy: cachePolicy,
        metadata: metadata,
        debugName: debugName,
      );

  /// Executes a top-level or static isolate [task] with [input] through
  /// [runTask] and [LevitTaskContext.offload].
  ///
  /// Both [input] and the return value [T] must be sendable across isolate
  /// boundaries. See [runTask] for parameter and state-tracking semantics.
  Future<T> runIsolateTask<I, T>(
    LevitIsolateTask<I, T> task,
    I input, {
    String? id,
    LevitTaskPriority priority = LevitTaskPriority.normal,
    LevitTaskPolicy conflictPolicy = LevitTaskPolicy.reject,
    LevitRetryPolicy? retryPolicy,
    LevitTaskGroup? group,
    DateTime? deadline,
    double weight = 1.0,
    void Function(Object error, StackTrace stackTrace)? onError,
    LevitTaskCachePolicy<T>? cachePolicy,
    LevitTaskMeta? metadata,
    String? debugName,
  }) {
    return runTask<T>(
      (ctx) => ctx.offload(task, input),
      id: id,
      priority: priority,
      conflictPolicy: conflictPolicy,
      retryPolicy: retryPolicy,
      group: group,
      deadline: deadline,
      weight: weight,
      onError: onError,
      cachePolicy: cachePolicy,
      metadata: metadata,
      debugName: debugName,
    );
  }

  Future<T> _runTrackedTask<T>({
    required String? id,
    required LevitTaskPriority priority,
    required double weight,
    required void Function(Object error, StackTrace stackTrace)? onError,
    required LevitTaskMeta? metadata,
    required String? debugName,
    required LevitTaskExecution<T> Function(_TrackedTaskSubmission<T>) submit,
  }) {
    if (!weight.isFinite || weight < 0) {
      throw RangeError.value(weight, 'weight');
    }

    final taskId = id ?? LevitTaskEngine._generateTaskId();
    final taskMetadata = metadata ??
        (debugName == null
            ? LevitTaskMeta.none
            : LevitTaskMeta(debugName: debugName));
    LevitTaskEvent? latestEvent;
    String? executionId;
    LxStatus<dynamic> Function(LxStatus<dynamic> previous)? pendingStatus;
    double? pendingProgress;
    final execution = submit((
      taskId: taskId,
      metadata: taskMetadata,
      onEvent: (event) {
        executionId ??= event.executionId;
        latestEvent = event;
        final statusUpdate = pendingStatus;
        final progressUpdate = pendingProgress;
        pendingStatus = null;
        pendingProgress = null;
        _history.apply(
          event,
          statusOverride: statusUpdate,
          progressOverride: progressUpdate,
        );
      },
      onSuccess: (result) {
        pendingStatus = (_) => LxSuccess<T>(result);
        pendingProgress = 1;
      },
      onFailure: (error, stackTrace) {
        final handler = onError ?? this.onTaskError;
        if (handler != null) {
          final idForUpdate = executionId;
          if (idForUpdate != null) {
            _history.update(taskId, idForUpdate, (current) {
              return current.copyWith(
                status: LxError<dynamic>.fromPrevious(
                  error,
                  stackTrace,
                  current.status,
                ),
              );
            });
          }
          handler(error, stackTrace);
        } else {
          pendingStatus =
              (prev) => LxError<dynamic>.fromPrevious(error, stackTrace, prev);
          // Recording the status does not mean that anybody looks at it.
          taskEngine._executions[executionId]?.resultState.failureHandled =
              false;
        }
      },
      onCancel: () {
        pendingStatus = LxIdle<dynamic>.fromPrevious;
      },
    ));
    executionId ??= execution.executionId;

    if (execution.disposition == LevitTaskSubmissionDisposition.joined ||
        execution.disposition == LevitTaskSubmissionDisposition.dropped) {
      return execution._scheduledResult;
    }

    _history.record(
      taskId: taskId,
      execution: execution,
      initialEvent: latestEvent,
      metadata: taskMetadata,
      priority: priority,
      weight: weight,
    );
    return execution._scheduledResult;
  }

  /// Clears tracked state and cancels outstanding executions for [id].
  void clearTask(String id) {
    _history.forget(id);
    if (!isClosed) {
      cancelTask(id);
    } else {
      _taskEngines[this]?.cancel(id);
    }
  }

  /// Clears terminal history without cancelling active work in other groups.
  void clearCompleted() => _history.clearCompleted();

  /// Cancels all outstanding executions for logical [id].
  void cancelTask(String id) => taskEngine.cancel(id);

  /// Cancels all outstanding controller tasks.
  void cancelAllTasks() => taskEngine.cancelAll();

  @override
  FutureOr<void> onBeforeClose() {
    _records?.cancelTimers();
    return _drainTaskEngineBeforeClose(this, () => super.onBeforeClose());
  }
}
