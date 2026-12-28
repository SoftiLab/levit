part of '../levit_flutter_core.dart';

/// A widget that creates a [LevitScope] tied to the widget tree.
///
/// Use [LScope] to provide dependencies for a specific subtree. The scope is
/// automatically closed when the widget is unmounted, and recreated whenever
/// [args] or [name] changes or the widget switches between synchronous
/// and asynchronous configuration.
///
/// Use [LScope.async] when setup requires asynchronous work before rendering
/// [child]. [loading] and [error] are optional builders rendered during async
/// initialization or predecessor draining, or when [configure] throws. Setup
/// failures are also reported through [FlutterError.reportError].
///
/// **See also:** [LRouteScope] to bind a scope to a [ModalRoute], and
/// [LScopedView] to own a scope and resolve a synchronous dependency in one
/// widget.
///
/// ```dart
/// LScope(
///   configure: (scope) => scope.put(MyController.new),
///   child: const MyPage(),
/// )
/// ```
///
/// {@category Flutter Widgets & Interop}
class LScope extends StatefulWidget {
  /// Optional synchronous callback to register dependencies in this scope.
  ///
  /// Uses a `dynamic` return type so arrow callbacks such as
  /// `(scope) => scope.put(MyController.new)` infer the concrete type cleanly
  /// instead of `void`. If the callback returns a future, setup waits for it
  /// and reports failures just as [LScope.async] does.
  final dynamic Function(LevitScope scope)? configure;

  final FutureOr<void> Function(LevitScope scope)? _asyncConfigure;

  /// The widget subtree that will have access to this scope.
  final Widget child;

  /// A descriptive name for the scope (used in profiling and logs).
  ///
  /// When omitted, Levit generates a unique name from the widget runtime type
  /// and state identity (for example `LScope@123456`). Set an explicit [name]
  /// only when you want a stable label for diagnostics; changing [name] while
  /// mounted disposes and recreates the scope.
  final String? name;

  /// Optional dependency keys for reactive re-initialization.
  ///
  /// If provided, the scope is recreated whenever the list length or any
  /// element value changes according to `!=`.
  final List<Object?>? args;

  /// Optional completion/retry handle.
  ///
  /// Must remain identical while the widget is mounted; changing [lifecycle]
  /// identity across rebuilds throws a [StateError].
  final LScopeController? lifecycle;

  /// Rendered while the scope initializes or its predecessor drains.
  /// Defaults to [SizedBox.shrink].
  final Widget Function(BuildContext context)? loading;

  /// Rendered when initialization fails.
  /// Defaults to a generic message that omits exception details.
  final Widget Function(BuildContext context, Object error)? error;

  /// Creates a synchronously configured widget-tree-bound dependency scope.
  const LScope({
    super.key,
    this.configure,
    required this.child,
    this.name,
    this.args,
    this.lifecycle,
    this.loading,
    this.error,
  }) : _asyncConfigure = null;

  /// Creates an asynchronously initialized widget-tree-bound dependency scope.
  ///
  /// [child] renders only after [configure] completes. Failures render [error]
  /// and are reported through [FlutterError.reportError].
  ///
  /// ```dart
  /// LScope.async(
  ///   configure: (scope) async {
  ///     scope.lazyPutAsync(DataService.init);
  ///     await scope.findAsync<DataService>();
  ///   },
  ///   loading: (context) => const LoadingSpinner(),
  ///   child: const DataPage(),
  /// )
  /// ```
  const LScope.async({
    super.key,
    required FutureOr<void> Function(LevitScope scope) configure,
    required this.child,
    this.name,
    this.args,
    this.lifecycle,
    this.loading,
    this.error,
  })  : configure = null,
        _asyncConfigure = configure;

  /// A shorthand for creating a scope and immediately registering a dependency
  /// via [LevitScope.put] (forwarding [tag] and [permanent], plus scope [name]
  /// and [args]).
  static LScope put<S>(
    S Function() builder, {
    Key? key,
    required Widget child,
    String? name,
    Object? tag,
    bool permanent = false,
    List<Object?>? args,
  }) {
    return LScope(
      key: key,
      name: name,
      args: args,
      configure: (s) {
        s.put<S>(builder, tag: tag, permanent: permanent);
      },
      child: child,
    );
  }

  /// A shorthand for creating a scope and registering a lazy singleton via
  /// [LevitScope.lazyPut] (forwarding [tag] and [permanent], plus scope [name]
  /// and [args]).
  static LScope lazyPut<S>(
    S Function() builder, {
    Key? key,
    required Widget child,
    String? name,
    Object? tag,
    bool permanent = false,
    List<Object?>? args,
  }) {
    return LScope(
      key: key,
      name: name,
      args: args,
      configure: (s) {
        s.lazyPut<S>(
          builder,
          tag: tag,
          permanent: permanent,
        );
      },
      child: child,
    );
  }

  /// A shorthand for creating a scope and registering a factory via
  /// [LevitScope.putFactory].
  static LScope putFactory<S>(
    S Function() builder, {
    Key? key,
    required Widget child,
    String? name,
    Object? tag,
    bool permanent = false,
    List<Object?>? args,
  }) {
    return LScope(
      key: key,
      name: name,
      args: args,
      configure: (s) {
        s.putFactory<S>(
          builder,
          tag: tag,
          permanent: permanent,
        );
      },
      child: child,
    );
  }

