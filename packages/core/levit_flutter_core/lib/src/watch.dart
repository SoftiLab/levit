part of '../levit_flutter_core.dart';

/// A widget that rebuilds when reactive state changes.
///
/// [LWatch] tracks which [LxReadable] values are accessed during each execution
/// of [builder] (dynamically reconciling conditional reads) and automatically
/// triggers a rebuild when any tracked source notifies. Unchanged subscriptions
/// are preserved across `1 <-> N` dependency transitions without detaching and
/// re-attaching. The nearest [LScope] is bridged synchronously during [builder].
/// Wrap reads in [Levit.untracked] to read without subscribing.
///
/// A change that only invalidates [LxComputed] values runs them again at the
/// next frame, and [builder] only if one of the results differs according to
/// `==` or the `equals` of that value. A result that is the same object as
/// before counts as different, because it can have changed in place, unless it
/// is a number, string, boolean, enum or `null`.
///
/// Sources are tracked by object identity. Names and owner IDs are diagnostic
/// metadata only. Keep stream wrappers on their owner, for example with
/// `late final count = lxStream(() => repository.counts);`. A getter that
/// constructs an [LxStream] on every read starts a fresh observation on rebuild.
///
/// Keep [builder] free of side effects. If subscribing to a source changes its
/// value, for example because it starts and fails at once, [builder] runs again
/// within the same build (at most four times in all). If [builder] throws, the
/// widget keeps its subscriptions, adds the sources read before the failure and
/// rebuilds when one of them changes.
///
/// When inside an [LView] or [LScopedView] with `autoWatch: true` (default),
/// do not wrap the entire return tree in an outer [LWatch]; use nested [LWatch]
/// only for narrower partial rebuilds.
///
/// **See also:**
/// - [LWatch.value] to observe a single explicit [LxReadable] without proxy
///   tracking.
/// - [LWatch.select] to derive and observe a local computed projection.
/// - [LWatch.status] to render waiting, error, and success states for
///   [LxStatus].
/// - [LView] / [LScopedView] to resolve dependencies and watch a view subtree.
///
/// ```dart
/// LWatch(() {
///   return Text('Count: ${controller.count()}');
/// });
/// ```
///
/// {@category Flutter Widgets & Interop}
class LWatch extends Widget {
  /// The builder function used to generate the widget tree.
  final Widget Function() builder;

  /// Optional debug label printed on rebuilds in debug mode (`assert`) and
  /// attached to monitor listener contexts for profiling.
  final String? debugLabel;

  final Type? _viewType;

  const LWatch._view(this.builder, this._viewType) : debugLabel = null;

  /// Creates a reactive widget.
  const LWatch(this.builder, {super.key, this.debugLabel}) : _viewType = null;

  /// Explicitly observes a single [LxReadable] value without proxy tracking.
  ///
  /// Bridges the nearest [LScope] synchronously during [builder]. If [x] is an
  /// [LxComputed], [builder] runs again only when the result changes, with the
  /// same rules as [LWatch].
  ///
  /// **[x] is borrowed:** this widget observes [x] but never disposes it. Keep
  /// [x] on an owner (a controller, store, [LLocalState], or a [State] with
  /// [LevitStateMixin]), never inline: `LWatch.value(false.lx, ...)` allocates
  /// a fresh reactive on every parent rebuild and leaks the previous one.
  ///
  /// ```dart
  /// LWatch.value(counter, (value) => Text('Count: $value'));
  /// ```
  static Widget value<T>(
    LxReadable<T> x,
    Widget Function(T value) builder, {
    Key? key,
  }) =>
      _LValueWatch<T>(x, builder, key: key);

  /// Manages a local [LxComputed] and rebuilds only when its derived value
  /// changes according to `==`.
  ///
  /// Useful for observing a derived value needed only by this widget subtree.
  /// Bridges the nearest [LScope] synchronously during [selector] and
  /// [builder]. Changing scopes refreshes a stable selector. The internal
  /// computed value is disposed when the widget unmounts.
  ///
  /// **Parent rebuild note:** Standard Flutter parent rebuilds still invoke
  /// [builder] (`rebuild(force: true)`), and passing a freshly allocated inline
  /// [selector] closure on parent rebuilds causes the internal computed to
  /// refresh in place because `newWidget.valueBuilder != oldWidget.valueBuilder`.
  ///
  /// ```dart
  /// LWatch.select(
  ///   () => '${user.firstName()} ${user.lastName()}',
  ///   (fullName) => Text('Hello $fullName'),
  /// );
  /// ```
  static Widget select<T>(
    T Function() selector,
    Widget Function(T value) builder, {
    Key? key,
  }) =>
      _LSelectWatch<T>(selector, builder, key: key);

