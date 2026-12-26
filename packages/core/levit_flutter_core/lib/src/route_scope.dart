part of '../levit_flutter_core.dart';

/// Visibility state for the route bound to an [LRouteScope].
///
/// {@category Flutter Widgets & Interop}
enum LRouteVisibility {
  /// No active route is currently bound to the scope.
  inactive,

  /// The bound route is the current visible route.
  current,

  /// The bound route is still active but currently covered by another route.
  covered,
}

class _RouteScopeProvider extends InheritedWidget {
  final ModalRoute<dynamic>? route;
  final LxReactive<LRouteVisibility> visibility;

  const _RouteScopeProvider({
    required this.route,
    required this.visibility,
    required super.child,
  });

  static _RouteScopeProvider? of(BuildContext context, {bool listen = false}) {
    return listen
        ? context.dependOnInheritedWidgetOfExactType<_RouteScopeProvider>()
        : context.getInheritedWidgetOfExactType<_RouteScopeProvider>();
  }

  @override
  bool updateShouldNotify(_RouteScopeProvider oldWidget) =>
      route != oldWidget.route || !identical(visibility, oldWidget.visibility);
}

class _RouteBinding extends StatefulWidget {
  final List<Object?>? args;
  final String ownerLabel;
  final Widget Function(
    BuildContext context,
    ModalRoute<dynamic>? route,
    void Function(LevitScope) bindScope,
    List<Object?> scopeArgs,
  ) builder;

  const _RouteBinding({
    this.args,
    required this.ownerLabel,
    required this.builder,
  });

  @override
  State<_RouteBinding> createState() => _RouteBindingState();
}

class _RouteBindingState extends State<_RouteBinding> {
  static int _nextBindingId = 0;
  late final String _viewKey = '${widget.ownerLabel}#${_nextBindingId++}';
  String _ownerPath(int? scopeId) => 'view:${scopeId ?? ''}:$_viewKey';
  late final LxVar<LRouteVisibility> _visibility = LxSpi.runWithOwner(
    _ownerPath(null),
    () => LxVar(LRouteVisibility.inactive, name: 'routeVisibility')
        .ownedBy(_ownerPath(null)),
  );

  // The binding survives an async initialization failure or scope replacement.
  // Move its inspector link while keeping the same signal for mounted listeners.
  void _bindScope(LevitScope scope) =>
      _visibility.ownerId = _ownerPath(scope.id);
  ModalRoute<dynamic>? _route;
  Animation<double>? _routeAnimation;
  Animation<double>? _secondaryAnimation;
  bool _visibilitySyncScheduled = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (!identical(_route, route)) {
      _unsubscribeFromRoute();
      _route = route;
      _subscribeToRoute();
    }
    _syncVisibility(allowDefer: true);
  }

  void _subscribeToRoute() {
    final route = _route;
    final animation = route?.animation;
    if (animation != null) {
      _routeAnimation = animation;
      animation.addStatusListener(_onAnimationStatusChanged);
    }

    final secondary = route?.secondaryAnimation;
    if (secondary != null && !identical(secondary, animation)) {
      _secondaryAnimation = secondary;
      secondary.addStatusListener(_onAnimationStatusChanged);
    }
  }

  void _unsubscribeFromRoute() {
    final animation = _routeAnimation;
    if (animation != null) {
      animation.removeStatusListener(_onAnimationStatusChanged);
      _routeAnimation = null;
    }

    final secondary = _secondaryAnimation;
    if (secondary != null) {
      secondary.removeStatusListener(_onAnimationStatusChanged);
      _secondaryAnimation = null;
    }
  }

  void _onAnimationStatusChanged(AnimationStatus _) {
    _syncVisibility();
  }

  void _syncVisibility({bool allowDefer = false}) {
    final next = switch (_route) {
      null => LRouteVisibility.inactive,
      final route when !route.isActive => LRouteVisibility.inactive,
      final route when route.isCurrent => LRouteVisibility.current,
      _ => LRouteVisibility.covered,
    };

    if (_visibility.value == next) return;
    if (allowDefer &&
        _visibility.hasListener &&
        SchedulerBinding.instance.schedulerPhase ==
            SchedulerPhase.persistentCallbacks) {
      if (!_visibilitySyncScheduled) {
        _visibilitySyncScheduled = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _visibilitySyncScheduled = false;
          if (mounted) _syncVisibility(allowDefer: false);
        });
      }
      return;
    }
    _visibility.value = next;
  }

  @override
  void dispose() {
    _unsubscribeFromRoute();
    unawaited(_visibility.dispose().catchError(_reportScopeCleanupError));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final route = _route;
    final scopeArgs = <Object?>[...?widget.args, route];

    return _RouteScopeProvider(
      route: route,
      visibility: _visibility,
      child: widget.builder(context, route, _bindScope, scopeArgs),
    );
  }
}

