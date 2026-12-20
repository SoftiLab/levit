part of 'reactive_library.dart';

/// Controls admission of overlapping asynchronous reactive computations.
///
/// {@category Reactive State}
enum LxAsyncConcurrency {
  /// Launch every invalidation and publish only the latest execution result.
  latest,

  /// Run at most one computation and coalesce changes into one trailing run.
  exhaustLatest,
}

/// A value derived from other reactive objects.
///
/// [LxComputed] automatically tracks its dependencies and re-evaluates
/// when they change. The constructor computes the first value. Later
/// calculations are lazy and memoized. Dynamic tracking verifies each read
/// before reusing an unchanged dependency order; conditional or reordered
/// reads still update subscriptions automatically.
///
/// A computed value without listeners does not subscribe to its dependencies.
/// Reading it outside a reactive observer reuses the last value while none of
/// the reactive values it read has changed. Building a chain of computed
/// values computes each link once. Values that read collection entries or run
/// with dependency-graph diagnostics recompute on each read. Call [refresh]
/// after changing non-reactive inputs.
///
/// ```dart
/// final firstName = 'John'.lx;
/// final lastName = 'Doe'.lx;
///
/// // Updates only when firstName or lastName changes
/// final fullName = LxComputed(() => '${firstName()} ${lastName()}');
/// ```
///
/// {@category Reactive State}
class LxComputed<T> extends _ComputedBase<T> {
  final T Function() _compute;
  bool _isDirty = true;
  bool _isComputing = false;
  bool _hasComputeError = false;
  bool _pendingEagerRecompute = false;
  bool _hasPendingValueNotification = false;
  // Prevent duplicate reactive updates when dirty-state was already emitted.
  bool _notifiedDirty = false;

  final bool _staticDeps;
  final bool _eager;
  bool _hasStaticGraph = false;
  bool _initialHasCollectionReads = false;
  List<int>? _capturedDepVersions;

  // Memoizes reads while no listener keeps this computed active. The cache is
  // reused only while every recorded dependency keeps the version it had when
  // the value was computed.
  bool _hasPullCache = false;
  // Collection entry reads use per-address channels, so their reads keep the
  // uncached path instead of allocating channels for pull-only values.
  bool _pullCacheDisabled = false;
  T? _pullValue;
  List<LevitReactiveNotifier>? _pullDeps;
  List<int>? _pullVersions;
  // Values whose inputs change between almost every read gain nothing from
  // the cache. After repeated misses, a run of reads skips dependency capture.
  int _pullMissStreak = 0;
  int _pullBypassReads = 0;
  static const int _pullMissLimit = 4;
  static const int _pullBypassLength = 32;

  // Captures first-run dependencies during constructor initialization.
  static final List<_DependencyTracker> _initialDepStack = [];

  /// Creates a synchronous computed value.
  ///
  /// The supplied computation function is evaluated synchronously during
  /// construction (propagating any error thrown on initial evaluation). If a
  /// later recomputation throws, the previous value remains cached and the
  /// error is propagated on read until inputs change; cyclic self-reads during
  /// active recomputation return the last cached value without creating a
  /// self-dependency edge.
  ///
  /// - [equals]: Custom equality predicate overriding `==`.
  /// - [staticDeps]: Locks the dependency set after initial evaluation for
  ///   graphs whose read set never changes while active.
  /// - [eager]: Recomputes immediately when invalidated while active rather
  ///   than deferring until the next read.
  /// - [name]: Optional visible diagnostic label.
  /// - [isSensitive]: Redacts diagnostic values from initialization. Defaults to false.
  LxComputed(
    this._compute, {
    bool Function(T previous, T current)? equals,
    bool staticDeps = false,
    bool eager = false,
    String? name,
    bool isSensitive = false,
  })  : _staticDeps = staticDeps,
        _eager = eager,
        super(_computeInitial(name, _compute),
            name: name, isSensitive: isSensitive, equals: equals) {
    _isDirty = true;
    // Initial dependencies are reused on first activation to avoid a second run.
    if (_initialDepStack.isNotEmpty) {
      final tracker = _initialDepStack.removeLast();
      _initialHasCollectionReads = tracker.hasCollectionReads;
      final deps = tracker.dependencies.toList(growable: false);
      _capturedDeps = deps;
      _capturedDepVersions = List<int>.generate(
        deps.length,
        (i) => deps[i]._version,
        growable: false,
      );
      _capturedReactives =
          tracker.trackReactives ? tracker.reactives.toList() : null;

      if (_staticDeps) {
        _hasStaticGraph = true;
      }

      // The constructor value is also the first pull-only result.
      if (_initialHasCollectionReads) {
        _pullCacheDisabled = true;
      } else if (!tracker.trackReactives) {
        _pullValue = _value;
        _pullDeps = deps;
        // Pull reads update versions in place; activation needs the originals.
        _pullVersions = List<int>.of(_capturedDepVersions!, growable: false);
        _hasPullCache = true;
      }

      if (_capturedReactives != null) {
        maybeNotifyGraphChange(_capturedReactives!);
      }

      // Constructor already produced a value; subscriptions are attached on activation.
      _isDirty = false;
      _releaseTracker(tracker);
    }
  }

