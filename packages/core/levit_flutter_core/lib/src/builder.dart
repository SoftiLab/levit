part of '../levit_flutter_core.dart';

class _LValueWatch<T> extends Widget {
  final Widget Function(T value) builder;
  final LxReadable<T> x;

  const _LValueWatch(this.x, this.builder, {super.key});

  @override
  Element createElement() => _LValueWatchElement<T>(this);
}

class _LValueWatchElement<T> extends ComponentElement
    with
        _ScopedElement,
        _LReactiveElementMixin<_LValueWatch<T>>,
        _UnchangedResultSkip,
        _SingleResultMixin<_LValueWatch<T>> {
  _LValueWatchElement(super.widget);

  @override
  String get _diagnosticType => 'LWatch.value<$T>';

  @override
  void mount(Element? parent, Object? newSlot) {
    _attachListener((widget as _LValueWatch<T>).x);
    super.mount(parent, newSlot);
  }

  @override
  void update(_LValueWatch<T> newWidget) {
    final oldWidget = widget as _LValueWatch<T>;
    super.update(newWidget);
    if (!identical(newWidget.x, oldWidget.x)) {
      _swapListener(oldWidget.x, newWidget.x);
    }
    _checksResults = false;
    rebuild(force: true);
  }

  @override
  Widget build() {
    final w = widget as _LValueWatch<T>;
    final scope = _resolveNearestScope();
    if (scope == null || identical(scope, Ls.currentScope)) {
      return _buildUnlessUnchanged(w.x, () => w.builder(w.x.value));
    }
    final previous = LsSpi.enterSyncScope(scope);
    try {
      return _buildUnlessUnchanged(w.x, () => w.builder(w.x.value));
    } finally {
      LsSpi.exitSyncScope(previous);
    }
  }

  @override
  void unmount() {
    _detachListener((widget as _LValueWatch<T>).x);
    super.unmount();
  }
}

class _LSelectWatch<T> extends Widget {
  final T Function() valueBuilder;
  final Widget Function(T value) builder;

  const _LSelectWatch(this.valueBuilder, this.builder, {super.key});

  @override
  Element createElement() => _LSelectWatchElement<T>(this);
}

class _LSelectWatchElement<T> extends ComponentElement
    with _ScopedElement, _LReactiveElementMixin<_LSelectWatch<T>> {
  _LSelectWatchElement(super.widget);

  @override
  String get _diagnosticType => 'LWatch.select<$T>';

  LxComputed<T>? _computed;
  bool _isUpdating = false;
  LevitScope? _evaluatedScope;

  T _evaluateInScope() {
    final w = widget as _LSelectWatch<T>;
    final scope = _evaluatedScope = _resolveNearestScope();
    if (scope == null || identical(scope, Ls.currentScope)) {
      return w.valueBuilder();
    }
    final previous = LsSpi.enterSyncScope(scope);
    try {
      return w.valueBuilder();
    } finally {
      LsSpi.exitSyncScope(previous);
    }
  }

  LxComputed<T> _ensureComputed() {
    final existing = _computed;
    if (existing != null) return existing;
    final created = LxComputed<T>(_evaluateInScope, eager: true);
    _computed = created;
    _attachListener(created);
    return created;
  }

  @override
  void onNotify() {
    if (!_isUpdating && mounted) markNeedsBuild();
  }

  @override
  void update(_LSelectWatch<T> newWidget) {
    final oldWidget = widget as _LSelectWatch<T>;
    super.update(newWidget);

    if (newWidget.valueBuilder != oldWidget.valueBuilder) _refreshSelector();

    rebuild(force: true);
  }

  void _refreshSelector() {
    _isUpdating = true;
    try {
      _computed?.refresh();
    } finally {
      _isUpdating = false;
    }
  }

  @override
  Widget build() {
    final w = widget as _LSelectWatch<T>;
    final scope = _resolveNearestScope();
    if (!identical(scope, _evaluatedScope)) _refreshSelector();
    final computed = _ensureComputed();
    if (scope == null || identical(scope, Ls.currentScope)) {
      return w.builder(computed.value);
    }
    final previous = LsSpi.enterSyncScope(scope);
    try {
      return w.builder(computed.value);
    } finally {
      LsSpi.exitSyncScope(previous);
    }
  }

  @override
  void unmount() {
    final computed = _computed;
    _computed = null;
    if (computed != null) {
      _detachListener(computed);
      unawaited(computed.dispose());
    }
    super.unmount();
  }
}

class _LStatusWatch<T> extends Widget {
  final LxReadable<LxStatus<T>> x;
  final Widget Function(T data) onSuccess;
  final Widget Function(LxWaiting<T> status)? onWaiting;
  final Widget Function(LxError<T> status)? onError;
  final Widget Function(LxIdle<T> status)? onIdle;

  const _LStatusWatch(
    this.x, {
    super.key,
    required this.onSuccess,
    this.onWaiting,
    this.onError,
    this.onIdle,
  });

  @override
  Element createElement() => _LStatusWatchElement<T>(this);
}