  /// Observes a reactive [LxStatus] and dispatches to [onSuccess], [onWaiting],
  /// [onError], or [onIdle].
  ///
  /// Bridges the nearest [LScope] synchronously during callbacks. Inside
  /// [onWaiting], [onError], or [onIdle], check `status.hasLastValue` (rather
  /// than `status.lastValue != null`) when `T` is nullable to distinguish
  /// retained `null` data from absent data.
  ///
  /// Defaults:
  /// - [onWaiting]: `SizedBox.shrink()`
  /// - [onError]: `Center(child: Text('Unable to load data.'))`
  /// - [onIdle]: falls back to [onWaiting] (with a waiting view retaining any
  ///   previous value) or `SizedBox.shrink()`
  ///
  /// Like [LWatch.value], [x] is borrowed and never disposed: keep it on an
  /// owner such as a controller field rather than creating it inline.
  ///
  /// ```dart
  /// LWatch.status(
  ///   userStatus,
  ///   onSuccess: (user) => UserProfile(user),
  ///   onWaiting: (status) => const LoadingSpinner(),
  ///   onError: (status) => ErrorView(status.error),
  /// );
  /// ```
  static Widget status<T>(
    LxReadable<LxStatus<T>> x, {
    Key? key,
    required Widget Function(T data) onSuccess,
    Widget Function(LxWaiting<T> status)? onWaiting,
    Widget Function(LxError<T> status)? onError,
    Widget Function(LxIdle<T> status)? onIdle,
  }) =>
      _LStatusWatch<T>(
        x,
        key: key,
        onSuccess: onSuccess,
        onWaiting: onWaiting,
        onError: onError,
        onIdle: onIdle,
      );

  @override
  Element createElement() => _LWatchElement(this);
}

int _nextMonitorViewId = 0;

/// Skips the builder when only computed values were invalidated and all of
/// them still have the result that the last build showed.
mixin _UnchangedResultSkip on ComponentElement {
  bool _checksResults = false;
  // The last successful build, or null if the next one has to run anyway.
  Widget? _builtWithResults;

  /// Schedules a build that may turn out to be unnecessary.
  void _scheduleResultCheck() {
    if (!mounted) return;
    // Any other reason to build that is already pending takes precedence.
    final checksResults = _checksResults || !dirty;
    markNeedsBuild();
    _checksResults = checksResults;
  }

  @override
  void markNeedsBuild() {
    _checksResults = false;
    super.markNeedsBuild();
  }

  /// Returns the previous widget if the pending build only has to check
  /// results. Flutter then leaves the subtree alone.
  Widget? _takeResultCheck() {
    final built = _checksResults ? _builtWithResults : null;
    _checksResults = false;
    return built;
  }
}

