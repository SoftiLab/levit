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
/// Sources are tracked by object identity. Names and owner IDs are diagnostic
/// metadata only. Keep stream wrappers on their owner, for example with
/// `late final count = lxStream(() => repository.counts);`. A getter that
/// constructs an [LxStream] on every read starts a fresh observation on rebuild.
///
/// When inside an [LView] or [LScopedView] with `autoWatch: true` (default),
/// do not wrap the entire return tree in an outer [LWatch]; use nested [LWatch]
/// only for narrower partial rebuilds.
///
/// **See also:**
/// - [LBuilder] to observe a single explicit [LxReadable] without proxy tracking.
/// - [LSelectorBuilder] to derive and observe a local computed projection.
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

  @override
  Element createElement() => _LWatchElement(this);
}

int _nextMonitorViewId = 0;

class _LWatchElement extends ComponentElement implements LevitReactiveObserver {
  _LWatchElement(LWatch super.widget);

  @override
  void update(LWatch newWidget) {
    final oldWidget = widget as LWatch;
    super.update(newWidget);
    if (oldWidget.debugLabel != newWidget.debugLabel) {
      _cachedContext = null;
    }
    rebuild(force: true);
  }

  // Single-dependency fast path avoids list/set allocations and diffing.
  LevitReactiveNotifier? _singleNotifier;
  bool _usingSinglePath = false;
  bool _expectingSingle = false;
  bool _singleMatched = false;

  // Multi-dependency path keeps a stable subscription set and last read order.
  Set<LevitReactiveNotifier>? _notifiers;
  List<LevitReactiveNotifier>? _orderedNotifiers;
  bool _expectingOrdered = false;
  int _matchedCount = 0;
  int _repeatIndex = 0;

  // Reusable capture storage used only when dependencies change.
  List<LevitReactiveNotifier>? _newNotifiers;
  Set<LevitReactiveNotifier>? _scratchNotifiers;
  late final int _monitorViewId = _nextMonitorViewId++;
  LxListenerContext? _cachedContext;
  LevitScope? _cachedScope;
  bool _scopeResolved = false;
  late final _triggerRebuildCallback = _triggerRebuild;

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
      _singleNotifier?.removeListener(_triggerRebuildCallback);
      _singleNotifier = null;
      _usingSinglePath = false;
    }

    final nots = _notifiers;
    if (nots != null && nots.isNotEmpty) {
      for (final n in nots) {
        n.removeListener(_triggerRebuildCallback);
      }
      nots.clear();
    }
    _orderedNotifiers = null;
  }

  void _triggerRebuild() {
    if (mounted) {
      markNeedsBuild();
    }
  }

  void _addNotifierListener(LevitReactiveNotifier notifier) {
    if (LxSpi.hasListenerMiddlewares) {
      LxSpi.runWithContext(_buildContext(), () {
        notifier.addListener(_triggerRebuildCallback);
      });
    } else {
      notifier.addListener(_triggerRebuildCallback);
    }
  }

  void _removeNotifierListener(LevitReactiveNotifier notifier) {
    if (LxSpi.hasListenerMiddlewares) {
      LxSpi.runWithContext(_buildContext(), () {
        notifier.removeListener(_triggerRebuildCallback);
      });
    } else {
      notifier.removeListener(_triggerRebuildCallback);
    }
  }

  @override
  Widget build() {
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
    final builder = (widget as LWatch).builder;
    final scope = _resolveNearestScope();
    try {
      if (scope == null || identical(scope, Ls.currentScope)) {
        result = builder();
      } else {
        final previousScope = LsSpi.enterSyncScope(scope);
        try {
          result = builder();
        } finally {
          LsSpi.exitSyncScope(previousScope);
        }
      }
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
      _updateSubscriptions(_newNotifiers);
    } finally {
      _newNotifiers?.clear();
      _scratchNotifiers?.clear();
    }

    return result;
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
      var alreadySubscribed = false;
      if (_usingSinglePath) {
        final prev = _singleNotifier;
        if (prev != null) {
          _removeNotifierListener(prev);
          _singleNotifier = null;
        }
      } else if (_notifiers != null && _notifiers!.isNotEmpty) {
        alreadySubscribed = _notifiers!.remove(notifier);
        for (final old in _notifiers!) {
          _removeNotifierListener(old);
        }
        _notifiers!.clear();
      }
      _orderedNotifiers = null;
      _singleNotifier = notifier;
      _usingSinglePath = true;
      if (!alreadySubscribed) {
        _addNotifierListener(notifier);
      }
      return;
    }

    // Multi-dependency reconciliation path: transfer any active single
    // notifier into targetNots so it stays subscribed if still observed.
    final targetNots = _notifiers ??= Set<LevitReactiveNotifier>.identity();
    if (_usingSinglePath) {
      final prev = _singleNotifier;
      _singleNotifier = null;
      _usingSinglePath = false;
      if (prev != null) {
        targetNots.add(prev);
      }
    }

    // Scratch set enables dedupe without allocating a new set each build.
    final scratch = _scratchNotifiers ??= Set<LevitReactiveNotifier>.identity();
    var count = 0;

    // Subscribe new dependencies and keep existing ones.
    for (var i = 0; i < nextNotifiers.length; i++) {
      final n = nextNotifiers[i];
      if (!scratch.add(n)) continue;
      nextNotifiers[count++] = n;
      if (targetNots.add(n)) {
        _addNotifierListener(n);
      }
    }

    // Unsubscribe dependencies no longer observed by the builder.
    if (targetNots.length != scratch.length) {
      targetNots.removeWhere((notifier) {
        if (scratch.contains(notifier)) return false;
        _removeNotifierListener(notifier);
        return true;
      });
    }

    // Compact the capture in place and keep the old order as scratch space.
    nextNotifiers.length = count;
    _newNotifiers = _orderedNotifiers;
    _orderedNotifiers = nextNotifiers;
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