/// A route-aware wrapper around [LScope].
///
/// [LRouteScope] keeps the underlying dependency scope widget-tree-bound, while
/// binding its lifetime to the current [ModalRoute]. When the route identity
/// changes, the local scope is recreated. Descendants can observe route
/// visibility ([LRouteVisibility.current], [LRouteVisibility.covered], or
/// [LRouteVisibility.inactive]) through [visibilityOf].
///
/// Use [LRouteScope.async] for asynchronous route scope initialization.
///
/// ```dart
/// LRouteScope(
///   configure: (scope) => scope.put(DetailsController.new),
///   child: const DetailsPage(),
/// )
/// ```
///
/// {@category Flutter Widgets & Interop}
class LRouteScope extends StatelessWidget {
  /// Registers dependencies in this scope. A returned future delays [child]
  /// until setup succeeds, as in [LRouteScope.async].
  final dynamic Function(LevitScope scope)? configure;

  final FutureOr<void> Function(LevitScope scope)? _asyncConfigure;

  /// The widget subtree that will have access to this scope.
  final Widget child;

  /// A descriptive name for the scope.
  ///
  /// When omitted, uses the bound route's [RouteSettings.name] when available.
  /// Otherwise Levit generates a unique framework fallback name.
  final String? name;

  /// Optional dependency keys for reactive re-initialization.
  ///
  /// The bound [ModalRoute] is always appended internally so the scope resets
  /// when route identity changes.
  final List<Object?>? args;

  /// Optional loading builder (used with [LRouteScope.async] or predecessor draining).
  final Widget Function(BuildContext context)? loading;

  /// Optional error builder rendered when setup fails.
  final Widget Function(BuildContext context, Object error)? error;

  /// Creates a synchronously configured route-bound dependency scope.
  const LRouteScope({
    super.key,
    this.configure,
    required this.child,
    this.name,
    this.args,
    this.loading,
    this.error,
  }) : _asyncConfigure = null;

  /// Creates an asynchronously initialized route-bound dependency scope.
  ///
  /// ```dart
  /// LRouteScope.async(
  ///   configure: (scope) async {
  ///     scope.lazyPutAsync(SessionService.load);
  ///     await scope.findAsync<SessionService>();
  ///   },
  ///   loading: (_) => const CircularProgressIndicator(),
  ///   child: const SessionPage(),
  /// )
  /// ```
  const LRouteScope.async({
    super.key,
    required FutureOr<void> Function(LevitScope scope) configure,
    required this.child,
    this.name,
    this.loading,
    this.error,
    this.args,
  })  : configure = null,
        _asyncConfigure = configure;

  /// A shorthand for creating a route-bound scope and immediately registering
  /// a dependency.
  static LRouteScope put<S>(
    S Function() builder, {
    Key? key,
    required Widget child,
    String? name,
    Object? tag,
    bool permanent = false,
    List<Object?>? args,
  }) {
    return LRouteScope(
      key: key,
      name: name,
      args: args,
      configure: (s) {
        s.put<S>(builder, tag: tag, permanent: permanent);
      },
      child: child,
    );
  }

