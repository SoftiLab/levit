part of '../levit_flutter_core.dart';

/// A widget that explicitly observes a single [LxReadable] value.
///
/// Use [LBuilder] when you want to be explicit about the dependency, or when
/// avoiding the overhead of proxy-tracking in [LWatch]. Bridges the nearest
/// [LScope] synchronously during [builder].
///
/// If [x] is an [LxComputed], [builder] runs again only when the result changes,
/// with the same rules as for [LWatch].
///
/// **[x] is borrowed:** [LBuilder] observes it but never closes it. Create it
/// in an owner (a controller, a store, [LStateBuilder], or a [State] with
/// [LevitStateMixin]), never inline: `LBuilder(false.lx, ...)` creates a new
/// reactive on every parent rebuild, resets the observed value, and leaves
/// the previous one unclosed. The `avoid_inline_reactive_in_builder` rule in
/// `levit_lints` flags this.
///
/// **See also:** [LWatch] for multi-source proxy tracking, [LSelectorBuilder]
/// for a locally computed projection, [LStatusBuilder] for [LxStatus], and
/// [LStateBuilder] for state owned by this subtree.
///
/// ```dart
/// LBuilder(counter, (value) {
///   return Text('Count: $value');
/// });
/// ```
///
/// {@category Flutter Widgets & Interop}
class LBuilder<T> extends Widget {
  /// The builder function used to generate the widget tree.
  final Widget Function(T x) builder;

  /// The reactive object to observe.
  final LxReadable<T> x;

  /// Creates an explicit reactive builder.
  const LBuilder(this.x, this.builder, {super.key});

  @override
  Element createElement() => _LBuilderElement<T>(this);
}

class _LBuilderElement<T> extends ComponentElement
    with
        _LReactiveElementMixin<LBuilder<T>>,
        _UnchangedResultSkip,
        _SingleResultMixin<LBuilder<T>> {
  _LBuilderElement(super.widget);

  @override
  void mount(Element? parent, Object? newSlot) {
    _attachListener((widget as LBuilder<T>).x);
    super.mount(parent, newSlot);
  }

  @override
  void update(LBuilder<T> newWidget) {
    final oldWidget = widget as LBuilder<T>;
    super.update(newWidget);
    if (!identical(newWidget.x, oldWidget.x)) {
      _swapListener(oldWidget.x, newWidget.x);
    }
    _checksResults = false;
    rebuild(force: true);
  }

  @override
  Widget build() {
    final w = widget as LBuilder<T>;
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
    _detachListener((widget as LBuilder<T>).x);
    super.unmount();
  }
}

/// A widget that manages a local [LxComputed] and triggers reactive rebuilds
/// only when its derived value changes according to `==`.
///
/// Useful for observing a derived value that is only needed for this specific
/// widget subtree. Bridges the nearest [LScope] synchronously during
/// [valueBuilder] and [builder]. Changing scopes refreshes a stable
/// selector. The internal computed value closes when the widget unmounts.
///
/// **Parent rebuild note:** Standard Flutter parent rebuilds still invoke
/// [builder] (`rebuild(force: true)`), and passing a freshly allocated inline
/// [valueBuilder] closure on parent rebuilds causes the internal computed to
/// refresh in place because `newWidget.valueBuilder != oldWidget.valueBuilder`.
///
/// **See also:** [LWatch] for direct proxy tracking and [LBuilder] for a single
/// existing [LxReadable].
///
/// ```dart
/// LSelectorBuilder(
///   () => '${user.firstName()} ${user.lastName()}',
///   (fullName) => Text('Hello $fullName'),
/// );
/// ```
///
/// {@category Flutter Widgets & Interop}
class LSelectorBuilder<T> extends Widget {
  /// The function that computes the value to observe.
  final T Function() valueBuilder;

  /// The widget builder.
  final Widget Function(T value) builder;

  /// Creates a widget with a locally-managed computed value.
  const LSelectorBuilder(this.valueBuilder, this.builder, {super.key});

  @override
  Element createElement() => _LSelectBuilderElement<T>(this);
}

