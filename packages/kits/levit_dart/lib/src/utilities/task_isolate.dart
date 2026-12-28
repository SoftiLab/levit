part of '../kit_library.dart';

enum _IsolateTaskMessage {
  cancellationPort,
  cancelled,
  progress,
  success,
  error,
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

Future<T> _runInTaskIsolate<I, T>({
  required LevitIsolateTask<I, T> task,
  required I input,
  required LevitTaskContext context,
  required void Function() onStarted,
  double progressStart = 0,
  double progressEnd = 1,
}) async {
  context.throwIfCancelled();
  final events = createIsolateReceivePort();
  final exited = Completer<void>();
  final result = Completer<T>()..future.ignore();
  LevitIsolateSendPort? cancellationPort;

  LevitTaskCancellationReason? stopReason;
  void cancelIsolate(LevitTaskCancellationReason reason) {
    stopReason ??= reason;
    cancellationPort?.send(stopReason);
  }

  context._cancellation._cancelIsolate = cancelIsolate;

  late final StreamSubscription<dynamic> eventSubscription;

  void completeError(Object error, StackTrace stackTrace) {
    if (!result.isCompleted) result.completeError(error, stackTrace);
  }

  eventSubscription = events.listen((dynamic raw) {
    if (raw == null) {
      if (!exited.isCompleted) exited.complete();
      if (!result.isCompleted) {
        completeError(
          StateError('Task isolate exited without a result.'),
          StackTrace.current,
        );
      }
      return;
    }
    if (raw is List<dynamic>) {
      final errText = raw.isNotEmpty ? raw[0].toString() : 'Isolate error';
      final stackText =
          raw.length > 1 && raw[1] != null ? raw[1].toString() : '';
      completeError(
        createIsolateRemoteError(errText, stackText),
        StackTrace.fromString(stackText),
      );
      return;
    }
    final message = raw as (Object, Object?);
    switch (message.$1) {
      case _IsolateTaskMessage.cancellationPort:
        final port = message.$2! as LevitIsolateSendPort;
        cancellationPort = port;
        if (stopReason != null) port.send(stopReason);
        onStarted();
      case _IsolateTaskMessage.progress:
        if (stopReason == null) {
          final fraction = message.$2! as double;
          context.reportProgress(
              progressStart + fraction * (progressEnd - progressStart));
        }
      case _IsolateTaskMessage.success:
        if (!result.isCompleted) result.complete(message.$2 as T);
      case _IsolateTaskMessage.cancelled:
        completeError(
          LevitTaskCancelledException(
            context.taskId,
            context.executionId,
            reason: stopReason ??
                const LevitTaskCancellationReason(
                  LevitTaskCancellationKind.requested,
                ),
          ),
          StackTrace.current,
        );
      case _IsolateTaskMessage.error:
        final errorParts = message.$2! as (String, String);
        completeError(
          createIsolateRemoteError(errorParts.$1, errorParts.$2),
          StackTrace.fromString(errorParts.$2),
        );
    }
  });
  try {
    await spawnDartIsolate<List<Object?>>(
      _levitTaskIsolateEntry,
      <Object?>[
        task,
        input,
        events.sendPort,
        context.taskId,
        context.executionId,
        context.attempt,
      ],
      onError: events.sendPort,
      onExit: events.sendPort,
      errorsAreFatal: true,
      debugName: context.executionId,
    );
    final T value;
    try {
      value = await result.future;
    } finally {
      await exited.future;
    }
    context.throwIfCancelled();
    return value;
  } finally {
    context._cancellation._cancelIsolate = null;
    await eventSubscription.cancel();
    events.close();
  }
}

void _levitTaskIsolateEntry(List<Object?> message) async {
  final task = message[0] as Function;
  final input = message[1];
  final eventPort = message[2]! as LevitIsolateSendPort;
  final taskId = message[3]! as String;
  final executionId = message[4]! as String;
  final attempt = message[5]! as int;
  final cancellationPort = createIsolateReceivePort();
  final context = LevitIsolateTaskContext._(
    taskId: taskId,
    executionId: executionId,
    attempt: attempt,
    cancellationPort: cancellationPort,
    eventPort: eventPort,
  );
  eventPort.send((
    _IsolateTaskMessage.cancellationPort,
    cancellationPort.sendPort,
  ));

  try {
    final result = await Function.apply(task, [input, context]);
    context.throwIfCancelled();
    eventPort.send((_IsolateTaskMessage.success, result));
  } catch (error, stackTrace) {
    eventPort.send(
      error is LevitTaskCancelledException
          ? (_IsolateTaskMessage.cancelled, null)
          : (
              _IsolateTaskMessage.error,
              (error.toString(), stackTrace.toString()),
            ),
    );
  } finally {
    context._close();
    // The task owns this isolate. A timer or port it left open must not delay
    // its result or keep the owner from closing.
    exitCurrentIsolate();
  }
}
