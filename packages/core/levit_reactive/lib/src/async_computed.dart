part of 'reactive_library.dart';

/// Controls admission of overlapping asynchronous reactive computations.
///
/// {@category Reactive State}
enum LxAsyncConcurrency {
  /// Launch every invalidation and publish only the latest execution result.
  latest,

  /// Run at most one computation and coalesce changes into one trailing run.
  ///
  /// A run abandoned because every observer left does not hold back the run
  /// that a new observer starts.
  exhaustLatest,
}

/// An asynchronous computed value that reflects state transitions via [LxStatus].
///
/// Unlike [LxComputed], [LxAsyncComputed] is **lazy**: it does not invoke its
/// compute callback during construction and begins executing only when
/// observed (or awaited via [wait]). Reactive reads are tracked automatically
/// across `await` boundaries via [Zone] until locked by `staticDeps: true`,
/// and each execution runs with a cooperative [LxExecutionContext.current].
///
/// ```dart
/// final userId = 1.lx;
///
/// // Re-fetches user whenever userId changes while observed
/// final user = LxAsyncComputed(() => fetchUser(userId()));
/// ```
///
/// {@category Reactive State}
class LxAsyncComputed<T> extends _ComputedBase<LxStatus<T>>
    with _LxAsyncLifecycle<LxStatus<T>> {
  final Future<T> Function() _compute;
  final bool Function(T previous, T current) _equals;
  final bool _emitWaitingOnRecompute;

  /// Admission policy for overlapping invalidations.
  final LxAsyncConcurrency concurrency;

  T? _lastComputedValue;
  bool _hasValue = false;
  int _executionId = 0;
  int _settledExecutionId = 0;
  bool _hasProducedResult = false;
  // The execution that currently blocks others under exhaustLatest.
  LxExecutionContext? _exclusiveExecution;
  bool _trailingExecutionRequested = false;
  bool _rerunPending = false;
  bool _hasPendingValueNotification = false;
  List<Completer<T>>? _waiters;

  final bool _staticDeps;
  bool _hasStaticGraph = false;

  /// Creates a lazy asynchronous computed value from [_compute].
  ///
  /// {@macro levit_reactive.async_computed_params}
  LxAsyncComputed(
    this._compute, {
    bool Function(T previous, T current)? equals,
    bool emitWaitingOnRecompute = false,
    bool staticDeps = false,
    T? initial,
    String? name,
    bool isSensitive = false,
    this.concurrency = LxAsyncConcurrency.latest,
  })  : _equals = equals ?? ((a, b) => a == b),
        _emitWaitingOnRecompute = emitWaitingOnRecompute,
        _staticDeps = staticDeps,
        _lastComputedValue = initial,
        _hasValue = initial != null,
        super(
          initial != null ? LxSuccess<T>(initial) : LxWaiting<T>(),
          name: name,
          isSensitive: isSensitive,
          equals: equals == null
              ? null
              : (previous, current) {
                  if (previous is LxSuccess<T> && current is LxSuccess<T>) {
                    return equals(previous.value, current.value);
                  }
                  return previous == current;
                },
        );

  @override
  void _onActive() {
    _isActive = true;
    _run();
  }

  @override
  void _onInactive() {
    final wasInFlight = !_isSettled;
    _isActive = false;
    _executionId++; // Cancel pending
    _trailingExecutionRequested = false;
    _rerunPending = false;
    _hasPendingValueNotification = false;
    // The cancelled execution may never finish. It must not block a later
    // activation.
    _exclusiveExecution = null;
    _hasStaticGraph = false;
    final contexts = _executionContexts;
    if (contexts != null) {
      for (final context in contexts) {
        context._cancel();
      }
    }
    _cleanupSubscriptions();
    if (wasInFlight) {
      _failWaiters(const LxCancelledException(), StackTrace.current);
    }
  }

  @override
  void requestCancel() {
    super.requestCancel();
    _failWaiters(const LxCancelledException(), StackTrace.current);
  }

  @override
  void _onDependencyChanged() {
    if (_isClosed || _workCancelled || !_isActive) return;
    // Several inputs can change in one update. Run once after all of them.
    if (_enqueueDuringUpdate()) {
      _rerunPending = true;
      return;
    }
    _run();
  }

  @override
  void _publishMutation() {
    if (_LevitReactiveCore._mayHaveQueuedUpdates) {
      _hasPendingValueNotification = true;
    }
    super._publishMutation();
  }

  @override
  void _propagateNotify() {
    final rerun = _rerunPending;
    final notify = _hasPendingValueNotification || !rerun;
    _rerunPending = false;
    _hasPendingValueNotification = false;
    try {
      if (rerun) _run();
    } finally {
      if (notify && !_isPendingSyncBatch && !_isPendingPropagate) {
        super._propagateNotify();
      }
    }
  }

  bool get _isSettled =>
      _executionId == _settledExecutionId &&
      !_trailingExecutionRequested &&
      !_rerunPending;

  void _run() {
    if (_isClosed || _workCancelled || !_isActive) return;
    if (_exclusiveExecution != null) {
      _trailingExecutionRequested = true;
      return;
    }

    final context = _newExecution(
      cancelPrevious: concurrency == LxAsyncConcurrency.latest,
    );
    if (concurrency == LxAsyncConcurrency.exhaustLatest) {
      _exclusiveExecution = context;
    }
    final myExecutionId = ++_executionId;
    final previous = _value;
    final isInitial = !_hasProducedResult;

    // Dynamic async runs rebuild subscriptions; static graphs keep existing links.
    if (!(_staticDeps && _hasStaticGraph)) {
      _cleanupSubscriptions();
    }

    if (_emitWaitingOnRecompute || isInitial) {
      try {
        _setValueInternal(LxWaiting<T>.fromPrevious(previous));
      } catch (_) {
        context._complete();
        _executionContexts?.remove(context);
        _finishExecution(context);
        rethrow;
      }
      if (_isClosed ||
          _workCancelled ||
          !_isActive ||
          myExecutionId != _executionId) {
        context._complete();
        _executionContexts?.remove(context);
        _finishExecution(context);
        return;
      }
    }

    late Future<T> future;
    Object? syncError;
    StackTrace? syncStack;
    bool syncFailed = false;

    // Track dependencies unless static mode has already locked the graph.
    _AsyncLiveTracker? tracker;

    if (_staticDeps && _hasStaticGraph) {
      // Static graph fast path avoids tracking while isolating enclosing observers.
      final previousProxy = LxSpi.proxy;
      LxSpi.proxy = null;
      try {
        future = _LevitReactiveCore._asyncTrackerDepth > 0
            ? _ZoneFrame.run({
                _LevitReactiveCore.asyncComputedTrackerZoneKey: null,
                LxExecutionContext._zoneKey: context,
              }, _compute)
            : context._run(_compute);
      } catch (e, st) {
        syncError = e;
        syncStack = st;
        syncFailed = true;
      } finally {
        LxSpi.proxy = previousProxy;
      }
      if (_mayInheritSensitivity) {
        _inheritSensitivity(_subscriptions);
      }
    } else {
      // Dynamic mode (or first static run) records live dependencies.
      tracker = _AsyncLiveTracker(
        this,
        myExecutionId,
        trackReactives: LevitReactiveMiddleware._hasGraphChangeMiddlewares,
      );
      final previousProxy = LxSpi.proxy;
      LxSpi.proxy = tracker;

      try {
        future = _ZoneFrame.run({
          _LevitReactiveCore.asyncComputedTrackerZoneKey: tracker,
          LxExecutionContext._zoneKey: context,
        }, _compute);
      } catch (e, st) {
        syncError = e;
        syncStack = st;
        syncFailed = true;
      } finally {
        LxSpi.proxy = previousProxy;
        if (tracker.trackReactives) {
          maybeNotifyGraphChange(tracker.reactives);
        }
      }
    }

    // Sync failures produce error status for the current execution.
    if (syncFailed) {
      try {
        if (myExecutionId == _executionId) {
          _hasProducedResult = true;
          _hasStaticGraph = _staticDeps;
          _settledExecutionId = myExecutionId;
          try {
            _setValueInternal(
              LxError<T>.fromPrevious(syncError!, syncStack, previous),
            );
          } finally {
            if (!_trailingExecutionRequested) {
              _failWaiters(syncError!, syncStack!);
            }
          }
        }
      } finally {
        context._complete();
        _executionContexts?.remove(context);
        _finishExecution(context);
      }
      return;
    }

    // Async completion updates status only for the latest execution token.
    _trackExecution(
      future.then<void>(
        (result) {
          try {
            if (myExecutionId == _executionId &&
                !_isClosed &&
                !_workCancelled) {
              if (_mayInheritSensitivity) {
                _inheritSensitivity(_subscriptions);
              }
              _hasProducedResult = true;
              // A result listener may detach synchronously and release this graph.
              _hasStaticGraph = _staticDeps;
              _settledExecutionId = myExecutionId;
              try {
                _applyResult(result, isInitial: isInitial);

                if (tracker != null) {
                  _notifyDependencyGraph(tracker.reactives);
                }
              } finally {
                if (!_trailingExecutionRequested) {
                  _completeWaiters(result);
                }
              }
            }
          } finally {
            _finishExecution(context);
          }
        },
        onError: (Object e, StackTrace st) {
          try {
            if (myExecutionId == _executionId &&
                !_isClosed &&
                !_workCancelled) {
              if (_mayInheritSensitivity) {
                _inheritSensitivity(_subscriptions);
              }
              _hasProducedResult = true;
              _hasStaticGraph = _staticDeps;
              _settledExecutionId = myExecutionId;
              try {
                _setValueInternal(LxError<T>.fromPrevious(e, st, previous));

                if (tracker != null) {
                  _notifyDependencyGraph(tracker.reactives);
                }
              } finally {
                if (!_trailingExecutionRequested) {
                  _failWaiters(e, st);
                }
              }
            }
          } finally {
            _finishExecution(context);
          }
        },
      ),
      context,
    );
  }

  void _finishExecution(LxExecutionContext context) {
    if (!identical(_exclusiveExecution, context)) return;
    _exclusiveExecution = null;
    if (!_trailingExecutionRequested || _isClosed || !_isActive) return;

    _trailingExecutionRequested = false;
    _run();
  }

  /// Notifies middlewares of dependency graph change.
  void _notifyDependencyGraph(Set<LxReactive> reactives) {
    maybeNotifyGraphChange(reactives);
  }

  void _applyResult(T result, {required bool isInitial}) {
    if (!isInitial && _hasValue && _equals(_lastComputedValue as T, result)) {
      // Preserve reactive update semantics when value is unchanged after waiting or error.
      if (_value is! LxSuccess<T>) {
        _setValueInternal(LxSuccess<T>(result));
      }
      return;
    }

    _lastComputedValue = result;
    _hasValue = true;
    _setValueInternal(LxSuccess<T>(result));
  }

  /// The current asynchronous computation [LxStatus] (alias for [value]).
  LxStatus<T> get status => value;

  /// Returns a [Future] that completes with the next settled value or error
  /// of this asynchronous computation (preserving [LxError.stackTrace]).
  ///
  /// - When active and already settled (with no queued trailing execution
  ///   under [LxAsyncConcurrency.exhaustLatest]), returns the current
  ///   [LxSuccess] value or [LxError] failure immediately.
  /// - When inactive (even after previously settling), temporarily activates
  ///   the computation and runs a fresh evaluation until it settles.
  /// - When closed or cancelled: returns the already-settled [LxSuccess] or
  ///   [LxError] if one is held (including `initial`), or completes with
  ///   [LxCancelledException] if still waiting / deactivated in flight.
  ///
  /// **Note on static dispatch:** Calling `.wait` through an
  /// `LxReadable<LxStatus<T>>` view (e.g. `.asReadable.wait`) invokes
  /// [LxStatusReactiveExtensions.wait] instead, which does not activate an
  /// inactive computation and throws [StateError] on close.
  Future<T> get wait {
    if (_isClosed || _workCancelled) {
      return _settledFutureOrCancelled();
    }
    if (!_isActive) {
      void keepAlive() {}
      try {
        addListener(keepAlive);
      } catch (_) {
        if (!_isClosed) removeListener(keepAlive);
        rethrow;
      }
      final future = _waitActive();
      return future.whenComplete(() {
        if (!_isClosed) removeListener(keepAlive);
      });
    }
    return _waitActive();
  }

  Future<T> _waitActive() {
    if (_isSettled) {
      return _settledFutureOrCancelled();
    }
    final completer = Completer<T>();
    (_waiters ??= <Completer<T>>[]).add(completer);
    return completer.future;
  }

  Future<T> _settledFutureOrCancelled() {
    return switch (_value) {
      LxSuccess<T>(:final value) => Future<T>.value(value),
      LxError<T>(:final error, :final stackTrace) => Future<T>.error(
          error,
          stackTrace,
        ),
      _ => Future<T>.error(const LxCancelledException()),
    };
  }

  void _completeWaiters(T value) {
    final waiters = _waiters;
    if (waiters == null) return;
    _waiters = null;
    for (final waiter in waiters) {
      if (!waiter.isCompleted) waiter.complete(value);
    }
  }

  void _failWaiters(Object error, StackTrace stackTrace) {
    final waiters = _waiters;
    if (waiters == null) return;
    _waiters = null;
    for (final waiter in waiters) {
      if (!waiter.isCompleted) waiter.completeError(error, stackTrace);
    }
  }

  @override
  bool _subscribeTo(LevitReactiveNotifier notifier) {
    // Reads are reported before the result that can reveal them.
    _inheritSensitivity([notifier]);
    return super._subscribeTo(notifier);
  }

  /// Re-runs the asynchronous computation if this computed value is active.
  ///
  /// Respects [concurrency] when an execution is already in progress and is a
  /// no-op while inactive, closing, or disposed.
  @override
  void refresh() => _run();

  @override
  String toString() =>
      isSensitive ? 'LxComputed.async(***)' : 'LxComputed.async($_value)';
}

