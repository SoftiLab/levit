part of 'reactive_library.dart';

/// Performance metrics for an [LxWorker].
///
/// Tracks execution frequency, duration, and error states.
/// Useful for profiling side-effects.
///
/// {@category Reactive State}
class LxWorkerStat {
  /// How many times the worker callback has run.
  final int runCount;

  /// The duration of the last execution.
  final Duration lastDuration;

  /// The cumulative duration of all executions.
  final Duration totalDuration;

  /// The time of the last execution.
  final DateTime? lastRun;

  /// The last error that occurred during execution.
  final Object? error;

  /// Whether the callback is recognized as asynchronous (returns a [Future]).
  final bool isAsync;

  /// Whether an asynchronous callback is currently pending completion.
  final bool isProcessing;

  /// Creates a statistics snapshot.
  const LxWorkerStat({
    this.runCount = 0,
    this.lastDuration = Duration.zero,
    this.totalDuration = Duration.zero,
    this.lastRun,
    this.error,
    this.isAsync = false,
    this.isProcessing = false,
  });

  /// Creates a copy of the statistics with updated fields.
  ///
  /// Passing `null` for [lastRun] or [error] preserves the existing value.
  LxWorkerStat copyWith({
    int? runCount,
    Duration? lastDuration,
    Duration? totalDuration,
    DateTime? lastRun,
    Object? error,
    bool? isAsync,
    bool? isProcessing,
  }) {
    return LxWorkerStat(
      runCount: runCount ?? this.runCount,
      lastDuration: lastDuration ?? this.lastDuration,
      totalDuration: totalDuration ?? this.totalDuration,
      lastRun: lastRun ?? this.lastRun,
      error: error ?? this.error,
      isAsync: isAsync ?? this.isAsync,
      isProcessing: isProcessing ?? this.isProcessing,
    );
  }

  @override
  String toString() {
    return 'LxWorkerStat(runCount: $runCount, lastDuration: $lastDuration, isProcessing: $isProcessing, error: $error)';
  }
}