class _LStatusWatchElement<T> extends ComponentElement
    with
        _ScopedElement,
        _LReactiveElementMixin<_LStatusWatch<T>>,
        _UnchangedResultSkip,
        _SingleResultMixin<_LStatusWatch<T>> {
  _LStatusWatchElement(super.widget);

  @override
  String get _diagnosticType => 'LWatch.status<$T>';

  @override
  void mount(Element? parent, Object? newSlot) {
    _attachListener((widget as _LStatusWatch<T>).x);
    super.mount(parent, newSlot);
  }

  @override
  void update(_LStatusWatch<T> newWidget) {
    final oldWidget = widget as _LStatusWatch<T>;
    super.update(newWidget);
    if (!identical(newWidget.x, oldWidget.x)) {
      _swapListener(oldWidget.x, newWidget.x);
    }
    _checksResults = false;
    rebuild(force: true);
  }

  @override
  Widget build() {
    final w = widget as _LStatusWatch<T>;
    final scope = _resolveNearestScope();
    if (scope == null || identical(scope, Ls.currentScope)) {
      return _buildUnlessUnchanged(w.x, () => _buildStatus(w));
    }
    final previous = LsSpi.enterSyncScope(scope);
    try {
      return _buildUnlessUnchanged(w.x, () => _buildStatus(w));
    } finally {
      LsSpi.exitSyncScope(previous);
    }
  }

  Widget _buildStatus(_LStatusWatch<T> w) {
    final status = w.x.value;
    return switch (status) {
      LxIdle<T>() => w.onIdle?.call(status) ??
          w.onWaiting?.call(LxWaiting<T>.fromPrevious(status)) ??
          const SizedBox.shrink(),
      LxWaiting<T>() => w.onWaiting?.call(status) ?? const SizedBox.shrink(),
      LxError<T>() => w.onError?.call(status) ??
          const Center(child: Text('Unable to load data.')),
      LxSuccess<T>(:final value) => w.onSuccess(value),
    };
  }

  @override
  void unmount() {
    _detachListener((widget as _LStatusWatch<T>).x);
    super.unmount();
  }
}

mixin _ScopedElement on ComponentElement {
  late final int _monitorViewId = _nextMonitorViewId++;
  LevitScope? _cachedScope;
  bool _scopeResolved = false;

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
  void unmount() {
    _cachedScope = null;
    _scopeResolved = false;
    super.unmount();
  }
}

// LLocalState delegates observation to its child. Only elements that attach
// their own listeners need a diagnostic type and a listener context.
mixin _LReactiveElementMixin<W extends Widget>
    on ComponentElement, _ScopedElement {
  LxListenerContext? _cachedContext;
  late final _onNotifyCallback = onNotify;

  String get _diagnosticType;

  void onNotify() {
    if (mounted) markNeedsBuild();
  }

  void _attachListener(LxReadable<dynamic> reactive) {
    if (LxSpi.hasListenerMiddlewares) {
      LxSpi.runWithContext(_buildContext(), () {
        reactive.addListener(_onNotifyCallback);
      });
    } else {
      reactive.addListener(_onNotifyCallback);
    }
  }

  void _detachListener(LxReadable<dynamic> reactive) {
    if (LxSpi.hasListenerMiddlewares) {
      LxSpi.runWithContext(_buildContext(), () {
        reactive.removeListener(_onNotifyCallback);
      });
    } else {
      reactive.removeListener(_onNotifyCallback);
    }
  }

  void _swapListener(
    LxReadable<dynamic> oldReactive,
    LxReadable<dynamic> newReactive,
  ) {
    if (LxSpi.hasListenerMiddlewares) {
      LxSpi.runWithContext(_buildContext(), () {
        oldReactive.removeListener(_onNotifyCallback);
        newReactive.addListener(_onNotifyCallback);
      });
    } else {
      oldReactive.removeListener(_onNotifyCallback);
      newReactive.addListener(_onNotifyCallback);
    }
  }

  LxListenerContext _buildContext() {
    return _cachedContext ??= LxListenerContext(
      type: _diagnosticType,
      id: _monitorViewId,
      data: {'kind': 'view', 'runtimeType': _diagnosticType},
    );
  }
}

/// Applies [_UnchangedResultSkip] to an element that observes one source.
mixin _SingleResultMixin<W extends Widget>
    on _LReactiveElementMixin<W>, _UnchangedResultSkip {
  // The computed result that the last build showed.
  int? _shownResult;

  /// Runs [build] unless [reactive] is a computed value that was invalidated
  /// without getting another result.
  Widget _buildUnlessUnchanged(
    LxReadable<dynamic> reactive,
    Widget Function() build,
  ) {
    final previous = _takeResultCheck();
    if (reactive is! LxComputed) {
      _shownResult = null;
      _builtWithResults = null;
      return build();
    }
    if (previous != null) {
      try {
        if (!LxSpi.hasChangedSince(reactive, _shownResult!)) return previous;
      } catch (_) {
        // The build reads the value again and reports its error.
      }
    }
    _shownResult = null;
    _builtWithResults = null;
    final built = build();
    _shownResult = LxSpi.resultVersion(reactive);
    return _builtWithResults = built;
  }

  @override
  void onNotify() {
    if (_shownResult != null) {
      _scheduleResultCheck();
    } else {
      super.onNotify();
    }
  }
}
