part of 'reactive_library.dart';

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
  /// [LxReactive.dispose] (or owning it via a controller/scope) when no longer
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

// Preserve the consumer's read semantics when an uncached computation
// forwards its dependencies instead of subscribing to them itself.
class _SensitivityObserver
    implements LevitReactiveObserver, LevitReactiveReadResolver {
  final LxComputed _owner;
  final LevitReactiveObserver _consumer;

  _SensitivityObserver(this._owner, this._consumer);

  @override
  LxReactive resolveReactiveRead(LxReactive reactive) {
    final consumer = _consumer;
    return consumer is LevitReactiveReadResolver
        ? (consumer as LevitReactiveReadResolver).resolveReactiveRead(reactive)
        : reactive;
  }

  @override
  void addNotifier(LevitReactiveNotifier notifier) {
    if (_owner._mayInheritSensitivity &&
        _ComputedBase._isSensitiveSource(notifier)) {
      _owner.isSensitive = true;
    }
    _consumer.addNotifier(notifier);
  }

  @override
  void addReactive(LxReactive reactive) => _consumer.addReactive(reactive);
}

class _ComputedSensitivityObserver extends _SensitivityObserver
    implements LevitComputedObserver {
  _ComputedSensitivityObserver(super.owner, super.consumer);
}