  static T _computeInitial<T>(String? name, T Function() compute) {
    // Capture first dependency graph during initial compute.
    final tracker = _getTracker();
    tracker.trackReactives = LevitReactiveMiddleware._hasGraphChangeMiddlewares;
    // Each link of a chain built from unobserved values is computed once.
    tracker.reusesPullValues = true;

    final previousProxy = _LevitReactiveCore.proxy;
    _LevitReactiveCore.proxy = tracker;

    try {
      final value = compute();
      _initialDepStack.add(tracker);
      return value;
    } catch (_) {
      _releaseTracker(tracker);
      rethrow;
    } finally {
      _LevitReactiveCore.proxy = previousProxy;
    }
  }

  /// {@template levit_reactive.async_computed_params}
  /// - [equals]: Custom equality predicate comparing successful `T` values.
  /// - [emitWaitingOnRecompute]: When `true`, each recomputation enters
  ///   [LxWaiting] with the previous value retained. By default the previous
  ///   status stays visible. First activation always enters [LxWaiting],
  ///   even with an [initial] value.
  /// - [showWaiting]: Deprecated alias, scheduled for removal in 0.4.0.
  ///   A non-null [emitWaitingOnRecompute] takes precedence, including
  ///   `false`. If both are omitted, the effective value is `false`.
  /// - [staticDeps]: Locks the dependency graph after the first settled run.
  /// - [initial]: Optional non-null seed value (initial status starts as
  ///   [LxSuccess] holding [initial] before first activation).
  /// - [name]: Optional visible diagnostic label.
  /// - [isSensitive]: Redacts diagnostic values from initialization. Defaults to false.
  /// - [concurrency]: Admission policy for overlapping invalidations
  ///   ([LxAsyncConcurrency.latest] by default).
  /// {@endtemplate}
  ///
  /// Creates a lazy asynchronous computed value from [compute].
  static LxAsyncComputed<T> async<T>(
    Future<T> Function() compute, {
    bool Function(T previous, T current)? equals,
    bool? emitWaitingOnRecompute,
    @Deprecated('Use emitWaitingOnRecompute. Removal planned for 0.4.0.')
    bool showWaiting = false,
    bool staticDeps = false,
    T? initial,
    String? name,
    bool isSensitive = false,
    LxAsyncConcurrency concurrency = LxAsyncConcurrency.latest,
  }) {
    return LxAsyncComputed<T>(
      compute,
      equals: equals,
      emitWaitingOnRecompute: emitWaitingOnRecompute ?? showWaiting,
      staticDeps: staticDeps,
      initial: initial,
      name: name,
      isSensitive: isSensitive,
      concurrency: concurrency,
    );
  }

  /// Creates a deferred computation that runs in a microtask and returns
  /// [LxStatus].
  ///
  /// Useful for converting a synchronous calculation into a status-wrapped
  /// asynchronous flow without explicitly using `async`/`await`.
  ///
  /// {@macro levit_reactive.async_computed_params}
  static LxAsyncComputed<T> deferred<T>(
    T Function() compute, {
    bool Function(T previous, T current)? equals,
    bool? emitWaitingOnRecompute,
    @Deprecated('Use emitWaitingOnRecompute. Removal planned for 0.4.0.')
    bool showWaiting = false,
    bool staticDeps = false,
    T? initial,
    String? name,
    bool isSensitive = false,
    LxAsyncConcurrency concurrency = LxAsyncConcurrency.latest,
  }) {
    return LxAsyncComputed<T>(
      () async => compute(),
      equals: equals,
      emitWaitingOnRecompute: emitWaitingOnRecompute ?? showWaiting,
      staticDeps: staticDeps,
      initial: initial,
      name: name,
      isSensitive: isSensitive,
      concurrency: concurrency,
    );
  }