/// Immediately subscribes to dependencies (for Async Computed).
class _AsyncLiveTracker implements LevitComputedObserver {
  final LxAsyncComputed _computed;
  final int _executionId;
  final Set<LxReactive> reactives;
  final bool trackReactives;

  _AsyncLiveTracker(
    this._computed,
    this._executionId, {
    this.trackReactives = false,
  }) : reactives = trackReactives ? Set.identity() : const {};

  bool get _isCurrent => _computed._executionId == _executionId;

  @override
  void addNotifier(LevitReactiveNotifier notifier) {
    if (_isCurrent) _computed._subscribeTo(notifier);
  }

  @override
  void addReactive(LxReactive reactive) {
    if (trackReactives && _isCurrent) reactives.add(reactive);
  }
}

// Top-level Zone handlers avoid per-run closure allocation in async computed paths.
R _asyncRunHandler<R>(
  Zone self,
  ZoneDelegate parent,
  Zone zone,
  R Function() f,
) {
  _LevitReactiveCore._enterAsyncScope();
  try {
    return parent.run(zone, f);
  } finally {
    _LevitReactiveCore._exitAsyncScope();
  }
}

R _asyncRunUnaryHandler<R, T>(
  Zone self,
  ZoneDelegate parent,
  Zone zone,
  R Function(T) f,
  T arg,
) {
  _LevitReactiveCore._enterAsyncScope();
  try {
    return parent.runUnary(zone, f, arg);
  } finally {
    _LevitReactiveCore._exitAsyncScope();
  }
}

R _asyncRunBinaryHandler<R, T1, T2>(
  Zone self,
  ZoneDelegate parent,
  Zone zone,
  R Function(T1, T2) f,
  T1 arg1,
  T2 arg2,
) {
  _LevitReactiveCore._enterAsyncScope();
  try {
    return parent.runBinary(zone, f, arg1, arg2);
  } finally {
    _LevitReactiveCore._exitAsyncScope();
  }
}

/// Static pre-allocated ZoneSpecification for async tracking.
/// Avoids closure allocation on every async computed run.
final ZoneSpecification _staticAsyncZoneSpec = ZoneSpecification(
  run: _asyncRunHandler,
  runUnary: _asyncRunUnaryHandler,
  runBinary: _asyncRunBinaryHandler,
);
