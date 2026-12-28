part of 'reactive_library.dart';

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
    bool emitWaitingOnRecompute = false,
    bool staticDeps = false,
    T? initial,
    String? name,
    bool isSensitive = false,
    LxAsyncConcurrency concurrency = LxAsyncConcurrency.latest,
  }) {
    return LxAsyncComputed<T>(
      compute,
      equals: equals,
      emitWaitingOnRecompute: emitWaitingOnRecompute,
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
    bool emitWaitingOnRecompute = false,
    bool staticDeps = false,
    T? initial,
    String? name,
    bool isSensitive = false,
    LxAsyncConcurrency concurrency = LxAsyncConcurrency.latest,
  }) {
    return LxAsyncComputed<T>(
      () async => compute(),
      equals: equals,
      emitWaitingOnRecompute: emitWaitingOnRecompute,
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
      if (_bypassReads > 0 && !_mayInheritSensitivity) {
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

  T _computeUnrecorded(LevitReactiveObserver? consumer) {
    if (consumer == null) {
      return LevitReactiveMiddleware._hasGraphChangeMiddlewares ||
              _mayInheritSensitivity
          ? _readWithGraphCapture()
          : _compute();
    }
    if (!_mayInheritSensitivity) return _compute();
    // A direct observer needs the original reads, including any overrides.
    final previous = LxSpi.proxy;
    LxSpi.proxy = consumer is LevitComputedObserver
        ? _ComputedSensitivityObserver(this, consumer)
        : _SensitivityObserver(this, consumer);
    try {
      return _compute();
    } finally {
      LxSpi.proxy = previous;
    }
  }

  @pragma('vm:never-inline')
  T _readWithGraphCapture() {
    final tracker = _DependencyTracker()
      ..trackReactives = LevitReactiveMiddleware._hasGraphChangeMiddlewares;
    LxSpi.proxy = tracker;
    try {
      final T result;
      try {
        result = _compute();
      } finally {
        // Graph observers must see the inherited flag even on an uncached read.
        _inheritSensitivity(tracker.dependencies);
      }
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