  @override
  void _onActive() {
    _isActive = true;
    // Active values use subscriptions instead of the pull-only cache.
    _clearPullCache();
    if (_capturedDeps != null) {
      final deps = _capturedDeps!;
      final versions = _capturedDepVersions;
      var stale = false;
      for (var i = 0; i < deps.length; i++) {
        final dep = deps[i];
        if (dep.isDisposed ||
            (dep is LxComputed && !dep._isActive) ||
            (versions != null && dep._version != versions[i])) {
          stale = true;
          break;
        }
      }
      // Apply constructor-captured graph on first activation only when all
      // captured dependencies remain alive and unmodified.
      if (stale ||
          (_initialHasCollectionReads && deps.any((dep) => dep.isDisposed))) {
        _hasStaticGraph = false;
        _isDirty = true;
      } else {
        _reconcileDependencies(deps, reactives: _capturedReactives);
      }
      _capturedDeps = null;
      _capturedDepVersions = null;
      _capturedReactives = null;
    }

    if (_isDirty) {
      _cleanupSubscriptions();
      _recompute();
    }
  }

  @override
  void _onInactive() {
    _isActive = false;
    _hasStaticGraph = false;
    _isDirty = true;
    _pendingEagerRecompute = false;
    _hasPendingValueNotification = false;
    _cleanupSubscriptions();
  }

  @override
  void _propagateNotify() {
    if (_pendingEagerRecompute) {
      _pendingEagerRecompute = false;
      final hadPending = _hasPendingValueNotification;
      if (!_isClosed && _isActive && _isDirty) {
        _recompute();
      }
      if (hadPending &&
          _hasPendingValueNotification &&
          !_isPendingPropagate &&
          !_isPendingSyncBatch) {
        _hasPendingValueNotification = false;
        super._propagateNotify();
      }
      return;
    }
    _hasPendingValueNotification = false;
    super._propagateNotify();
  }

  @override
  void _publishMutation() {
    if (_LevitReactiveCore._isPropagating ||
        _LevitReactiveCore._batchDepth > 0) {
      _hasPendingValueNotification = true;
    }
    super._publishMutation();
  }

  @override
  void _onDependencyChanged() {
    if (_isClosed || !_isActive) return;
    if ((!_isDirty || _hasComputeError) && !_isComputing) {
      // Stream listeners require eager recompute to push latest value.
      if (_hasStreamListener || _eager) {
        _isDirty = true;
        if (_LevitReactiveCore._isPropagating ||
            _LevitReactiveCore._batchDepth > 0) {
          _pendingEagerRecompute = true;
          _notifyListenersOnly();
        } else {
          _recompute();
        }
        return;
      }

      // Plain listeners observe dirty state and pull on next read.
      _isDirty = true;
      _notifiedDirty = true;
      // Emit reactive update without forcing immediate recomputation.
      _notifyListenersOnly();
    }
  }

  // Reusable tracker pool to reduce allocation pressure.
  static _DependencyTracker? _spareTracker;
  static final List<_DependencyTracker> _trackerPool = [];

  static _DependencyTracker _getTracker() {
    final spare = _spareTracker;
    if (spare != null) {
      _spareTracker = null;
      return spare;
    }
    if (_trackerPool.isEmpty) {
      return _DependencyTracker();
    }
    return _trackerPool.removeLast();
  }

  static void _releaseTracker(_DependencyTracker tracker) {
    tracker.clear();
    if (_spareTracker == null) {
      _spareTracker = tracker;
    } else {
      _trackerPool.add(tracker);
    }
  }

  void _recompute() {
    if (_isClosed || !_isActive || _isComputing) return;
    _isComputing = true;
    _pendingEagerRecompute = false;

    // Static dependency mode skips graph tracking after first successful capture.
    if (_staticDeps && _hasStaticGraph) {
      T resultValue;
      try {
        resultValue = _compute();
      } catch (_) {
        _hasComputeError = true;
        _isDirty = true;
        _notifiedDirty = false;
        rethrow;
      } finally {
        _isComputing = false;
      }

      _hasComputeError = false;
      _isDirty = false;
      final notify = !_notifiedDirty;
      _notifiedDirty = false;

      _setValueInternal(resultValue, notifyListeners: notify);
      return;
    }

    final tracker = _getTracker();
    tracker.trackReactives = LevitReactiveMiddleware._hasGraphChangeMiddlewares;
    // Verify reads against the last successful order, including repeated
    // passes. A change in membership falls back to full dependency capture.
    tracker.expect(_orderedDependencies, _multipleDependencies);
    final previousProxy = _LevitReactiveCore.proxy;
    try {
      _LevitReactiveCore.proxy = tracker;
      late T resultValue;
      try {
        resultValue = _compute();
      } catch (_) {
        _hasComputeError = true;
        _isDirty = true;
        _notifiedDirty = false;
        rethrow;
      } finally {
        _LevitReactiveCore.proxy = previousProxy;
        _isComputing = false;
      }

      _hasComputeError = false;
      _isDirty = false;
      final notify = !_notifiedDirty;
      _notifiedDirty = false;

      _setValueInternal(resultValue, notifyListeners: notify);

      // A value listener can deactivate or close this computed synchronously.
      if (_isClosed || !_isActive) return;
      if (_staticDeps) _hasStaticGraph = true;
      if (tracker.matches(_orderedDependencies)) {
        // Membership is verified by reads, but upstream depth can still change.
        final deps = _orderedDependencies!;
        if (deps.length == 1) {
          _graphDepth = deps.first.graphDepth + 1;
        } else {
          _recalculateGraphDepth(deps);
        }
      } else {
        _reconcileDependencies(
          tracker.dependencies,
          reactives: tracker.trackReactives ? tracker.reactives : null,
        );
      }
    } finally {
      // Also release on compute, comparator, notification, or middleware errors.
      _releaseTracker(tracker);
    }
  }