/// A reactive observer for side-effects.
///
/// [LxWorker] executes a callback whenever a [source] reactive changes.
/// Unlike [LxComputed], it does not produce a derived value; instead it runs an
/// action (such as reloading data, logging, or persisting state).
///
/// ```dart
/// final count = 0.lx;
///
/// final worker = LxWorker(count, (value) => log('Changed: $value'));
/// // Remember to own(worker) in a controller or await worker.dispose().
/// ```
///
/// {@category Reactive State}
class LxWorker<T> extends LxBase<LxWorkerStat>
    with _LxAsyncLifecycle<LxWorkerStat> {
  /// The observed value. This worker borrows its source.
  final LxReadable<T> source;
  final FutureOr<void> Function(T value, LxExecutionContext context) _callback;
  final void Function(Object error, StackTrace stackTrace)? _onError;
  final void Function(Object error, StackTrace stackTrace)? _onProcessingError;
  final bool? _enableMonitoring;

  /// Latest requests cooperative cancellation of earlier callbacks.
  /// Exhaust-latest runs one callback and retains one trailing value.
  final LxAsyncConcurrency concurrency;
  StreamSubscription<T>? _subscription;
  void Function()? _removeListener;
  bool _executionRunning = false;
  bool _trailingExecutionRequested = false;
  late T _trailingValue;

  /// Whether execution statistics ([LxWorkerStat]) are collected for this
  /// worker (inherits `Levit.enableWorkerStats` /
  /// [Lx.enableWorkerStats] when not overridden).
  bool get isMonitoringEnabled => _enableMonitoring ?? Lx.enableWorkerStats;

  /// {@template levit_reactive.worker_params}
  /// Does not fire for the initial value of [source]; runs on subsequent
  /// updates only.
  ///
  /// * [onError]: Handles errors from [LxReadable.stream]. Passing [onError]
  ///   switches observation from synchronous [LxReadable.addListener] to
  ///   asynchronous `stream.listen`.
  /// * [onProcessingError]: Handles errors thrown by the callback (excluding
  ///   [LxCancelledException], which is suppressed). When `null`, synchronous
  ///   callback errors rethrow to the notifier and asynchronous callback
  ///   rejections are routed to [Zone.handleUncaughtError] on [Zone.current].
  ///   Either way the error is also recorded into [LxWorkerStat.error] when
  ///   [isMonitoringEnabled] is `true`; collecting statistics never hides it.
  ///   An error thrown by this handler, or by a listener of the statistics,
  ///   takes the same route and does not stop the worker. After an asynchronous
  ///   callback, once [dispose] has started, it joins the [LxCleanupException].
  /// * [enableMonitoring]: Overrides global worker statistics
  ///   ([Lx.enableWorkerStats]) for this worker.
  /// * [name]: Optional diagnostic label.
  /// * [concurrency]: Controls overlapping async executions (defaults to
  ///   [LxAsyncConcurrency.latest]).
  ///
  /// The caller owns the worker and must `own(...)` or call [dispose] (calling
  /// [dispose] or [drain] from inside the worker's own callback throws
  /// [StateError]; cleanup failures aggregate into [LxCleanupException]).
  /// {@endtemplate}
  ///
  /// Observes [source], running [callback] on each update and tracking
  /// asynchronous completion.
  LxWorker(
    this.source,
    FutureOr<void> Function(T value) callback, {
    void Function(Object error, StackTrace stackTrace)? onError,
    void Function(Object error, StackTrace stackTrace)? onProcessingError,
    bool? enableMonitoring,
    String? name,
    this.concurrency = LxAsyncConcurrency.latest,
  })  : _callback = ((value, _) => callback(value)),
        _onError = onError,
        _onProcessingError = onProcessingError,
        _enableMonitoring = enableMonitoring,
        super(const LxWorkerStat(), name: name) {
    _init();
  }

  /// Observes [source] with an explicit per-execution [LxExecutionContext].
  ///
  /// ```dart
  /// final worker = LxWorker.withContext(query, (text, ctx) async {
  ///   final items = await api.search(text, cancelled: ctx.cancelled);
  ///   ctx.throwIfCancelled();
  ///   results.value = items;
  /// });
  /// ```
  ///
  /// {@macro levit_reactive.worker_params}
  LxWorker.withContext(
    this.source,
    this._callback, {
    void Function(Object error, StackTrace stackTrace)? onError,
    void Function(Object error, StackTrace stackTrace)? onProcessingError,
    bool? enableMonitoring,
    String? name,
    this.concurrency = LxAsyncConcurrency.latest,
  })  : _onError = onError,
        _onProcessingError = onProcessingError,
        _enableMonitoring = enableMonitoring,
        super(const LxWorkerStat(), name: name) {
    _init();
  }

  void _init() {
    if (_onError == null) {
      void listener() => _requestExecution(source.value);
      source.addListener(listener);
      _removeListener = () => source.removeListener(listener);
    } else {
      _subscription = source.stream.listen(
        _requestExecution,
        onError: _onError,
      );
    }
  }

  void _requestExecution(T value) {
    if (_workCancelled || isDisposed) return;
    if (concurrency == LxAsyncConcurrency.exhaustLatest && _executionRunning) {
      _trailingExecutionRequested = true;
      _trailingValue = value;
      return;
    }

    // As with any other update, the writer receives the first error and the
    // rest of the update still runs.
    AsyncError? firstError;
    void collect(Object error, StackTrace stack) {
      if (firstError == null) {
        firstError = AsyncError(error, stack);
      } else {
        _reportFurtherListenerError(error, stack);
      }
    }

    var currentValue = value;
    while (!_workCancelled && !isDisposed) {
      final context = _newExecution(
        cancelPrevious: concurrency == LxAsyncConcurrency.latest,
      );
      _executionRunning = true;
      final clock = isMonitoringEnabled ? (Stopwatch()..start()) : null;

      FutureOr<void> result;
      AsyncError? failure;
      try {
        result = context._run(() => _callback(currentValue, context));
      } catch (error, stack) {
        failure = AsyncError(error, stack);
      }

      if (result is Future<void>) {
        void finish([AsyncError? failure]) {
          _finishExecution(
            context,
            clock,
            failure: failure,
            asynchronous: true,
            onUnhandled: _reportObserverError,
          );
          if (_takeTrailingRequest()) _requestExecution(_trailingValue);
        }

        _trackExecution(
          result.then<void>(
            (_) => finish(),
            onError: (Object error, StackTrace stack) =>
                finish(AsyncError(error, stack)),
          ),
          context,
        );
        if (clock != null && !isDisposed && !_workCancelled) {
          try {
            _setValueInternal(
              _value.copyWith(isAsync: true, isProcessing: true),
            );
          } catch (error, stack) {
            collect(error, stack);
          }
        }
        break;
      }

      _finishExecution(context, clock, failure: failure, onUnhandled: collect);
      if (!_takeTrailingRequest()) break;
      currentValue = _trailingValue;
    }
    if (firstError case final error?) {
      Error.throwWithStackTrace(error.error, error.stackTrace);
    }
  }

  bool _takeTrailingRequest() {
    final requested =
        _trailingExecutionRequested && !_workCancelled && !isDisposed;
    _trailingExecutionRequested = false;
    return requested;
  }

  /// Records the end of one execution and hands [failure] to its handler.
  ///
  /// Errors without a handler, and those thrown by statistics listeners or by
  /// the handler itself, go to [onUnhandled]. None of them stops the worker.
  void _finishExecution(
    LxExecutionContext context,
    Stopwatch? clock, {
    required void Function(Object error, StackTrace stack) onUnhandled,
    AsyncError? failure,
    bool asynchronous = false,
  }) {
    context._complete();
    _executionContexts?.remove(context);
    if (clock != null &&
        !isDisposed &&
        !_workCancelled &&
        !context.isCancelled) {
      final duration = clock.elapsed;
      try {
        _setValueInternal(
          LxWorkerStat(
            runCount: _value.runCount + 1,
            lastDuration: duration,
            totalDuration: _value.totalDuration + duration,
            lastRun: DateTime.now(),
            error: failure?.error,
            isAsync: asynchronous,
            isProcessing: _executionContexts?.isNotEmpty ?? false,
          ),
        );
      } catch (error, stack) {
        onUnhandled(error, stack);
      }
    }
    _executionRunning = false;

    if (failure == null || failure.error is LxCancelledException) return;
    final handler = _onProcessingError;
    if (handler == null) {
      // A failed callback is reported even while the worker closes.
      asynchronous
          ? Zone.current.handleUncaughtError(failure.error, failure.stackTrace)
          : onUnhandled(failure.error, failure.stackTrace);
      return;
    }
    try {
      handler(failure.error, failure.stackTrace);
    } catch (error, stack) {
      onUnhandled(error, stack);
    }
  }

  @override
  void requestCancel() {
    if (_workCancelled) return;
    super.requestCancel();
    _trailingExecutionRequested = false;
    _removeListener?.call();
    _removeListener = null;
    final cancellation = _subscription?.cancel();
    _subscription = null;
    if (cancellation != null) _trackWork(cancellation);
  }

  /// Triggers [callback] on each notification where [source] equals [targetValue],
  /// including repeated notifications from [LxReactive.refresh].
  ///
  /// Does not fire for the initial value. The caller owns the returned
  /// [LxWorker] and must `own(...)` or call [dispose].
  static LxWorker<T> watchValue<T>(
    LxReadable<T> source,
    T targetValue,
    FutureOr<void> Function() callback, {
    void Function(Object error, StackTrace stackTrace)? onProcessingError,
  }) {
    return LxWorker<T>(source, (value) {
      if (value == targetValue) return callback();
    }, onProcessingError: onProcessingError);
  }

  /// Triggers [callback] only when [source] transitions from `false` to `true`.
  ///
  /// Does not fire for the initial value. The caller owns the returned
  /// [LxWorker] and must `own(...)` or call [dispose].
  static LxWorker<bool> onRising(
    LxReadable<bool> source,
    FutureOr<void> Function() callback, {
    void Function(Object error, StackTrace stackTrace)? onProcessingError,
  }) {
    var previous = source.value;
    return LxWorker<bool>(source, (value) {
      final didRise = !previous && value;
      previous = value;
      if (didRise) return callback();
    }, onProcessingError: onProcessingError);
  }

  /// Triggers [callback] only when [source] transitions from `true` to `false`.
  ///
  /// Does not fire for the initial value. The caller owns the returned
  /// [LxWorker] and must `own(...)` or call [dispose].
  static LxWorker<bool> onFalling(
    LxReadable<bool> source,
    FutureOr<void> Function() callback, {
    void Function(Object error, StackTrace stackTrace)? onProcessingError,
  }) {
    var previous = source.value;
    return LxWorker<bool>(source, (value) {
      final didFall = previous && !value;
      previous = value;
      if (didFall) return callback();
    }, onProcessingError: onProcessingError);
  }

  /// Triggers [callback] when [source] emits a value distinct from the previous one.
  ///
  /// Useful when values may be re-notified without changing (for example via
  /// [LxReactive.refresh]). Does not fire for the initial value. The caller
  /// owns the returned [LxWorker] and must `own(...)` or call [dispose].
  static LxWorker<T> onChangeDistinct<T>(
    LxReadable<T> source,
    FutureOr<void> Function(T value) callback, {
    void Function(Object error, StackTrace stackTrace)? onProcessingError,
  }) {
    var previous = source.value;
    return LxWorker<T>(source, (value) {
      if (value == previous) return null;
      previous = value;
      return callback(value);
    }, onProcessingError: onProcessingError);
  }

  /// Triggers [callback] after [duration] has passed without new source updates.
  ///
  /// Does not fire for the initial value. Unlike [LxWorker.new],
  /// [onProcessingError] defaults to [Zone.handleUncaughtError] on
  /// [Zone.current] when omitted. The caller owns the returned [LxWorker] and
  /// must `own(...)` or call [dispose].
  static LxWorker<T> debounce<T>(
    LxReadable<T> source,
    Duration duration,
    FutureOr<void> Function(T value) callback, {
    void Function(Object error, StackTrace stackTrace)? onProcessingError,
  }) {
    return LxWorker<T>.withContext(
      source,
      (value, context) async {
        final ready = Completer<void>();
        final timer = Timer(duration, ready.complete);
        unawaited(
          context.cancelled.then((_) {
            timer.cancel();
            if (!ready.isCompleted) ready.complete();
          }),
        );
        await ready.future;
        if (!context.isCancelled) await callback(value);
      },
      onProcessingError: onProcessingError ?? Zone.current.handleUncaughtError,
    );
  }

  /// Runs [callback] immediately on the first change notification and ignores
  /// subsequent updates during [duration] (leading-edge throttle).
  ///
  /// Does not fire for the initial value. Unlike [LxWorker.new],
  /// [onProcessingError] defaults to [Zone.handleUncaughtError] on
  /// [Zone.current] when omitted. The caller owns the returned [LxWorker] and
  /// must `own(...)` or call [dispose].
  static LxWorker<T> throttle<T>(
    LxReadable<T> source,
    Duration duration,
    FutureOr<void> Function(T value) callback, {
    void Function(Object error, StackTrace stackTrace)? onProcessingError,
  }) {
    final clock = Stopwatch()..start();
    Duration? last;
    return LxWorker<T>(
      source,
      (value) {
        final now = clock.elapsed;
        if (last != null && now - last! < duration) return null;
        last = now;
        return callback(value);
      },
      onProcessingError: onProcessingError ?? Zone.current.handleUncaughtError,
    );
  }

  /// Triggers callbacks based on status changes of an async [source].
  ///
  /// Does not fire for the initial status. The caller owns the returned
  /// [LxWorker] and must `own(...)` or call [dispose].
  static LxWorker<LxStatus<T>> watchStatus<T>(
    LxReadable<LxStatus<T>> source, {
    FutureOr<void> Function()? onIdle,
    FutureOr<void> Function()? onWaiting,
    FutureOr<void> Function(T value)? onSuccess,
    FutureOr<void> Function(Object error)? onError,
    void Function(Object error, StackTrace stackTrace)? onProcessingError,
  }) {
    return LxWorker<LxStatus<T>>(source, (status) {
      if (status is LxIdle<T>) {
        return onIdle?.call();
      } else if (status is LxWaiting<T>) {
        return onWaiting?.call();
      } else if (status is LxSuccess<T>) {
        return onSuccess?.call(status.value);
      } else if (status is LxError<T>) {
        return onError?.call(status.error);
      }
    }, onProcessingError: onProcessingError);
  }
}

/// Extensions for creating watchers from any reactive source.
///
/// {@category Reactive State}
extension LxReactiveWatchExtensions<T> on LxReadable<T> {
  /// Attaches a listener to this reactive value.
  ///
  /// Returns an [LxWorker] which can be used to control the subscription.
  LxWorker<T> listen(FutureOr<void> Function(T value) callback) {
    return LxWorker<T>(this, callback);
  }
}
