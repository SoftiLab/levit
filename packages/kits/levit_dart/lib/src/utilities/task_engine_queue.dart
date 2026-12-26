part of '../kit_library.dart';

enum _TaskExecutionState { queued, running, completed }

enum _IsolateTaskMessage {
  cancellationPort,
  cancelled,
  progress,
  success,
  error,
}

class _TaskExecutionConfig {
  // Coalescing replaces the configuration, including the submitter context.
  final Zone zone = Zone.current;
  FutureOr<dynamic> Function(LevitTaskContext context) task;
  LevitTaskPriority priority;
  LevitRetryPolicy? retryPolicy;
  LevitTaskGroup group;
  DateTime? deadline;
  void Function(Object, StackTrace)? onError;
  dynamic cachePolicy;
  void Function()? onStart;
  void Function(dynamic result)? onSuccess;
  void Function(double progress)? onProgress;
  void Function()? onCancel;
  void Function(LevitTaskEvent event)? onEvent;
  LevitTaskMeta metadata;

  _TaskExecutionConfig({
    required this.task,
    required this.priority,
    required this.retryPolicy,
    required this.group,
    required this.deadline,
    required this.onError,
    required this.cachePolicy,
    required this.onStart,
    required this.onSuccess,
    required this.onProgress,
    required this.onCancel,
    required this.onEvent,
    required this.metadata,
  });
}

class _TaskExecution {
  final String taskId;
  final Object schedulingKey;
  Timer? deadlineTimer;
  final String executionId;
  final String ownerPath;
  final DateTime queuedAt;
  final Completer<dynamic> completer = Completer<dynamic>();
  final _LevitTaskCancellation cancellation = _LevitTaskCancellation();

  _TaskExecutionConfig config;
  _TaskExecutionState state = _TaskExecutionState.queued;
  DateTime? startedAt;
  int attempt = 0;
  double progress = 0;
  bool detachedByRestart = false;
  bool inPriorityQueue = false;
  LevitTaskSkipReason? cancellationReason;
  LevitDisposalFailure? cleanupFailure;

  LxExecutionContext? reactiveContext;

  // Also stands for this execution as the owner of what it triggers.
  late final _Leaf leaf = _Leaf(this);

  // Whether a failure still needs a destination other than its future.
  bool failureHandled = false;
  bool resultObserved = false;

  // Callbacks run beside the task body, which never waits for them.
  void callback(void Function() run) => LxSpi.runTriggered(leaf, run);

  _TaskExecution({
    required this.taskId,
    required this.schedulingKey,
    required this.executionId,
    required this.ownerPath,
    required this.queuedAt,
    required this.config,
  });
}

// The future returned by schedule-style calls. Unlike a [LevitTaskExecution]
// handle, it is the only place a failure can surface, so a failure that nobody
// observes or handles reaches the zone. Cancellation is not a failure.
final class _ScheduledResult<T> implements Future<T> {
  _ScheduledResult(this._result, this._execution) {
    _result.then<void>((_) {}, onError: (Object error, StackTrace stackTrace) {
      if (_execution.resultObserved ||
          _execution.failureHandled ||
          // Child groups report the failures of their tasks themselves.
          !_execution.config.group._root ||
          error is LevitTaskCancelledException) {
        return;
      }
      // Joined callers share one failure.
      _execution.resultObserved = true;
      Zone.current.handleUncaughtError(error, stackTrace);
    });
  }

  final Future<T> _result;
  final _TaskExecution _execution;

  Future<T> get _observed {
    _execution.resultObserved = true;
    return _result;
  }

  @override
  Stream<T> asStream() => _observed.asStream();

  @override
  Future<T> catchError(Function onError, {bool Function(Object error)? test}) =>
      _observed.catchError(onError, test: test);

  @override
  Future<R> then<R>(FutureOr<R> Function(T value) onValue,
          {Function? onError}) =>
      _observed.then(onValue, onError: onError);

  @override
  Future<T> timeout(Duration timeLimit, {FutureOr<T> Function()? onTimeout}) =>
      _observed.timeout(timeLimit, onTimeout: onTimeout);

  @override
  Future<T> whenComplete(FutureOr<void> Function() action) =>
      _observed.whenComplete(action);
}

class _TaskGroup {
  _TaskGroup(this.key);

  final Object key;
  _TaskExecution? coalescedTail;

  // Most keys have only one execution. Allocate a FIFO only on contention.
  _TaskExecution? head;
  ListQueue<_TaskExecution>? _waiting;

  void add(_TaskExecution execution) {
    if (head == null) {
      head = execution;
    } else {
      (_waiting ??= ListQueue<_TaskExecution>()).add(execution);
    }
  }

  void remove(_TaskExecution execution) {
    final waiting = _waiting;
    if (identical(head, execution)) {
      head =
          waiting != null && waiting.isNotEmpty ? waiting.removeFirst() : null;
    } else {
      waiting?.remove(execution);
    }
    if (identical(coalescedTail, execution)) coalescedTail = null;
  }

  List<_TaskExecution> snapshot() =>
      [if (head case final first?) first, ...?_waiting];

  _TaskExecution? get latest {
    final waiting = _waiting;
    return waiting != null && waiting.isNotEmpty ? waiting.last : head;
  }
}

Queue<_TaskExecution> _queueForPriority({
  required LevitTaskPriority priority,
  required Queue<_TaskExecution> highPriorityQueue,
  required Queue<_TaskExecution> normalPriorityQueue,
  required Queue<_TaskExecution> lowPriorityQueue,
}) {
  return switch (priority) {
    LevitTaskPriority.high => highPriorityQueue,
    LevitTaskPriority.normal => normalPriorityQueue,
    LevitTaskPriority.low => lowPriorityQueue,
  };
}