  void _ensureFresh() {
    if (_isDirty && !_isComputing) {
      _recompute();
    }
  }

  @override
  @pragma('vm:prefer-inline')
  T get value {
    if (_isActive) {
      if (_isComputing) {
        // Re-entrant read of an actively computing node returns the previous
        // cached value without recording a cyclic dependency edge.
        return _value;
      }
      _ensureFresh();
      return super.value;
    }

    // Pull-only values do not subscribe. Untracked reads and reads while a
    // computed is being constructed reuse the last value. A constructing
    // computed receives the same source reads it would otherwise capture.
    if (!_pullCacheDisabled &&
        !_isClosed &&
        !LevitReactiveMiddleware._hasGraphChangeMiddlewares) {
      final outer = _LevitReactiveCore.proxy;
      if (outer == null) {
        if (!_capturingCollection) return _readPull(null);
      } else if (outer is _DependencyTracker && outer.reusesPullValues) {
        return _readPull(outer);
      }
    }

    // Other observers capture reads directly; otherwise only graph
    // diagnostics need a temporary tracker.
    if (_capturingCollection ||
        !LevitReactiveMiddleware._hasGraphChangeMiddlewares) {
      return _compute();
    }
    return _readWithGraphCapture();
  }

  // Returns the memoized pull-only value, or computes and records a new one.
  @pragma('vm:never-inline')
  T _readPull(_DependencyTracker? outer) {
    if (_pullBypassReads > 0) {
      _pullBypassReads--;
      // Reads report to [outer] directly, as an uncached computation does.
      return _compute();
    }
    if (_hasPullCache) {
      if (_isPullCacheCurrent()) {
        _pullMissStreak = 0;
        if (outer != null) {
          for (final dep in _pullDeps!) {
            outer._add(dep);
          }
        }
        return _pullValue as T;
      }
      _hasPullCache = false;
      _pullValue = null;
    }

    if (++_pullMissStreak >= _pullMissLimit) {
      // One more miss after this run starts the next one.
      _pullMissStreak = _pullMissLimit - 1;
      _pullBypassReads = _pullBypassLength;
    }

    // Verify reads against the last order so an unchanged graph reuses the
    // recorded dependency and version lists.
    final previousDeps = _pullDeps;
    final tracker = _getTracker()..trackReactives = false;
    tracker.expect(previousDeps);
    _LevitReactiveCore.proxy = tracker;
    var reusedDeps = false;
    try {
      final result = _compute();
      if (tracker.hasCollectionReads) {
        _pullCacheDisabled = true;
        _clearPullCache();
      } else if (previousDeps != null && tracker.matches(previousDeps)) {
        reusedDeps = true;
        final versions = _pullVersions!;
        for (var i = 0; i < previousDeps.length; i++) {
          versions[i] = previousDeps[i]._version;
        }
        _pullValue = result;
        _hasPullCache = true;
      } else {
        final deps = tracker.dependencies.toList(growable: false);
        _pullDeps = deps;
        _pullVersions = List<int>.generate(
          deps.length,
          (i) => deps[i]._version,
          growable: false,
        );
        _pullValue = result;
        _hasPullCache = true;
      }
      return result;
    } finally {
      _LevitReactiveCore.proxy = outer;
      // Forward reads, including those before an error, as the uncached
      // computation would have reported them to the enclosing computed.
      if (outer != null) {
        if (tracker.hasCollectionReads) outer.hasCollectionReads = true;
        for (final dep in reusedDeps ? previousDeps! : tracker.dependencies) {
          outer._add(dep);
        }
      }
      _releaseTracker(tracker);
    }
  }

  bool _isPullCacheCurrent() {
    final deps = _pullDeps!;
    final versions = _pullVersions!;
    for (var i = 0; i < deps.length; i++) {
      final dep = deps[i];
      if (dep.isDisposed) return false;
      // An active computed publishes a new version only after it recomputes;
      // an inactive computed stops tracking upstream writes.
      if (dep is LxComputed) {
        if (!dep._isActive) return false;
        try {
          dep._ensureFresh();
        } catch (_) {
          _clearPullCache();
          rethrow;
        }
      }
      if (dep._version != versions[i]) return false;
    }
    return true;
  }