  /// A shorthand for creating a route-bound scope and registering a lazy
  /// singleton dependency.
  static LRouteScope lazyPut<S>(
    S Function() builder, {
    Key? key,
    required Widget child,
    String? name,
    Object? tag,
    bool permanent = false,
    List<Object?>? args,
  }) {
    return LRouteScope(
      key: key,
      name: name,
      args: args,
      configure: (s) {
        s.lazyPut<S>(builder, tag: tag, permanent: permanent);
      },
      child: child,
    );
  }

  /// A shorthand for creating a route-bound scope and registering a factory
  /// dependency.
  static LRouteScope putFactory<S>(
    S Function() builder, {
    Key? key,
    required Widget child,
    String? name,
    Object? tag,
    bool permanent = false,
    List<Object?>? args,
  }) {
    return LRouteScope(
      key: key,
      name: name,
      args: args,
      configure: (s) {
        s.putFactory<S>(builder, tag: tag, permanent: permanent);
      },
      child: child,
    );
  }

  /// A shorthand for creating a route-bound scope and registering an async
  /// lazy singleton dependency.
  static LRouteScope lazyPutAsync<S>(
    Future<S> Function() builder, {
    Key? key,
    required Widget child,
    String? name,
    Object? tag,
    bool permanent = false,
    List<Object?>? args,
  }) {
    return LRouteScope(
      key: key,
      name: name,
      args: args,
      configure: (s) {
        s.lazyPutAsync<S>(builder, tag: tag, permanent: permanent);
      },
      child: child,
    );
  }

  /// A shorthand for creating a route-bound scope and registering an async
  /// factory dependency.
  static LRouteScope putFactoryAsync<S>(
    Future<S> Function() builder, {
    Key? key,
    required Widget child,
    String? name,
    Object? tag,
    bool permanent = false,
    List<Object?>? args,
  }) {
    return LRouteScope(
      key: key,
      name: name,
      args: args,
      configure: (s) {
        s.putFactoryAsync<S>(builder, tag: tag, permanent: permanent);
      },
      child: child,
    );
  }

  /// The [ModalRoute] currently bound to the nearest [LRouteScope], or `null`
  /// if no route scope ancestor exists.
  ///
  /// Set [listen] to `true` to rebuild when the bound route changes.
  static ModalRoute<dynamic>? routeOf(
    BuildContext context, {
    bool listen = false,
  }) =>
      _RouteScopeProvider.of(context, listen: listen)?.route;

  /// Reactive visibility for the nearest [LRouteScope], or `null` if no route
  /// scope ancestor exists.
  ///
  /// Observe this with [LWatch] or [LWatch.value] when route visibility matters.
  static LxReactive<LRouteVisibility>? visibilityOf(
    BuildContext context, {
    bool listen = false,
  }) =>
      _RouteScopeProvider.of(context, listen: listen)?.visibility;

  /// Current [LRouteVisibility] value for the nearest [LRouteScope], returning
  /// [LRouteVisibility.inactive] if none exists.
  static LRouteVisibility visibilityValueOf(
    BuildContext context, {
    bool listen = false,
  }) =>
      visibilityOf(context, listen: listen)?.value ?? LRouteVisibility.inactive;

  @override
  Widget build(BuildContext context) {
    final asyncConfigure = _asyncConfigure;
    return _RouteBinding(
      args: args,
      ownerLabel: 'LRouteScope',
      builder: (context, route, bindScope, scopeArgs) {
        final resolvedName = name ??
            route?.settings.name ??
            _uniqueScopeName('LRouteScope', context);
        if (asyncConfigure != null) {
          return LScope.async(
            name: resolvedName,
            args: scopeArgs,
            configure: (scope) {
              bindScope(scope);
              return asyncConfigure(scope);
            },
            loading: loading,
            error: error,
            child: child,
          );
        }
        return LScope(
          name: resolvedName,
          args: scopeArgs,
          configure: (scope) {
            bindScope(scope);
            return configure?.call(scope);
          },
          loading: loading,
          error: error,
          child: child,
        );
      },
    );
  }
}