class _LWatchElement extends ComponentElement
    with _UnchangedResultSkip
    implements LevitComputedObserver {
  _LWatchElement(LWatch super.widget);

  @override
  void update(LWatch newWidget) {
    final oldWidget = widget as LWatch;
    super.update(newWidget);
    if (oldWidget.debugLabel != newWidget.debugLabel) {
      _cachedContext = null;
    }
    _checksResults = false;
    rebuild(force: true);
  }

  // Single-dependency fast path avoids list/set allocations and diffing.
  LevitReactiveNotifier? _singleNotifier;
  bool _usingSinglePath = false;
  bool _expectingSingle = false;
  bool _singleMatched = false;

  // Multi-dependency path keeps a stable subscription set and last read order.
  _SourceSet? _notifiers;
  List<LevitReactiveNotifier>? _orderedNotifiers;
  bool _expectingOrdered = false;
  int _matchedCount = 0;
  int _repeatIndex = 0;

  // Versions of the results shown by the last build. The list is parallel to
  // [_orderedNotifiers], with -1 for sources that aren't computed values.
  int _computedCount = 0;
  int _singleResult = -1;
  List<int>? _results;

  // Reusable capture storage used only when dependencies change.
  List<LevitReactiveNotifier>? _newNotifiers;
  Set<LevitReactiveNotifier>? _scratchNotifiers;
  late final int _monitorViewId = _nextMonitorViewId++;
  LxListenerContext? _cachedContext;
  LevitScope? _cachedScope;
  bool _scopeResolved = false;
  late final _triggerRebuildCallback = _triggerRebuild;
  late final _checkResultsCallback = _checkResults;

  LevitScope? _resolveNearestScope() {
    if (!_scopeResolved) {
      _cachedScope = _ScopeProvider.of(this, listen: true);
      _scopeResolved = true;
    }
    return _cachedScope;
  }

  @override
  void didChangeDependencies() {
    _scopeResolved = false;
    super.didChangeDependencies();
  }

  @override
  void activate() {
    _scopeResolved = false;
    super.activate();
  }

  @override
  void addNotifier(LevitReactiveNotifier notifier) {
    if (_expectingSingle) {
      final previous = _singleNotifier;
      if (identical(previous, notifier)) {
        _singleMatched = true;
        return;
      }
      _expectingSingle = false;
      final captured = _newNotifiers ??= [];
      if (_singleMatched && previous != null) {
        captured.add(previous);
      }
      captured.add(notifier);
      return;
    }

    if (_expectingOrdered) {
      final expected = _orderedNotifiers!;
      if (_matchedCount < expected.length &&
          identical(expected[_matchedCount], notifier)) {
        _matchedCount++;
        return;
      }
      // After a complete pass, repeated passes in the same order can skip
      // the identity set. A partial repeat still keeps the full first pass.
      if (_matchedCount == expected.length &&
          identical(expected[_repeatIndex], notifier)) {
        _repeatIndex++;
        if (_repeatIndex == expected.length) _repeatIndex = 0;
        return;
      }
      // Bound prefix scans for repeated reads. Until the order is complete,
      // an old subscription may still be a newly observed dependency.
      if (_matchedCount <= 8) {
        for (var i = 0; i < _matchedCount; i++) {
          if (identical(expected[i], notifier)) return;
        }
      } else if (_matchedCount == expected.length &&
          _notifiers!.contains(notifier)) {
        return;
      }
      _expectingOrdered = false;
      final captured = _newNotifiers ??= [];
      for (var i = 0; i < _matchedCount; i++) {
        captured.add(expected[i]);
      }
      captured.add(notifier);
      return;
    }

    (_newNotifiers ??= []).add(notifier);
  }

  @override
  void addReactive(LxReactive reactive) {
    // Graph-only tracking is not required for widget rebuild subscriptions.
  }

  void _cleanupAll() {
    if (_usingSinglePath) {
      if (_singleNotifier case final notifier?) _detach(notifier);
      _singleNotifier = null;
      _usingSinglePath = false;
    }

    final nots = _notifiers;
    if (nots != null) {
      final items = nots.items;
      for (var i = 0; i < items.length; i++) {
        _detach(items[i]);
      }
      _notifiers = null;
    }
    _orderedNotifiers = null;
    _results = null;
    _singleResult = -1;
  }

  // Attaching to a source can start it, and a source that fails or changes at
  // once does so before the widget it belongs to is built.
  static const int _maxBuildAttempts = 4;
  bool _isSubscribing = false;
  bool _changedWhileSubscribing = false;

  void _triggerRebuild() {
    if (_isSubscribing) {
      // Flutter ignores markNeedsBuild from an element that is building.
      _changedWhileSubscribing = true;
      return;
    }
    if (mounted) {
      markNeedsBuild();
    }
  }

  void _checkResults() {
    if (_isSubscribing) {
      _changedWhileSubscribing = true;
      return;
    }
    _scheduleResultCheck();
  }

  void _attach(LevitReactiveNotifier notifier) {
    if (notifier is LxComputed) {
      _computedCount++;
      LxSpi.addReader(notifier, _checkResultsCallback);
    } else {
      notifier.addListener(_triggerRebuildCallback);
    }
  }

  void _detach(LevitReactiveNotifier notifier) {
    if (notifier is LxComputed) {
      _computedCount--;
      LxSpi.removeReader(notifier, _checkResultsCallback);
    } else {
      notifier.removeListener(_triggerRebuildCallback);
    }
  }

  void _recordResults(Widget built) {
    if (_computedCount == 0) {
      _builtWithResults = _results = null;
      _singleResult = -1;
      return;
    }
    _builtWithResults = built;
    if (_usingSinglePath) {
      _singleResult = LxSpi.resultVersion(_singleNotifier! as LxComputed);
      _results = null;
      return;
    }
    _singleResult = -1;
    final notifiers = _orderedNotifiers!;
    var results = _results;
    if (results == null || results.length != notifiers.length) {
      results = _results = List.filled(notifiers.length, -1);
    }
    for (var i = 0; i < notifiers.length; i++) {
      final notifier = notifiers[i];
      results[i] = notifier is LxComputed ? LxSpi.resultVersion(notifier) : -1;
    }
  }

  /// Whether a computed value has another result than the last build showed.
  ///
  /// A `false` answer has brought every one of them up to date, so each
  /// announces its next invalidation.
  bool _hasChangedResult() {
    // Recomputing can start a source that changes at once.
    _isSubscribing = true;
    _changedWhileSubscribing = false;
    try {
      if (_usingSinglePath) {
        if (_hasChanged(_singleNotifier, _singleResult)) return true;
      } else {
        final notifiers = _orderedNotifiers!;
        final results = _results!;
        for (var i = 0; i < notifiers.length; i++) {
          if (_hasChanged(notifiers[i], results[i])) return true;
        }
      }
      return _changedWhileSubscribing;
    } finally {
      _isSubscribing = false;
    }
  }

  static bool _hasChanged(LevitReactiveNotifier? notifier, int result) {
    if (notifier is! LxComputed) return false;
    try {
      return LxSpi.hasChangedSince(notifier, result);
    } catch (_) {
      // The builder reads the value again and handles or reports its error.
      return true;
    }
  }

  void _addNotifierListener(LevitReactiveNotifier notifier) {
    _isSubscribing = true;
    try {
      if (LxSpi.hasListenerMiddlewares) {
        LxSpi.runWithContext(_buildContext(), () {
          _attach(notifier);
        });
      } else {
        _attach(notifier);
      }
    } finally {
      _isSubscribing = false;
    }
  }

  void _removeNotifierListener(LevitReactiveNotifier notifier) {
    if (LxSpi.hasListenerMiddlewares) {
      LxSpi.runWithContext(_buildContext(), () {
        _detach(notifier);
      });
    } else {
      _detach(notifier);
    }
  }

  @override
  Widget build() {
    final previous = _takeResultCheck();
    if (previous != null && !_inScope(_hasChangedResult)) return previous;
    _builtWithResults = null;
    for (var attempt = 1;; attempt++) {
      _changedWhileSubscribing = false;
      // A builder that creates its sources anew never settles.
      final isLast = attempt == _maxBuildAttempts;
      try {
        final result = _buildAndSubscribe();
        if (isLast || !_changedWhileSubscribing) {
          _recordResults(result);
          return result;
        }
      } catch (_) {
        if (isLast || !_changedWhileSubscribing) rethrow;
      }
    }
  }

  T _inScope<T>(T Function() run) {
    final scope = _resolveNearestScope();
    if (scope == null || identical(scope, Ls.currentScope)) return run();
    final previousScope = LsSpi.enterSyncScope(scope);
    try {
      return run();
    } finally {
      LsSpi.exitSyncScope(previousScope);
    }
  }

  Widget _buildAndSubscribe() {
    if ((widget as LWatch).debugLabel != null) {
      assert(() {
        debugPrint('LWatch[${(widget as LWatch).debugLabel}] rebuilding');
        return true;
      }());
    }

    // A failed builder can leave a partial capture from its previous attempt.
    _newNotifiers?.clear();
    _expectingSingle = _usingSinglePath;
    _singleMatched = false;
    _expectingOrdered = !_usingSinglePath && _orderedNotifiers != null;
    _matchedCount = 0;
    _repeatIndex = 0;

    final previousProxy = LxSpi.proxy;
    if (identical(previousProxy, this)) {
      // Force-reset read dedupe cache for a fresh dependency capture cycle.
      LxSpi.proxy = null;
    }
    LxSpi.proxy = this;

    final Widget result;
    try {
      result = _inScope((widget as LWatch).builder);
    } catch (_) {
      LxSpi.proxy = previousProxy;
      _subscribeAfterFailure();
      _refreshUnreadResults();
      rethrow;
    } finally {
      LxSpi.proxy = previousProxy;
    }

    if (_expectingSingle && _singleMatched) {
      return result;
    }
    if (_expectingOrdered) {
      final expected = _orderedNotifiers!;
      if (_matchedCount == expected.length) {
        return result;
      }
      final captured = _newNotifiers ??= [];
      for (var i = 0; i < _matchedCount; i++) {
        captured.add(expected[i]);
      }
    }

    try {
      // Observing a computed value can run it.
      _inScope(() => _updateSubscriptions(_newNotifiers));
    } finally {
      _newNotifiers?.clear();
      _scratchNotifiers?.clear();
    }

    return result;
  }

  /// Subscribes to what the failed builder read, so that a later change can
  /// repair the widget. Existing subscriptions stay, because the builder may
  /// not have reached those reads.
  void _subscribeAfterFailure() {
    final captured = _newNotifiers;
    // Without a new capture, every read matched an existing subscription.
    if (captured == null || captured.isEmpty) return;
    final previous = _usingSinglePath ? _singleNotifier : null;
    try {
      final sources = [
        if (previous != null) previous,
        ...?_orderedNotifiers,
        ...captured,
      ];
      _inScope(() => _updateSubscriptions(sources));
    } catch (error, stack) {
      // The builder's own error is the one Flutter reports for this widget.
      FlutterError.reportError(FlutterErrorDetails(
        exception: error,
        stack: stack,
        library: 'levit_flutter_core',
        context: ErrorDescription('while subscribing a failed LWatch'),
      ));
    } finally {
      _newNotifiers?.clear();
      _scratchNotifiers?.clear();
    }
  }

  // An invalidated value stays silent until it is read, and a failed builder
  // may not have reached it. Its next change has to rebuild the widget.
  void _refreshUnreadResults() {
    if (_computedCount == 0) return;
    for (final notifier in [
      if (_usingSinglePath) _singleNotifier! else ...?_orderedNotifiers,
    ]) {
      if (notifier is LxComputed) {
        _inScope(() => _hasChanged(notifier, -1));
      }
    }
  }

  void _updateSubscriptions(List<LevitReactiveNotifier>? nextNotifiers) {
    // No dependencies means the watch should hold no subscriptions.
    if (nextNotifiers == null || nextNotifiers.isEmpty) {
      if (_usingSinglePath || (_notifiers?.isNotEmpty ?? false)) {
        _runCleanupAll();
      }
      return;
    }

    // Single dependency can be swapped with constant-time checks while
    // preserving an unchanged subscription across 1 <-> N transitions.
    if (nextNotifiers.length == 1) {
      final notifier = nextNotifiers[0];
      if (_usingSinglePath && identical(_singleNotifier, notifier)) {
        return;
      }
      // Subscribe first. Releasing the old dependency can retire a collection
      // entry that this build now reads directly.
      final previous = _usingSinglePath ? _singleNotifier : null;
      final others = _notifiers;
      try {
        if (others == null || !others.remove(notifier)) {
          _addNotifierListener(notifier);
        }
      } finally {
        // A throwing listener middleware runs after the listener was added, so
        // track the source in any case. Unmounting must release it.
        if (previous != null) _removeNotifierListener(previous);
        if (others != null) {
          for (final old in others.items) {
            _removeNotifierListener(old);
          }
          others.clear();
        }
        _orderedNotifiers = null;
        _singleNotifier = notifier;
        _usingSinglePath = true;
      }
      return;
    }

    // Multi-dependency reconciliation path: transfer any active single
    // notifier into targetNots so it stays subscribed if still observed.
    final targetNots = _notifiers ??= _SourceSet();
    if (_usingSinglePath) {
      final prev = _singleNotifier;
      _singleNotifier = null;
      _usingSinglePath = false;
      if (prev != null) {
        targetNots.add(prev);
      }
    }

    // Scanning a few sources is faster than hashing them. A reused set keeps
    // larger captures linear.
    final scratch = nextNotifiers.length <= _SourceSet.scanLimit
        ? null
        : _scratchNotifiers ??= Set<LevitReactiveNotifier>.identity();
    var count = 0;

    // Subscribe new dependencies and keep existing ones.
    try {
      for (var i = 0; i < nextNotifiers.length; i++) {
        final n = nextNotifiers[i];
        if (scratch == null
            ? _isAmongFirst(nextNotifiers, count, n)
            : !scratch.add(n)) {
          continue;
        }
        nextNotifiers[count++] = n;
        if (targetNots.add(n)) {
          _addNotifierListener(n);
        }
      }

      // Unsubscribe dependencies no longer observed by the builder.
      if (targetNots.length != count) {
        targetNots.removeWhere((notifier) {
          if (scratch == null
              ? _isAmongFirst(nextNotifiers, count, notifier)
              : scratch.contains(notifier)) {
            return false;
          }
          _removeNotifierListener(notifier);
          return true;
        });
      }

      // Compact the capture in place and keep the old order as scratch space.
      nextNotifiers.length = count;
      _newNotifiers = _orderedNotifiers;
      _orderedNotifiers = nextNotifiers;
    } catch (_) {
      // Keep _orderedNotifiers synchronized with subscribed sources so later
      // builds or checks never observe a null or stale list.
      // The next successful capture reuses this list as growable scratch space.
      _orderedNotifiers = targetNots.items.toList();
      rethrow;
    }
  }

  static bool _isAmongFirst(
    List<LevitReactiveNotifier> notifiers,
    int count,
    LevitReactiveNotifier notifier,
  ) {
    for (var i = 0; i < count; i++) {
      if (identical(notifiers[i], notifier)) return true;
    }
    return false;
  }

  void _runCleanupAll() {
    if (LxSpi.hasListenerMiddlewares) {
      LxSpi.runWithContext(_buildContext(), _cleanupAll);
    } else {
      _cleanupAll();
    }
  }

  LxListenerContext _buildContext() {
    return _cachedContext ??= LxListenerContext(
      type: 'LWatch',
      id: _monitorViewId,
      data: {
        if ((widget as LWatch).debugLabel != null)
          'label': (widget as LWatch).debugLabel,
        'kind': 'view',
        'runtimeType':
            ((widget as LWatch)._viewType ?? widget.runtimeType).toString(),
      },
    );
  }

  @override
  void unmount() {
    _cachedScope = null;
    _scopeResolved = false;
    _runCleanupAll();
    super.unmount();
  }
}