  void _clearPullCache() {
    _hasPullCache = false;
    _pullValue = null;
    _pullDeps = null;
    _pullVersions = null;
  }

  // Keep optional diagnostic capture out of ordinary computed read sites.
  @pragma('vm:never-inline')
  T _readWithGraphCapture() {
    final tracker = _DependencyTracker()
      ..trackReactives = LevitReactiveMiddleware._hasGraphChangeMiddlewares;
    LxSpi.proxy = tracker;
    try {
      final result = _compute();
      if (tracker.reactives.isNotEmpty) {
        maybeNotifyGraphChange(tracker.reactives);
      }
      return result;
    } finally {
      LxSpi.proxy = null;
    }
  }

  /// Invalidates this computed value's cached result.
  ///
  /// Clears the pull cache and, if active (and not currently computing),
  /// recomputes immediately—notifying listeners only if the recomputed value
  /// differs according to [equals].
  @override
  void refresh() {
    _isDirty = true;
    _clearPullCache();
    if (_isActive && !_isComputing) {
      _ensureFresh();
    }
  }

  @override
  FutureOr<void> _closeSyncOrAsync() {
    _clearPullCache();
    return super._closeSyncOrAsync();
  }

  @override
  String toString() => isSensitive ? 'LxComputed(***)' : 'LxComputed($value)';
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
  bool _executionRunning = false;
  bool _trailingExecutionRequested = false;
  List<Completer<T>>? _waiters;

  final bool _staticDeps;
  bool _hasStaticGraph = false;