class _LSelectBuilderElement<T> extends ComponentElement
    with _LReactiveElementMixin<LSelectorBuilder<T>> {
  _LSelectBuilderElement(super.widget);

  LxComputed<T>? _computed;
  bool _isUpdating = false;
  LevitScope? _evaluatedScope;

  T _evaluateInScope() {
    final w = widget as LSelectorBuilder<T>;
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
  void update(LSelectorBuilder<T> newWidget) {
    final oldWidget = widget as LSelectorBuilder<T>;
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
    final w = widget as LSelectorBuilder<T>;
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
      unawaited(computed.close());
    }
    super.unmount();
  }
}

/// A widget specialized for handling [LxStatus].
///
/// Eliminates boilerplate when handling loading, error, and success states of
/// an asynchronous reactive value, bridging the nearest [LScope] synchronously
/// during callbacks. Inside [onWaiting], [onError], or [onIdle], check
/// `status.hasLastValue` (rather than `status.lastValue != null`) when `T` is
/// nullable to distinguish retained `null` data from absent data.
///
/// Like [LBuilder], the observed source is borrowed and never closed: keep it
/// on an owner such as a controller field rather than creating it inline.
///
/// ```dart
/// LStatusBuilder(
///   userStatus,
///   onSuccess: (user) => UserProfile(user),
///   onWaiting: (status) => const LoadingSpinner(),
///   onError: (status) => ErrorView(status.error),
/// );
/// ```
///
/// {@category Flutter Widgets & Interop}
class LStatusBuilder<T> extends Widget {
  /// The reactive status to observe.
  final LxReadable<LxStatus<T>> x;

  /// Called when the status is [LxSuccess].
  final Widget Function(T data) onSuccess;

  /// Called when the status is [LxWaiting], and used as a fallback for
  /// [LxIdle] when [onIdle] is `null`. Defaults to `SizedBox.shrink()`.
  final Widget Function(LxWaiting<T> status)? onWaiting;

  /// Called when the status is [LxError]. Defaults to
  /// `Center(child: Text('Unable to load data.'))`.
  final Widget Function(LxError<T> status)? onError;

  /// Called when the status is [LxIdle]. Falls back to [onWaiting] (with a
  /// waiting view retaining any previous value) or `SizedBox.shrink()`.
  final Widget Function(LxIdle<T> status)? onIdle;

  /// Creates a status-aware builder.
  const LStatusBuilder(
    this.x, {
    super.key,
    required this.onSuccess,
    this.onWaiting,
    this.onError,
    this.onIdle,
  });

  @override
  Element createElement() => _LStatusBuilderElement<T>(this);
}

class _LStatusBuilderElement<T> extends ComponentElement
    with
        _LReactiveElementMixin<LStatusBuilder<T>>,
        _UnchangedResultSkip,
        _SingleResultMixin<LStatusBuilder<T>> {
  _LStatusBuilderElement(super.widget);

  @override
  void mount(Element? parent, Object? newSlot) {
    _attachListener((widget as LStatusBuilder<T>).x);
    super.mount(parent, newSlot);
  }

  @override
  void update(LStatusBuilder<T> newWidget) {
    final oldWidget = widget as LStatusBuilder<T>;
    super.update(newWidget);
    if (!identical(newWidget.x, oldWidget.x)) {
      _swapListener(oldWidget.x, newWidget.x);
    }
    _checksResults = false;
    rebuild(force: true);
  }

  @override
  Widget build() {
    final w = widget as LStatusBuilder<T>;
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

  Widget _buildStatus(LStatusBuilder<T> w) {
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
    _detachListener((widget as LStatusBuilder<T>).x);
    super.unmount();
  }
}

mixin _LReactiveElementMixin<W extends Widget> on ComponentElement {
  late final int _monitorViewId = _nextMonitorViewId++;
  LxListenerContext? _cachedContext;
  LevitScope? _cachedScope;
  bool _scopeResolved = false;
  late final _onNotifyCallback = onNotify;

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
      type: widget.runtimeType.toString(),
      id: _monitorViewId,
      data: {'kind': 'view', 'runtimeType': widget.runtimeType.toString()},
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