/// The sources that an [LWatch] listens to, by identity.
///
/// Most widgets read a few sources, so it hashes them only past [scanLimit].
class _SourceSet {
  static const int scanLimit = 8;

  final List<LevitReactiveNotifier> items = [];
  Set<LevitReactiveNotifier>? _index;

  int get length => items.length;
  bool get isNotEmpty => items.isNotEmpty;

  bool contains(LevitReactiveNotifier source) {
    final index = _index;
    if (index != null) return index.contains(source);
    for (final item in items) {
      if (identical(item, source)) return true;
    }
    return false;
  }

  bool add(LevitReactiveNotifier source) {
    if (contains(source)) return false;
    items.add(source);
    final index = _index;
    if (index != null) {
      index.add(source);
    } else if (items.length > scanLimit) {
      _index = Set.identity()..addAll(items);
    }
    return true;
  }

  bool remove(LevitReactiveNotifier source) {
    if (!contains(source)) return false;
    items.removeWhere((item) => identical(item, source));
    _index?.remove(source);
    return true;
  }

  void removeWhere(bool Function(LevitReactiveNotifier source) test) {
    items.removeWhere((item) {
      if (!test(item)) return false;
      _index?.remove(item);
      return true;
    });
  }

  void clear() {
    items.clear();
    _index = null;
  }
}
