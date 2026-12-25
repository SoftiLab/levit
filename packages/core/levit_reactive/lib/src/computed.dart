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

/// A value derived from other reactive objects.
///
/// [LxComputed] automatically tracks its dependencies and re-evaluates
/// when they change. The constructor computes the first value. Later
/// calculations are lazy and memoized. Dynamic tracking verifies each read
/// before reusing an unchanged dependency order; conditional or reordered
/// reads still update subscriptions automatically.
///
/// The computation runs again only if one of its dependencies has another
/// result. In a chain of computed values, a change therefore stops at the first
/// value that stays equal.
///
/// A computed value without listeners does not subscribe to its dependencies.
/// It keeps its last result and compares them when it is read or observed
/// again, so reopening a screen does not repeat the work. While a dependency
/// graph observer such as a monitor is attached, a read outside an observer
/// computes each time.
///
/// Read only reactive state in the computation. Changes of anything else, such
/// as a plain field or the current time, go unnoticed until you call [refresh].
/// That invalidates downstream readers as well, with or without listeners.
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

  // Logical times at which this value last read its inputs, and at which it
  // was last known to match them.
  int _computedAt = 0;
  int _verifiedAt = 0;
  // A read recomputed this value before its input's notification arrived. That
  // notification then has nothing left to invalidate.
  bool _ranAhead = false;
  bool _isRunningAhead = false;
  // The value produced ahead still has to be announced to listeners.
  bool _aheadValuePending = false;
  // Observing an input can change it, for example by starting its producer.
  // Such a change is handled once the result that read the input is published.
  bool _isConnecting = false;
  bool _changedWhileConnecting = false;

  // How many listeners read this value again when notified, and so see its
  // error. Other listeners only learn of a failure from the write.
  int _readers = 0;
  // Readers were told about a failure, so they have to hear of the recovery
  // even if the result is the same as before.
  bool _announcedFailure = false;

  final bool _staticDeps;
  final bool _eager;
  bool _hasStaticGraph = false;

  // The inputs in [_orderedDependencies] can't prove that the last result is
  // still valid: it failed, was refreshed explicitly, or was not recorded.
  bool _mustRun = false;

  // Reports [refresh] to observers that receive the sources instead of this
  // value, and so could not see it otherwise.
  LevitReactiveNotifier? _refreshSignal;
  // Whether the recorded inputs include single collection entries. Their
  // channels end with the last observer. The version of the collection still
  // tells whether the result is current.
  bool _readsEntries = false;
  // Whether whole collections were recorded where entries were read. That is
  // enough to compare inputs, but not to observe them.
  bool _hasCoarseInputs = false;
  static const int _maxRetainedEntries = 64;
  // Values whose inputs change between almost every untracked read gain
  // nothing from recording them. After repeated misses, a run of reads skips
  // dependency capture.
  int _missStreak = 0;
  int _bypassReads = 0;
  static const int _missLimit = 4;
  static const int _bypassLength = 32;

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
  ///   than deferring until the next read. If that fails, computed values and
  ///   widgets that read this value get the error from their next read. With
  ///   any other listener or a stream subscriber, the write throws it as well.
  /// - [name]: Optional visible diagnostic label.
  /// - [isSensitive]: Redacts diagnostic values from initialization. When
  ///   `false` (the default), the value is still redacted while it reads a
  ///   sensitive source; assign `false` to [LxReactive.isSensitive] to opt out.
  LxComputed(
    this._compute, {
    bool Function(T previous, T current)? equals,
    bool staticDeps = false,
    bool eager = false,
    String? name,
    bool isSensitive = false,
  })  : _staticDeps = staticDeps,
        _eager = eager,
        super(
          _computeInitial(name, _compute),
          name: name,
          // The initial capture above precedes initialization observers.
          isSensitive: isSensitive || _initialReadsSensitive,
          equals: equals,
        ) {
    // Without listeners, every use compares the recorded inputs first.
    _isDirty = true;
    _computedAt = _verifiedAt = _LevitReactiveCore._clock;
    // Initial dependencies are reused on first activation to avoid a second run.
    if (_initialDepStack.isNotEmpty) {
      final tracker = _initialDepStack.removeLast();
      _readsEntries = tracker.hasCollectionReads;
      _recordDependencies(tracker);
      if (tracker.trackReactives) {
        maybeNotifyGraphChange(tracker.reactives.toList());
      }
      _releaseTracker(tracker);
    }
  }

  static bool get _initialReadsSensitive =>
      LxBase._hasSensitiveSources &&
      _initialDepStack.isNotEmpty &&
      _initialDepStack.last.dependencies.any(_ComputedBase._isSensitiveSource);

  static T _computeInitial<T>(String? name, T Function() compute) {
    // Capture first dependency graph during initial compute.
    final tracker = _getTracker();
    tracker.trackReactives = LevitReactiveMiddleware._hasGraphChangeMiddlewares;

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
  /// - [showWaiting]: Deprecated alias, scheduled for removal in 0.5.0.
  ///   A non-null [emitWaitingOnRecompute] takes precedence, including
  ///   `false`. If both are omitted, the effective value is `false`.
  /// - [staticDeps]: Locks the dependency graph after the first settled run.
  /// - [initial]: Optional non-null seed value (initial status starts as
  ///   [LxSuccess] holding [initial] before first activation).
  /// - [name]: Optional visible diagnostic label.
  /// - [isSensitive]: Redacts diagnostic values from initialization. When
  ///   `false` (the default), the value is still redacted while it reads a
  ///   sensitive source; assign `false` to [LxReactive.isSensitive] to opt out.
  /// - [concurrency]: Admission policy for overlapping invalidations
  ///   ([LxAsyncConcurrency.latest] by default).
  /// {@endtemplate}
  ///
  /// Creates a lazy asynchronous computed value from [compute].
  static LxAsyncComputed<T> async<T>(
    Future<T> Function() compute, {
    bool Function(T previous, T current)? equals,
    bool? emitWaitingOnRecompute,
    @Deprecated('Use emitWaitingOnRecompute. Removal planned for 0.5.0.')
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
    @Deprecated('Use emitWaitingOnRecompute. Removal planned for 0.5.0.')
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
    if (_activationDepth >= _maxNesting) {
      // Its new listener doesn't miss anything: activating compares the inputs.
      _deferredActivations.add(this);
      return;
    }
    _activationDepth++;
    try {
      _activate();
    } finally {
      _activationDepth--;
      if (_activationDepth == 0 && _deferredActivations.isNotEmpty) {
        _activateDeferred();
      }
    }
  }

  // Observing a value observes its inputs in turn, and releasing it releases
  // them. Work lists take over from recursion in graphs that are deeper than
  // this, so the depth is not limited by the size of the stack.
  static const int _maxNesting = 64;
  static int _activationDepth = 0;
  static int _releaseDepth = 0;
  static final List<LxComputed<Object?>> _deferredActivations = [];
  static final List<LxComputed<Object?>> _deferredReleases = [];

  @pragma('vm:never-inline')
  static void _activateDeferred() {
    Object? firstError;
    StackTrace? firstStack;
    _activationDepth++;
    while (_deferredActivations.isNotEmpty) {
      final computed = _deferredActivations.removeLast();
      if (computed._isClosed || !computed._isActive) continue;
      try {
        computed._activate();
      } catch (error, stack) {
        if (firstError != null) {
          _reportFurtherListenerError(error, stack);
        }
        firstError ??= error;
        firstStack ??= stack;
      }
    }
    _activationDepth--;
    if (firstError != null) Error.throwWithStackTrace(firstError, firstStack!);
  }

  void _activate() {
    // Graph observers expect the edges of every activation.
    if (LevitReactiveMiddleware._hasGraphChangeMiddlewares &&
        _lastReactivesLength == 0) {
      _mustRun = true;
    }
    if (_mustRun || _hasCoarseInputs || !_isUnchanged()) {
      _recompute();
      return;
    }

    // Keep the last result and only observe what it was computed from.
    final deps = _reopenEntries(_orderedDependencies!);
    _isDirty = false;
    _isConnecting = true;
    _changedWhileConnecting = false;
    try {
      _hasStaticGraph = _staticDeps;
      _reconcileDependencies(deps);
    } finally {
      _isConnecting = false;
    }
    if (_changedWhileConnecting) {
      _changedWhileConnecting = false;
      _onDependencyChanged();
    }
  }

  @override
  void _onInactive() {
    _isActive = false;
    _hasStaticGraph = false;
    _isDirty = true;
    _notifiedDirty = false;
    _pendingEagerRecompute = false;
    _hasPendingValueNotification = false;
    _ranAhead = false;
    _aheadValuePending = false;
    _readers = 0;
    _announcedFailure = false;
    if (_releaseDepth >= _maxNesting) {
      _deferredReleases.add(this);
      return;
    }
    _releaseDepth++;
    try {
      _releaseInputs();
      if (_releaseDepth > 1) return;
      while (_deferredReleases.isNotEmpty) {
        final computed = _deferredReleases.removeLast();
        if (!computed._isActive) computed._releaseInputs();
      }
    } finally {
      _releaseDepth--;
    }
  }

  void _releaseInputs() {
    // The recorded inputs still tell whether the result is current when this
    // value is used again.
    var deps = _orderedDependencies;
    if (_readsEntries && deps != null && deps.length > _maxRetainedEntries) {
      deps = _coarsen(deps);
      _readsEntries = false;
      _hasCoarseInputs = true;
    }
    final depth = _graphDepth;
    _cleanupSubscriptions();
    _orderedDependencies = deps;
    if (deps != null) _graphDepth = depth;
  }

  // Many entries would keep as many closed channels in memory.
  static List<LevitReactiveNotifier> _coarsen(
          List<LevitReactiveNotifier> deps) =>
      (LinkedHashSet<LevitReactiveNotifier>.identity()
            ..addAll(deps.map(
              (dep) => dep is _EntryChannel ? dep.collection : dep,
            )))
          .toList(growable: false);

  List<LevitReactiveNotifier> _reopenEntries(List<LevitReactiveNotifier> deps) {
    if (!_readsEntries) return deps;
    final reopened = [
      for (final dep in deps)
        dep is _EntryChannel && dep.isDisposed
            ? dep.collection._channel(dep.kind, dep.address)
            : dep,
    ];
    return _orderedDependencies = List.of(reopened, growable: false);
  }

  // The state that [dep] had at [time] is gone or can't be verified.
  @pragma('vm:prefer-inline')
  static bool _changedAfter(LevitReactiveNotifier dep, int time) =>
      dep._version > time || (dep._disposed && _closedChangedAfter(dep, time));

  static bool _closedChangedAfter(LevitReactiveNotifier dep, int time) =>
      dep is! _EntryChannel || _changedAfter(dep.collection, time);

  void _recordDependencies(_DependencyTracker tracker) {
    if (tracker.matches(_orderedDependencies)) return;
    final deps = tracker.dependencies.toList(growable: false);
    _orderedDependencies = deps;
    _recalculateGraphDepth(deps);
  }

  @override
  void _propagateNotify() {
    if (_pendingEagerRecompute) {
      _pendingEagerRecompute = false;
      final hadPending = _hasPendingValueNotification;
      if (!_isClosed && _isActive && _isDirty) {
        _refreshEagerly();
      }
      if (hadPending &&
          _hasPendingValueNotification &&
          !_isPendingPropagate &&
          !_isPendingSyncBatch) {
        _hasPendingValueNotification = false;
        _emitAheadValue();
        super._propagateNotify();
      }
      // Otherwise this value is queued again and announces itself then.
      return;
    }
    _hasPendingValueNotification = false;
    if (_isDirty) {
      _aheadValuePending = false;
    } else {
      _emitAheadValue();
    }
    super._propagateNotify();
  }

  void _emitAheadValue() {
    if (!_aheadValuePending) return;
    _aheadValuePending = false;
    _emitToStream();
  }

  @override
  void _emitToStream() {
    if (!_isRunningAhead) super._emitToStream();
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
    if (_isConnecting) {
      _changedWhileConnecting = true;
      return;
    }
    if (_ranAhead) {
      if (!_isDirty && !_isComputing && !_hasNewerInput()) {
        if (_aheadValuePending) _announceAhead();
        return;
      }
      _ranAhead = false;
    }
    if ((!_isDirty || _hasComputeError) && !_isComputing) {
      // Stream listeners require eager recompute to push latest value.
      if (_hasStreamListener || _eager) {
        _isDirty = true;
        if (_LevitReactiveCore._isPropagating ||
            _LevitReactiveCore._batchDepth > 0) {
          _pendingEagerRecompute = true;
          _notifyListenersOnly();
        } else {
          _refreshEagerly();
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

  @pragma('vm:prefer-inline')
  void _refreshEagerly() {
    try {
      _ensureFresh();
    } catch (error, stack) {
      if (_readers == 0) rethrow;
      _announceFailure(error, stack);
    }
  }

  // Readers get the error when they read, as from a lazy value. The write
  // still throws if anyone else observes this value.
  @pragma('vm:never-inline')
  void _announceFailure(Object error, StackTrace stack) {
    final isHandled = !_hasStreamListener && _readers >= _listenerCount;
    _announcedFailure = true;
    try {
      _publishMutation();
    } catch (listenerError, listenerStack) {
      if (isHandled) rethrow;
      _reportFurtherListenerError(listenerError, listenerStack);
    }
    if (!isHandled) Error.throwWithStackTrace(error, stack);
  }

  void _addReader(void Function() listener) {
    _readers++;
    addListener(listener);
  }

  void _removeReader(void Function() listener) {
    if (_readers > 0) _readers--;
    removeListener(listener);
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
    if (_isClosed || _isComputing) {
      _failedInput = null;
      return;
    }
    _pendingEagerRecompute = false;

    // Static dependency mode skips graph tracking after first successful capture.
    if (_staticDeps && _hasStaticGraph) {
      final previousProxy = _LevitReactiveCore.proxy;
      _LevitReactiveCore.proxy = null;
      T resultValue;
      try {
        _isComputing = true;
        resultValue = _LevitReactiveCore._asyncTrackerDepth > 0
            ? _ZoneFrame.run(
                {_LevitReactiveCore.asyncComputedTrackerZoneKey: null},
                _compute,
              )
            : _compute();
      } catch (_) {
        if (_orderedDependencies case final deps?) {
          _inheritSensitivity(deps);
        }
        _recordFailure();
        rethrow;
      } finally {
        _failedInput = null;
        _LevitReactiveCore.proxy = previousProxy;
        _isComputing = false;
      }

      if (_orderedDependencies case final deps?) {
        _inheritSensitivity(deps);
      }
      _publishResult(resultValue, _LevitReactiveCore._clock);
      return;
    }

    final tracker = _getTracker();
    tracker.trackReactives = LevitReactiveMiddleware._hasGraphChangeMiddlewares;
    // Verify reads against the last successful order, including repeated
    // passes. A change in membership falls back to full dependency capture.
    tracker.expect(_orderedDependencies, _multipleDependencies);
    final previousProxy = _LevitReactiveCore.proxy;
    // Nobody is going to observe what an untracked read finds.
    tracker.isCoarse = !_isActive &&
        (previousProxy == null
            ? _LevitReactiveCore._asyncTrackerDepth == 0
            : previousProxy is _DependencyTracker && previousProxy.isCoarse);
    _LevitReactiveCore.proxy = tracker;
    final T resultValue;
    try {
      _isComputing = true;
      resultValue = _compute();
    } catch (_) {
      _failedInput = null;
      _LevitReactiveCore.proxy = previousProxy;
      try {
        _recordFailure();
        _connectAfterFailure(tracker);
      } finally {
        _isComputing = false;
        _releaseTracker(tracker);
      }
      rethrow;
    }
    _failedInput = null;
    _LevitReactiveCore.proxy = previousProxy;
    _isComputing = false;

    // Nearly every run reads what the last one read, in the same order.
    if (_isActive &&
        _isObservingInputs &&
        tracker.matches(_orderedDependencies) &&
        !tracker.trackReactives &&
        !_mayInheritSensitivity) {
      if (_staticDeps) _hasStaticGraph = true;
      _releaseTracker(tracker);
      // Membership is unchanged, but upstream depth can still change.
      _recalculateGraphDepth(_orderedDependencies!);
      _publishResult(resultValue, _LevitReactiveCore._clock);
      return;
    }

    try {
      _connectAndPublish(tracker, resultValue);
    } finally {
      // Also release on comparator, notification, or middleware errors.
      _releaseTracker(tracker);
    }
  }

  void _connectAndPublish(_DependencyTracker tracker, T result) {
    _inheritTrackedSensitivity(tracker, _orderedDependencies);
    // Observe the inputs before publishing. A listener can write to them, or
    // release the last other observer that keeps a collection entry alive.
    final readAt = _LevitReactiveCore._clock;
    _readsEntries = tracker.hasCollectionReads;
    _hasCoarseInputs = tracker.isCoarse && tracker.replacedEntries;
    if (_isActive && !_isClosed) {
      _connect(tracker);
    } else {
      _recordDependencies(tracker);
      if (tracker.trackReactives) maybeNotifyGraphChange(tracker.reactives);
    }
    try {
      _publishResult(result, readAt);
    } finally {
      if (_changedWhileConnecting) {
        _changedWhileConnecting = false;
        _onDependencyChanged();
      }
    }
  }

  void _recordFailure() {
    _hasComputeError = true;
    _mustRun = true;
    _isDirty = true;
    _notifiedDirty = false;
  }

  void _connectAfterFailure(_DependencyTracker tracker) {
    _inheritTrackedSensitivity(tracker, _orderedDependencies);
    if (!_isActive || _isClosed) {
      // The reader observes what this run read before it failed.
      _recordDependencies(tracker);
      return;
    }
    // Keep the last successful inputs plus the reads that can repair this
    // failed branch. A successful pass restores exact tracking.
    final recovery = LinkedHashSet<LevitReactiveNotifier>.identity()
      ..addAll(_subscriptions)
      ..addAll(tracker.dependencies);
    _reconcileDependencies(recovery);
    // An invalidated input stays silent until it is read, and the failed run
    // may not have reached it. Its next change has to reach this value.
    for (final dep in recovery) {
      if (dep is LxComputed &&
          dep._isActive &&
          dep._isDirty &&
          !dep._hasComputeError) {
        try {
          dep._ensureFresh();
        } catch (_) {
          // It announces its own recovery.
        }
      }
    }
  }

  void _connect(_DependencyTracker tracker) {
    _isConnecting = true;
    _changedWhileConnecting = false;
    try {
      if (_staticDeps) _hasStaticGraph = true;
      final deps = _orderedDependencies;
      if (deps != null && _isObservingInputs && tracker.matches(deps)) {
        _recalculateGraphDepth(deps);
      } else {
        // Inputs recorded without listeners still have to be observed.
        _reconcileDependencies(
          tracker.matches(deps) ? deps! : tracker.dependencies,
          reactives: tracker.trackReactives ? tracker.reactives : null,
        );
      }
    } finally {
      _isConnecting = false;
    }
  }

  void _publishResult(T result, int readAt) {
    final recovered = _hasComputeError;
    _hasComputeError = false;
    _mustRun = false;
    // Without listeners, or if the computation released the last one, the next
    // use has to compare the inputs.
    _isDirty = !_isActive;
    final notify = !_notifiedDirty && !_isRunningAhead;
    _notifiedDirty = false;
    _computedAt = _verifiedAt = readAt;

    final announcesRecovery = _announcedFailure && notify && _isActive;
    _announcedFailure = false;

    final version = _version;
    final isSame = _isEqual(_value, result);
    if (isSame) {
      if (identical(result, _value) && !_isImmutable(result)) {
        // The same object can have changed in place, so what depends on it
        // has to run again.
        _touch();
        if (notify && _isActive && !announcesRecovery) {
          if (_controller != null) _emitToStream();
          _notifyListenersOnly();
        }
      }
    } else if (!_isActive) {
      _value = result;
      _touch();
    } else if (LevitReactiveMiddleware._hasSetMiddlewares ||
        LevitReactiveMiddleware._hasBatchMiddlewares) {
      _setValueInternal(result, notifyListeners: notify);
    } else {
      _value = result;
      _touch();
      if (_controller != null) _emitToStream();
      if (notify) _publishMutation();
    }
    // A reader can have handled the error, so even the old result is news.
    final isUnpublished = isSame || _version == version;
    if (recovered && _version == version) _touch();
    if (!_isRunningAhead && _version != version) _aheadValuePending = false;
    if (announcesRecovery && isUnpublished) _publishMutation();
  }

  @pragma('vm:prefer-inline')
  static bool _isImmutable(Object? value) =>
      value == null ||
      value is num ||
      value is String ||
      value is bool ||
      value is Enum;

  /// Brings the value up to date, running the computation only if one of its
  /// inputs has really changed.
  @pragma('vm:prefer-inline')
  void _ensureFresh() {
    if (_isStale) _refreshStale();
  }

  /// Whether the inputs have to be compared before the value can be used.
  @pragma('vm:prefer-inline')
  bool get _isStale {
    if (_isComputing) return false;
    if (_isDirty) {
      // Without listeners, one comparison serves until the next write.
      return _isActive ||
          _mustRun ||
          _orderedDependencies == null ||
          _verifiedAt < _LevitReactiveCore._sourceClock;
    }
    return _LevitReactiveCore._mayHaveQueuedUpdates &&
        _verifiedAt < _LevitReactiveCore._sourceClock;
  }

  bool _isVerifying = false;
  bool _inRefreshPath = false;

  static int _nesting = 0;

  // An input that just failed hands its error to the value that reads it
  // again, instead of failing a second time.
  static LxComputed<Object?>? _failedInput;
  static Object _failure = const LxCancelledException();
  static StackTrace _failureStack = StackTrace.empty;

  void _refreshStale() {
    if (identical(_failedInput, this)) {
      final error = _failure;
      final stack = _failureStack;
      _failedInput = null;
      _failure = const LxCancelledException();
      _failureStack = StackTrace.empty;
      Error.throwWithStackTrace(error, stack);
    }
    if (_nesting >= _maxNesting) {
      _refreshDeep();
      return;
    }
    _nesting++;
    try {
      _refresh();
    } finally {
      _nesting--;
    }
  }

  @pragma('vm:prefer-inline')
  void _refresh() {
    if (!_isDirty) {
      _verifyInputs();
    } else if (_mustRun || !_isUnchanged()) {
      _recompute();
    } else if (_isActive) {
      _isDirty = false;
      _notifiedDirty = false;
    }
  }

  // The values that wait for their inputs in [_refreshDeep], and the next input
  // to look at in each. Every update of a deep graph uses them again, because
  // building new lists took about a fifth of its time. A refresh that starts
  // while another one computes a value continues behind its entries.
  static const int _initialPath = 128;
  static const int _retainedPath = 1024;
  static List<LxComputed<Object?>?> _path = List.filled(_initialPath, null);
  static List<int> _positions = List.filled(_initialPath, 0);
  static int _pathLength = 0;

  @pragma('vm:prefer-inline')
  static void _pushToPath(LxComputed<Object?> computed) {
    final index = _pathLength;
    if (index == _path.length) _resizePath(index * 2);
    computed._inRefreshPath = true;
    _path[index] = computed;
    _positions[index] = 0;
    _pathLength = index + 1;
  }

  @pragma('vm:never-inline')
  static void _resizePath(int size) {
    _path = List.filled(size, null)..setRange(0, _pathLength, _path);
    _positions = List.filled(size, 0)..setRange(0, _pathLength, _positions);
  }

  // Refreshes stale inputs before the values that read them, in the order in
  // which recursion would. Every value then finds its inputs up to date.
  @pragma('vm:never-inline')
  void _refreshDeep() {
    final start = _pathLength;
    _pushToPath(this);
    try {
      while (true) {
        final top = _pathLength - 1;
        final current = _path[top]!;
        final stale = current._nextStaleInput(top);
        if (stale != null) {
          _pushToPath(stale);
          continue;
        }
        current._inRefreshPath = false;
        _path[top] = null;
        _pathLength = top;
        if (top == start) {
          current._refresh();
          return;
        }
        try {
          current._refresh();
        } catch (error, stack) {
          _failedInput = current;
          _failure = error;
          _failureStack = stack;
          // The reader fails, or handles the error, before any further input.
          // It has no inputs left if this one closed it.
          final reader = top - 1;
          _positions[reader] = _path[reader]!._orderedDependencies?.length ?? 0;
        }
      }
    } finally {
      // An unexpected error must not leave entries to an outer refresh.
      for (var i = start; i < _pathLength; i++) {
        _path[i]?._inRefreshPath = false;
        _path[i] = null;
      }
      _pathLength = start;
      // Release storage after an unusually deep graph.
      if (start == 0 && _path.length > _retainedPath) _resizePath(_initialPath);
    }
  }

  // [index] is the place of this value in [_path].
  LxComputed<Object?>? _nextStaleInput(int index) {
    final deps = _orderedDependencies;
    if (deps == null) return null;
    for (var i = _positions[index]; i < deps.length; i++) {
      // A changed input decides. The next run may not read the others.
      if (i > 0 && !_mustRun && _changedAfter(deps[i - 1], _computedAt)) break;
      final dep = deps[i];
      if (dep is LxComputed) {
        if (!identical(dep, this) &&
            (dep._isComputing || dep._isVerifying || dep._inRefreshPath)) {
          throw StateError('Circular LxComputed dependency detected.');
        }
        if (dep._isStale) {
          _positions[index] = i + 1;
          return dep;
        }
      }
    }
    return null;
  }

  /// Whether the recorded inputs still have the state that led to the value.
  @pragma('vm:prefer-inline')
  bool _isUnchanged() {
    if (_orderedDependencies == null) return false;
    // Nothing at all was written since the last comparison. An observed value
    // still has to visit its inputs: one that stays invalidated is silent, so
    // its next change would not arrive here.
    final now = _LevitReactiveCore._sourceClock;
    if (!_isActive && _verifiedAt >= now) return true;
    if (_hasChangedInput()) return false;
    _verifiedAt = now;
    return true;
  }

  @pragma('vm:never-inline')
  void _ensureFreshForReader() {
    try {
      _ensureFresh();
    } catch (_) {
      // A reader that never saw a result needs this value to recover.
      super.value;
      rethrow;
    }
  }

  // An open batch or a running propagation can hold a change to an input that
  // has not invalidated this value yet. Compare inputs directly, so a read
  // never combines a new source value with a result derived from the old one.
  @pragma('vm:never-inline')
  void _verifyInputs() {
    final now = _LevitReactiveCore._sourceClock;
    if (!_hasChangedInput()) {
      _verifiedAt = now;
      return;
    }

    _isDirty = true;
    _isRunningAhead = true;
    final version = _version;
    try {
      _recompute();
      _ranAhead = true;
    } finally {
      _isRunningAhead = false;
    }
    if (_version != version) {
      _aheadValuePending = true;
      _announceAhead();
    }
  }

  bool _hasChangedInput() {
    final deps = _orderedDependencies;
    if (deps == null) return false;
    _isVerifying = true;
    try {
      for (var i = 0; i < deps.length; i++) {
        final dep = deps[i];
        if (dep is LxComputed) {
          if (!identical(dep, this) && (dep._isComputing || dep._isVerifying)) {
            throw StateError('Circular LxComputed dependency detected.');
          }
          try {
            dep._ensureFresh();
          } catch (error, stack) {
            // Recomputing reads the failing input again and reports its error.
            _failedInput = dep;
            _failure = error;
            _failureStack = stack;
            return true;
          }
        }
        if (_changedAfter(dep, _computedAt)) return true;
      }
      return false;
    } finally {
      _isVerifying = false;
    }
  }

  bool _hasNewerInput() {
    final deps = _orderedDependencies;
    if (deps == null) return false;
    for (var i = 0; i < deps.length; i++) {
      final dep = deps[i];
      if (dep._version > _computedAt || (dep is LxComputed && dep._isDirty)) {
        return true;
      }
    }
    return false;
  }

  // Never notifies inside the read itself: listeners run with the update that
  // is already pending, as they would for any other change in it.
  void _announceAhead() {
    _hasPendingValueNotification = true;
    final asyncBatch = _LevitReactiveCore._asyncBatchDepth > 0
        ? _LevitReactiveCore._currentAsyncBatch
        : null;
    if (asyncBatch != null) {
      asyncBatch.notifiers.add(this);
      return;
    }
    if (_enqueueDuringUpdate()) return;
    // The read came from outside the asynchronous batch that wrote the input.
    scheduleMicrotask(() {
      if (!_aheadValuePending || _isClosed || !_isActive) return;
      _LevitReactiveCore._deliver([this]);
    });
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
      if (_isDirty || _LevitReactiveCore._mayHaveQueuedUpdates) {
        _ensureFreshForReader();
      }
      return super.value;
    }

    return _readInactive();
  }

  // Without listeners, a value subscribes to nothing. It compares the inputs
  // of its last run instead, so all readers share one run per change.
  @pragma('vm:never-inline')
  T _readInactive() {
    if (_isComputing) return _value;

    LevitReactiveObserver? consumer = _LevitReactiveCore.proxy;
    if (consumer == null && _LevitReactiveCore._asyncTrackerDepth > 0) {
      // After an `await`, the observer is only reachable through the zone.
      final tracker =
          Zone.current[_LevitReactiveCore.asyncComputedTrackerZoneKey];
      if (tracker is LevitReactiveObserver) consumer = tracker;
    }

    if (_isClosed) return _computeUnrecorded(consumer);
    if (consumer == null) {
      if (LevitReactiveMiddleware._hasGraphChangeMiddlewares) {
        return _computeUnrecorded(null);
      }
      if (_bypassReads > 0) {
        _bypassReads--;
        return _compute();
      }
      if (!_mustRun && _isUnchanged()) {
        _missStreak = 0;
        return _value;
      }
      if (++_missStreak >= _missLimit) {
        // One more miss after this run starts the next one.
        _missStreak = _missLimit - 1;
        _bypassReads = _bypassLength;
      }
      _recompute();
      return _value;
    }

    if (consumer is! LevitComputedObserver) {
      // This observer can't subscribe to the value, so it receives the reads.
      consumer.addNotifier(_refreshSignal ??= _RefreshSignal(this));
      return _computeUnrecorded(consumer);
    }

    try {
      _ensureFresh();
    } catch (_) {
      // Nothing can subscribe to a value that has none. What it read before
      // the failure, or a refresh, can repair the reader.
      consumer.addNotifier(_refreshSignal ??= _RefreshSignal(this));
      for (final dep in _orderedDependencies ?? const []) {
        consumer.addNotifier(dep);
      }
      rethrow;
    }
    _reportRead(consumer);
    return _value;
  }

  // Observers capture the reads directly; otherwise only graph diagnostics
  // need a temporary tracker.
  T _computeUnrecorded(LevitReactiveObserver? consumer) =>
      consumer != null || !LevitReactiveMiddleware._hasGraphChangeMiddlewares
          ? _compute()
          : _readWithGraphCapture();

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
  /// The next read computes the value again. If active (and not currently
  /// computing), it recomputes immediately and notifies listeners if the value
  /// differs according to [equals], or if the computation returned the same
  /// object again, because that object can have changed in place. Numbers,
  /// strings, booleans, enums and `null` can't, and stay silent.
  @override
  void refresh() {
    _mustRun = true;
    _isDirty = true;
    // Non-reactive inputs changed, so dependents must verify this value again.
    _LevitReactiveCore._sourceClock = ++_LevitReactiveCore._clock;
    if (_isActive && !_isComputing) {
      _ensureFresh();
    }
    _refreshSignal?.notify();
  }

  @override
  FutureOr<void> _closeSyncOrAsync() {
    _refreshSignal?.dispose();
    return super._closeSyncOrAsync();
  }

  @override
  String toString() {
    if (isSensitive) return 'LxComputed(***)';
    // Reading can discover a sensitive input, so format before checking again.
    _bypassReads = 0;
    final text = 'LxComputed($value)';
    return isSensitive ? 'LxComputed(***)' : text;
  }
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
    bool? emitWaitingOnRecompute,
    @Deprecated('Use emitWaitingOnRecompute. Removal planned for 0.5.0.')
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

/// Shared base for computed implementations.
abstract class _ComputedBase<Val> extends LxBase<Val> {
  /// Uses identity-based comparison for faster dependency tracking.
  /// Avoids calling hashCode/== on Stream/Notifier objects.
  LevitReactiveNotifier? _soleDependency;
  Set<LevitReactiveNotifier>? _multipleDependencies;

  Iterable<LevitReactiveNotifier> get _subscriptions =>
      _multipleDependencies ?? [if (_soleDependency case final dep?) dep];

  // False while recorded inputs are not subscribed, or if there are none.
  bool get _isObservingInputs =>
      _soleDependency != null || _multipleDependencies != null;

  bool _isSubscribed(LevitReactiveNotifier dep) =>
      identical(_soleDependency, dep) ||
      (_multipleDependencies?.contains(dep) ?? false);

  bool _isActive = false;
  bool _isClosed = false;

  bool _inheritsSensitivity = true;

  /// Whether this value contains sensitive data.
  ///
  /// Becomes `true` automatically when the computation reads a sensitive
  /// source, before the derived value reaches any observer, and stays `true`
  /// if a later run no longer reads it. Assigning `false` declares the derived
  /// value safe to show and stops this inheritance.
  @override
  bool get isSensitive => super.isSensitive;

  @override
  set isSensitive(bool value) {
    if (!value) _inheritsSensitivity = false;
    super.isSensitive = value;
  }

  static bool _isSensitiveSource(LevitReactiveNotifier source) =>
      switch (source) {
        // Channels are always redacted themselves; their collection decides.
        _EntryChannel() => source.collection.isSensitive,
        _RefreshSignal() => source.owner.isSensitive,
        LxReactive<Object?>() => (source as LxReactive).isSensitive,
        _ => false,
      };

  // Most programs mark nothing sensitive and never pay for the check.
  bool get _mayInheritSensitivity =>
      LxBase._hasSensitiveSources && !_isSensitive && _inheritsSensitivity;

  void _inheritSensitivity(Iterable<LevitReactiveNotifier> sources) {
    if (_mayInheritSensitivity && sources.any(_isSensitiveSource)) {
      isSensitive = true;
    }
  }

  void _inheritTrackedSensitivity(
    _DependencyTracker tracker,
    List<LevitReactiveNotifier>? expected,
  ) {
    if (!_mayInheritSensitivity) return;
    // Asking a matching tracker for its reads would discard the match.
    _inheritSensitivity(
      tracker.matches(expected) ? expected! : tracker.dependencies,
    );
  }

  // Owned snapshot, never a pooled tracker's mutable storage. Null means that
  // subscriptions were released and an observed order cannot be reused.
  List<LevitReactiveNotifier>? _orderedDependencies;

  /// Cached hash of reactive dependencies for graph notification deduplication
  int _lastReactivesHash = 0;
  int _lastReactivesLength = 0;

  /// Cached list of reactives to avoid repeated toList() allocations
  List<LxReactive>? _cachedReactivesList;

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

    // Record membership before attaching so a throwing `onListen` or listener
    // middleware never strands an untracked subscription on teardown.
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

    if (LevitReactiveMiddleware._hasListenerMiddlewares) {
      LxSpi.runWithContext(
        LxListenerContext(
          type: 'LxComputed',
          id: identityHashCode(this),
          data: {'name': name, 'runtimeType': runtimeType.toString()},
        ),
        () => _observe(notifier),
      );
    } else {
      _observe(notifier);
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
        () => _stopObserving(notifier),
      );
    } else {
      _stopObserving(notifier);
    }
  }

  void _observe(LevitReactiveNotifier notifier) {
    if (notifier is LxComputed) {
      notifier._addReader(_onDependencyChanged);
    } else {
      notifier.addListener(_onDependencyChanged);
    }
  }

  void _stopObserving(LevitReactiveNotifier notifier) {
    if (notifier is LxComputed) {
      notifier._removeReader(_onDependencyChanged);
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
      // A recorded capture is already a privately owned list.
      if (!identical(newDependencies, _orderedDependencies)) {
        _orderedDependencies = newDependencies.toList(growable: false);
      }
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

    // A large recapture already uses the tracker's dependency set. Subscribe
    // first: releasing an old input can retire an entry this value now reads.
    final currentDeps = _subscriptions.toList(growable: false);
    for (final dep in newDependencies) {
      _subscribeTo(dep);
    }
    for (final dep in currentDeps) {
      if (!newDependencies.contains(dep)) {
        _unsubscribeFrom(dep);
      }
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
  /// needed. The wrapper inherits sensitivity at creation.
  LxStream<R> transform<R>(Stream<R> Function(Stream<Val> stream) transformer) {
    return LxStream<R>(transformer(stream), isSensitive: isSensitive);
  }
}

// Reports an inactive computed to its reader. Its other inputs are reported
// directly, so this also carries what the computed itself declares.
final class _RefreshSignal extends LevitReactiveNotifier {
  _RefreshSignal(this.owner);
  final LxComputed<Object?> owner;
}

/// Captures all dependencies into a set (for Sync Computed).
final class _DependencyTracker implements LevitComputedObserver {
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

  /// Whether single collection entries were captured.
  bool hasCollectionReads = false;

  /// Whether to capture a collection in place of its entries.
  bool isCoarse = false;
  bool replacedEntries = false;

  _DependencyTracker();

  void clear() {
    hasCollectionReads = replacedEntries = isCoarse = false;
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

  void expect(
    List<LevitReactiveNotifier>? dependencies, [
    Set<LevitReactiveNotifier>? subscriptions,
  ]) {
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

  /// Records a read of [dep] if it is the next one in the expected order.
  @pragma('vm:prefer-inline')
  bool takeExpected(LevitReactiveNotifier dep) {
    final expected = _expected;
    if (expected == null || trackReactives) return false;
    final matched = _matched;
    if (matched >= expected.length || !identical(expected[matched], dep)) {
      return false;
    }
    _matched = matched + 1;
    return true;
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