  /// A shorthand for creating a scope and registering an async lazy singleton
  /// via [LevitScope.lazyPutAsync].
  static LScope lazyPutAsync<S>(
    Future<S> Function() builder, {
    Key? key,
    required Widget child,
    String? name,
    Object? tag,
    bool permanent = false,
    List<Object?>? args,
  }) {
    return LScope(
      key: key,
      name: name,
      args: args,
      configure: (s) {
        s.lazyPutAsync<S>(
          builder,
          tag: tag,
          permanent: permanent,
        );
      },
      child: child,
    );
  }

  /// A shorthand for creating a scope and registering an async factory via
  /// [LevitScope.putFactoryAsync].
  static LScope putFactoryAsync<S>(
    Future<S> Function() builder, {
    Key? key,
    required Widget child,
    String? name,
    Object? tag,
    bool permanent = false,
    List<Object?>? args,
  }) {
    return LScope(
      key: key,
      name: name,
      args: args,
      configure: (s) {
        s.putFactoryAsync<S>(
          builder,
          tag: tag,
          permanent: permanent,
        );
      },
      child: child,
    );
  }

  /// Executes [builder] with the nearest [LScope] bound synchronously as
  /// [Ls.currentScope].
  ///
  /// This bridges Widget-tree scoping ([InheritedWidget]) and static scoping
  /// without allocating a new [Zone], allowing [Levit.find] to resolve from
  /// the nearest [LScope] during synchronous widget builds. Asynchronous
  /// callbacks scheduled inside [builder] do **not** inherit the bridged scope
  /// after [runBridged] returns.
  static R runBridged<R>(BuildContext context, R Function() builder) {
    final scope = _ScopeProvider.of(context);
    // Bridge widget-tree scope synchronously for `Levit.find` consistency.
    if (scope != null && !identical(scope, Ls.currentScope)) {
      return LsSpi.runSyncWithScope(scope, builder);
    }
    return builder();
  }

  /// Captures the nearest [LevitScope] from [context] and re-provides it to
  /// another subtree.
  ///
  /// Useful for dialogs, bottom sheets, and other overlay routes that are no
  /// longer descendants of the originating [LScope] widget tree. When using
  /// `levit_flutter`, prefer `showLevitDialog` and `showLevitModalBottomSheet`.
  ///
  /// Note: [capture] borrows the scope without extending its lifetime. If the
  /// originating [LScope] unmounts while the overlay remains open, the captured
  /// scope still disposes. If no local scope is found, [child] is returned
  /// unchanged.
  static Widget capture(BuildContext context, {required Widget child}) {
    final scope = _ScopeProvider.of(context);
    if (scope == null) return child;
    return _CapturedScope(scope: scope, child: child);
  }

  @override
  State<LScope> createState() => _LScopeState();

  /// Returns the nearest [LevitScope] from the widget tree, or `null` if none
  /// exists.
  ///
  /// When [listen] is `true`, registers a widget dependency so the caller
  /// rebuilds if the ancestor scope instance changes.
  static LevitScope? of(BuildContext context, {bool listen = false}) =>
      _ScopeProvider.of(context, listen: listen);
}

class _LScopeState extends State<LScope> {
  late final LScopeController _lifecycle;
  LevitScope? _parent;
  LevitScope? _renderedScope;
  Object? _renderedError;
  bool _hasRendered = false;

  @override
  void initState() {
    super.initState();
    LevitFlutter.ensureInitialized();
    _lifecycle = widget.lifecycle ?? LScopeController();
    _lifecycle.addListener(_changed);
  }

  void _changed() {
    if (!mounted || !_hasRendered) return;
    if (identical(_lifecycle.scope, _renderedScope) &&
        identical(_lifecycle.error, _renderedError)) {
      return;
    }
    setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final parent = _ScopeProvider.of(context, listen: true) ?? Ls.currentScope;
    if (!identical(parent, _parent)) {
      _parent = parent;
      _configure(parent);
    }
  }

  void _configure(LevitScope parent) {
    final asyncConfigure = widget._asyncConfigure;
    final syncConfigure = widget.configure;
    unawaited(
      _lifecycle.replace(
        parent: parent,
        name: widget.name ?? _uniqueScopeName(widget, this),
        initialize: (scope) {
          if (asyncConfigure != null) return asyncConfigure(scope);
          final result = syncConfigure?.call(scope);
          if (result is Future<void>) return result;
          return null;
        },
      ),
    );
  }

  @override
  void didUpdateWidget(LScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.lifecycle, oldWidget.lifecycle)) {
      throw StateError(
        'Keep the lifecycle controller stable or use a new widget key.',
      );
    }
    final parent = _parent;
    if (parent != null &&
        (widget.name != oldWidget.name ||
            (widget._asyncConfigure == null) !=
                (oldWidget._asyncConfigure == null) ||
            !_scopeArgsMatch(widget.args, oldWidget.args))) {
      _configure(parent);
    }
  }

  @override
  void dispose() {
    _lifecycle.removeListener(_changed);
    unawaited(
        _lifecycle._closeFromUnmount().catchError(_reportScopeCleanupError));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _hasRendered = true;
    final error = _lifecycle.error;
    final scope = _lifecycle.scope;
    _renderedError = error;
    _renderedScope = scope;
    if (error != null) {
      return widget.error?.call(context, error) ??
          const Text('Unable to open this screen.',
              textDirection: TextDirection.ltr);
    }
    if (scope != null) return _ScopeProvider(scope: scope, child: widget.child);
    return widget.loading?.call(context) ?? const SizedBox.shrink();
  }
}