  /// Creates a lazy asynchronous computed value from [_compute].
  ///
  /// {@macro levit_reactive.async_computed_params}
  LxAsyncComputed(
    this._compute, {
    bool Function(T previous, T current)? equals,
    bool? emitWaitingOnRecompute,
    @Deprecated('Use emitWaitingOnRecompute. Removal planned for 0.4.0.')
    bool showWaiting = false,
    bool staticDeps = false,
    T? initial,
    String? name,
    bool isSensitive = false,
    this.concurrency = LxAsyncConcurrency.latest,
  })  : _equals = equals ?? ((a, b) => a == b),
        _emitWaitingOnRecompute = emitWaitingOnRecompute ?? showWaiting,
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
    final wasInFlight =
        _executionId != _settledExecutionId || _trailingExecutionRequested;
    _isActive = false;
    _executionId++; // Cancel pending
    _trailingExecutionRequested = false;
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
    _run();
  }

  void _run() {
    if (_isClosed || _workCancelled || !_isActive) return;
    if (concurrency == LxAsyncConcurrency.exhaustLatest && _executionRunning) {
      _trailingExecutionRequested = true;
      return;
    }
    if (concurrency == LxAsyncConcurrency.exhaustLatest) {
      _executionRunning = true;
    }

    final context = _newExecution(
      cancelPrevious: concurrency == LxAsyncConcurrency.latest,
    );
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
        _finishExecution();
        rethrow;
      }
      if (_isClosed ||
          _workCancelled ||
          !_isActive ||
          myExecutionId != _executionId) {
        context._complete();
        _executionContexts?.remove(context);
        _finishExecution();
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
      // Static graph fast path avoids Zone/proxy instrumentation.
      try {
        future = context._run(_compute);
      } catch (e, st) {
        syncError = e;
        syncStack = st;
        syncFailed = true;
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
        future = runZoned(
          _compute,
          zoneValues: {
            _LevitReactiveCore.asyncComputedTrackerZoneKey: tracker,
            LxExecutionContext._zoneKey: context,
          },
          zoneSpecification: _staticAsyncZoneSpec,
        );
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
        _finishExecution();
      }
      return;
    }

    // Async completion updates status only for the latest execution token.
    _trackWork(
      future.then<void>(
        (result) {
          try {
            if (myExecutionId == _executionId &&
                !_isClosed &&
                !_workCancelled) {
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
            _finishExecution();
          }
        },
        onError: (Object e, StackTrace st) {
          try {
            if (myExecutionId == _executionId &&
                !_isClosed &&
                !_workCancelled) {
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
            _finishExecution();
          }
        },
      ),
      context,
    );
  }

  void _finishExecution() {
    if (concurrency != LxAsyncConcurrency.exhaustLatest) return;
    _executionRunning = false;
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
    if (_executionId == _settledExecutionId && !_trailingExecutionRequested) {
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

/// Shared base for computed implementations.
abstract class _ComputedBase<Val> extends LxBase<Val> {
  /// Uses identity-based comparison for faster dependency tracking.
  /// Avoids calling hashCode/== on Stream/Notifier objects.
  LevitReactiveNotifier? _soleDependency;
  Set<LevitReactiveNotifier>? _multipleDependencies;

  Iterable<LevitReactiveNotifier> get _subscriptions =>
      _multipleDependencies ?? [if (_soleDependency case final dep?) dep];

  bool _isSubscribed(LevitReactiveNotifier dep) =>
      identical(_soleDependency, dep) ||
      (_multipleDependencies?.contains(dep) ?? false);

  bool _isActive = false;
  bool _isClosed = false;

  // Owned snapshot, never a pooled tracker's mutable storage. Null means that
  // subscriptions were released and an observed order cannot be reused.
  List<LevitReactiveNotifier>? _orderedDependencies;

  /// Cached hash of reactive dependencies for graph notification deduplication
  int _lastReactivesHash = 0;
  int _lastReactivesLength = 0;

  /// Cached list of reactives to avoid repeated toList() allocations
  List<LxReactive>? _cachedReactivesList;

  /// Stored dependencies from initial build (to avoid double-run in constructor)
  List<LevitReactiveNotifier>? _capturedDeps;
  List<LxReactive>? _capturedReactives;

  _ComputedBase(
    Val initialValue, {
    String? name,
    bool isSensitive = false,
    bool Function(Val previous, Val current)? equals,
  }) : super(
          initialValue,
          onListen: null,
          onCancel: null,
          name: name,
          isSensitive: isSensitive,
          equals: equals,
        );

  @override
  void _protectedOnActive() {
    super._protectedOnActive();
    _onActive();
  }

  @override
  void _protectedOnInactive() {
    super._protectedOnInactive();
    _lastReactivesHash = 0;
    _lastReactivesLength = 0;
    _onInactive();
  }

  /// Called when the computed value gains its first listener.
  void _onActive();

  /// Called when the computed value loses all listeners.
  void _onInactive();

  /// Callback for dependency notifications.
  void _onDependencyChanged();

  // ---------------------------------------------------------------------------
  // Dependency Management
  // ---------------------------------------------------------------------------

  /// Clears all existing subscriptions and tracking.
  void _cleanupSubscriptions() {
    _orderedDependencies = null;
    final sole = _soleDependency;
    final multiple = _multipleDependencies;
    _soleDependency = null;
    _multipleDependencies = null;
    _graphDepth = 0;
    if (sole != null) _removeSubscription(sole);
    if (multiple != null) {
      for (final dep in multiple) {
        _removeSubscription(dep);
      }
    }
  }

  /// Subscribes to a specific dependency if not already tracked.
  bool _subscribeTo(LevitReactiveNotifier notifier) {
    if (_isSubscribed(notifier)) return false;

    if (LevitReactiveMiddleware._hasListenerMiddlewares) {
      LxSpi.runWithContext(
        LxListenerContext(
          type: 'LxComputed',
          id: identityHashCode(this),
          data: {'name': name, 'runtimeType': runtimeType.toString()},
        ),
        () {
          notifier.addListener(_onDependencyChanged);
        },
      );
    } else {
      notifier.addListener(_onDependencyChanged);
    }
    if (_multipleDependencies case final deps?) {
      deps.add(notifier);
    } else if (_soleDependency case final first?) {
      _multipleDependencies = Set.identity()
        ..add(first)
        ..add(notifier);
      _soleDependency = null;
    } else {
      _soleDependency = notifier;
    }

    final candidateDepth = notifier.graphDepth + 1;
    if (candidateDepth > graphDepth) {
      _graphDepth = candidateDepth;
    }

    return true;
  }

  /// Unsubscribes from a specific dependency.
  void _unsubscribeFrom(LevitReactiveNotifier notifier) {
    if (identical(_soleDependency, notifier)) {
      _soleDependency = null;
    } else {
      _multipleDependencies?.remove(notifier);
    }
    _removeSubscription(notifier);
  }

  void _removeSubscription(LevitReactiveNotifier notifier) {
    if (LevitReactiveMiddleware._hasListenerMiddlewares) {
      LxSpi.runWithContext(
        LxListenerContext(
          type: 'LxComputed',
          id: identityHashCode(this),
          data: {'name': name, 'runtimeType': runtimeType.toString()},
        ),
        () {
          notifier.removeListener(_onDependencyChanged);
        },
      );
    } else {
      notifier.removeListener(_onDependencyChanged);
    }
  }

  // Both stable and changed captures already own an ordered list. Scan it
  // directly after subscribing, when upstream graph depths are current.
  void _recalculateGraphDepth(List<LevitReactiveNotifier> dependencies) {
    var nextDepth = 0;
    for (var i = 0; i < dependencies.length; i++) {
      final dependencyDepth = dependencies[i].graphDepth + 1;
      if (dependencyDepth > nextDepth) {
        nextDepth = dependencyDepth;
      }
    }
    _graphDepth = nextDepth;
  }

  /// Reconciles dependencies for sync computed.
  void _reconcileDependencies(
    Iterable<LevitReactiveNotifier> newDependencies, {
    Iterable<LxReactive>? reactives,
  }) {
    // Captured dependencies are already unique. Small graphs need no temporary
    // hash set; stable graphs need only one membership/depth pass.
    if (_soleDependency == null && _multipleDependencies == null) {
      for (final dep in newDependencies) {
        _subscribeTo(dep);
      }
      // The initial capture is already a privately owned list.
      _orderedDependencies = identical(newDependencies, _capturedDeps)
          ? _capturedDeps
          : newDependencies.toList(growable: false);
      if (reactives != null) maybeNotifyGraphChange(reactives);
      return;
    }
    var same = newDependencies.length == (_multipleDependencies?.length ?? 1);
    var depth = 0;
    for (final dep in newDependencies) {
      if (!_isSubscribed(dep)) same = false;
      final candidate = dep.graphDepth + 1;
      if (candidate > depth) depth = candidate;
    }
    if (same) {
      _graphDepth = depth;
      _orderedDependencies = newDependencies.toList(growable: false);
      return;
    }

    // A large recapture already uses the tracker's dependency set.
    final currentDeps = _subscriptions.toList(growable: false);
    for (final dep in currentDeps) {
      if (!newDependencies.contains(dep)) {
        _unsubscribeFrom(dep);
      }
    }
    for (final dep in newDependencies) {
      _subscribeTo(dep);
    }
    final ordered = newDependencies.toList(growable: false);
    _recalculateGraphDepth(ordered);
    _orderedDependencies = ordered;

    // Emit graph event after subscriptions match the new dependency set.
    if (reactives != null) {
      maybeNotifyGraphChange(reactives);
    }
  }

  /// Notifies observers of a dependency graph change only if the tracked
  /// reactives have actually changed.
  ///
  /// Internal/subclass hook used by computed implementations to report
  /// dependency edges to middleware and monitors.
  void maybeNotifyGraphChange(Iterable<LxReactive> reactives) {
    if (reactives.isEmpty && _lastReactivesLength == 0) return;

    int hash = 0;
    int length = 0;
    for (final r in reactives) {
      hash ^= identityHashCode(r);
      length++;
    }

    if (hash == _lastReactivesHash && length == _lastReactivesLength) {
      return;
    }

    _lastReactivesHash = hash;
    _lastReactivesLength = length;

    // Reuse list input when available to avoid extra allocations.
    if (reactives is List<LxReactive>) {
      _cachedReactivesList = reactives;
    } else {
      _cachedReactivesList = reactives.toList(growable: false);
    }

    _LevitReactiveMiddlewareChain.applyGraphChange(this, _cachedReactivesList!);
  }

  // ---------------------------------------------------------------------------
  // Reactive API
  // ---------------------------------------------------------------------------

  @override
  FutureOr<void> _cleanupBinding() {
    _cleanupSubscriptions();
    return null;
  }

  @override
  FutureOr<void> _closeSyncOrAsync() {
    _isClosed = true;
    return super._closeSyncOrAsync();
  }

  /// Derives a new [LxStream] by applying [transformer] to this computed's
  /// broadcast [stream].
  ///
  /// The caller owns the returned [LxStream] and is responsible for calling
  /// [LxReactive.close] (or owning it via a controller/scope) when no longer
  /// needed.
  LxStream<R> transform<R>(Stream<R> Function(Stream<Val> stream) transformer) {
    return LxStream<R>(transformer(stream));
  }
}

/// Captures all dependencies into a set (for Sync Computed).
class _DependencyTracker implements LevitReactiveObserver {
  // Small graphs use list storage; larger graphs switch to set semantics.
  static const _listLimit = 8;
  final List<LevitReactiveNotifier> _listDeps = [];
  final Set<LevitReactiveNotifier> _setDeps = Set.identity();
  bool _useSet = false;
  List<LevitReactiveNotifier>? _expected;
  Set<LevitReactiveNotifier>? _expectedSet;
  int _matched = 0;
  int _repeatIndex = 0;

  final Set<LxReactive> reactives =
      Set.identity(); // Graph reporting for middleware/monitoring.
  bool trackReactives = false;

  bool hasCollectionReads = false;

  // Whether unobserved computed values read by this capture may return their
  // memoized value. Recomputations of active values read them directly.
  bool reusesPullValues = false;

  _DependencyTracker();

  void clear() {
    hasCollectionReads = false;
    reusesPullValues = false;
    // A matching read order never fills the fallback capture containers.
    if (_expected == null) {
      _listDeps.clear();
      if (_useSet) _setDeps.clear();
    }
    _expected = null;
    _expectedSet = null;
    _matched = 0;
    _repeatIndex = 0;
    _useSet = false;
    if (trackReactives) reactives.clear();
  }

  void expect(List<LevitReactiveNotifier>? dependencies,
      [Set<LevitReactiveNotifier>? subscriptions]) {
    _expected = dependencies;
    _expectedSet = subscriptions;
  }

  bool matches(List<LevitReactiveNotifier>? dependencies) =>
      _expected != null &&
      identical(_expected, dependencies) &&
      _matched == _expected!.length;

  Iterable<LevitReactiveNotifier> get dependencies {
    if (_expected != null) _captureMatchedPrefix();
    return _useSet ? _setDeps : _listDeps;
  }

  void _captureMatchedPrefix() {
    final expected = _expected!;
    _expected = null;
    for (var i = 0; i < _matched; i++) {
      _add(expected[i]);
    }
  }

  // Keep the common ordered read small enough to inline. Repeated or changed
  // reads still go through the full identity checks.
  @pragma('vm:prefer-inline')
  void _add(LevitReactiveNotifier dep) {
    final expected = _expected;
    if (expected != null &&
        _matched < expected.length &&
        identical(expected[_matched], dep)) {
      _matched++;
      return;
    }
    _addUnmatched(dep);
  }

  void _addUnmatched(LevitReactiveNotifier dep) {
    final expected = _expected;
    if (expected != null) {
      // Once every dependency has been seen, another pass in the same
      // order needs only an identity check. Other reads fall back below.
      if (_matched == expected.length &&
          _repeatIndex < expected.length &&
          identical(expected[_repeatIndex], dep)) {
        _repeatIndex++;
        if (_repeatIndex == expected.length) _repeatIndex = 0;
        return;
      }
      // Only after the entire order matches is every subscription a duplicate.
      // A wide partial match switches to identity capture once, keeping a
      // second pass over the same inputs linear even for pull-only reads.
      if (_matched <= _listLimit) {
        for (var i = 0; i < _matched; i++) {
          if (identical(expected[i], dep)) return;
        }
      } else if (_matched == expected.length &&
          (_expectedSet?.contains(dep) ?? false)) {
        return;
      }
      _captureMatchedPrefix();
    }
    if (_useSet) {
      _setDeps.add(dep);
      return;
    }

    if (_listDeps.contains(dep)) return;

    if (_listDeps.length >= _listLimit) {
      _useSet = true;
      _setDeps.addAll(_listDeps);
      _setDeps.add(dep);
    } else {
      _listDeps.add(dep);
    }
  }

  @override
  void addNotifier(LevitReactiveNotifier notifier) => _add(notifier);

  @override
  void addReactive(LxReactive reactive) {
    if (trackReactives) reactives.add(reactive);
  }
}

/// Immediately subscribes to dependencies (for Async Computed).
class _AsyncLiveTracker implements LevitReactiveObserver {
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

/// Extension to create an [LxComputed] from a synchronous function.
///
/// {@category Reactive State}
extension LxFunctionExtension<T> on T Function() {
  /// Transforms this function into an [LxComputed] value.
  ///
  /// ```dart
  /// final count = 0.lx;
  /// final doubled = (() => count.value * 2).lx;
  /// ```
  LxComputed<T> get lx => LxComputed<T>(this);

  /// Transforms this function into an [LxComputed] value with static dependencies.
  ///
  /// The dependency graph is captured once per active lifecycle and reused until
  /// all listeners detach.
  LxComputed<T> get lxStatic => LxComputed<T>(this, staticDeps: true);
}

/// Extension to create an [LxAsyncComputed] from an asynchronous function.
///
/// {@category Reactive State}
extension LxAsyncFunctionExtension<T> on Future<T> Function() {
  /// Transforms this async function into an [LxAsyncComputed] value.
  ///
  /// ```dart
  /// final userId = 1.lx;
  /// final user = (() => fetchUser(userId.value)).lx;
  /// ```
  LxAsyncComputed<T> get lx => LxComputed.async<T>(this);

  /// Transforms this async function into an [LxAsyncComputed] value with static dependencies.
  ///
  /// The dependency graph is captured once per active lifecycle and reused until
  /// all listeners detach.
  LxAsyncComputed<T> get lxStatic =>
      LxComputed.async<T>(this, staticDeps: true);
}
