part of 'scope_library.dart';

/// Advanced Service Provider Interface (SPI) hooks exposed via
/// `package:levit_scope/spi.dart`.
///
/// Intended for framework and widget integrations rather than application code.
///
/// {@category SPI}
abstract final class LsSpi {
  static final Object _zoneScopeKey = Object();
  static bool _zoneKeyExposed = false;

  static bool Function(Object)? _ownsResource;
  static FutureOr<void> Function(Object)? _closeResource;
  static void Function(Object)? _checkResource;

  /// Internal, unstable input to [Zone.fork] for two distinct runtime keys.
  ///
  /// Each call returns a fresh mutable map. A fork handler can add its own
  /// values without modifying another construction or task.
  static Map<Object?, Object?> zoneValues(
    Object firstKey,
    Object firstValue,
    Object secondKey,
    Object secondValue,
  ) =>
      _ZoneValues(firstKey, firstValue, secondKey, secondValue);

  /// Installs the kit's internal, unstable reactive disposal adapter once per
  /// isolate. [matches] selects directly registered resources and factory
  /// results. [check] rejects self-disposal before removal. [close] is awaited
  /// after native disposal interfaces have taken precedence.
  static void installResourceAdapter({
    required bool Function(Object) matches,
    required void Function(Object) check,
    required FutureOr<void> Function(Object) close,
  }) {
    _ownsResource ??= matches;
    _checkResource ??= check;
    _closeResource ??= close;
  }

  /// Internal, unstable hook for failed store construction. Scope teardown
  /// waits for [cleanup] and reports failures even after registration removal.
  static Future<void> trackRollback(
      LevitScope scope, Object owner, Future<void> Function() cleanup) {
    Future<void> rollback() async {
      try {
        await cleanup();
      } catch (error, stack) {
        (scope._cancellationFailures ??= []).add(LevitDisposalFailure(
          resource: owner,
          error: error,
          stackTrace: stack,
        ));
      }
    }

    if (scope.isClosing || scope.isDisposed) return rollback();
    return Future<void>.value(scope.runInitialization(rollback));
  }

  /// Internal, unstable hook for registered instances that construct their
  /// value after registration. Lookups made in [scope] while [build] runs count
  /// as dependencies of [consumer], which therefore closes before them.
  static R runConstruction<R>(
          LevitScope scope, Object consumer, R Function() build) =>
      scope._guardInitialization(build, consumer: consumer);

  /// The [Zone] key used to identify the active [LevitScope].
  ///
  /// **Side effect:** Reading this getter permanently disables the zero-zone
  /// fast path in [Ls.currentScope] so manually constructed zones bound with
  /// [zoneScopeKey] are always inspected.
  static Object get zoneScopeKey {
    _zoneKeyExposed = true;
    return _zoneScopeKey;
  }

  /// Synchronously sets [scope] as [Ls.currentScope] and returns the previous
  /// synchronous override for restoration via [exitSyncScope].
  ///
  /// Enables zero-closure scope bridging inside hot-path synchronous frames
  /// (such as Flutter `Element.build`). Always pair with [exitSyncScope] in a
  /// `try`/`finally` block.
  static LevitScope? enterSyncScope(LevitScope scope) {
    final previous = Ls._syncScope;
    Ls._syncScope = scope;
    return previous;
  }

  /// Restores the synchronous scope override returned by [enterSyncScope].
  static void exitSyncScope(LevitScope? previous) {
    Ls._syncScope = previous;
  }

  /// Synchronously binds [scope] as [Ls.currentScope] for the duration of [fn]
  /// without allocating a new [Zone].
  ///
  /// **Precedence & Zone interaction:**
  /// - Synchronous bindings take precedence over [Zone]-bound scopes.
  /// - Plain `runZoned` / `Zone.fork` calls inside [fn] preserve this bridged
  ///   [scope].
  /// - Nested [LevitScopeImplicitScopeExtension.run] calls temporarily clear
  ///   and override this binding, then restore it on exit.
  /// - Asynchronous callbacks (timers, microtasks, `Future` continuations)
  ///   scheduled inside [fn] do **not** retain the bridged sync scope after
  ///   [fn] returns—they resolve from their enclosing [Zone] or root scope.
  static R runSyncWithScope<R>(LevitScope scope, R Function() fn) {
    final previous = enterSyncScope(scope);
    try {
      return fn();
    } finally {
      exitSyncScope(previous);
    }
  }
}

// Zone.fork copies its inputs with forEach. Avoid building a second hash
// table for the common pair of bindings, plus an optional reactive frame.
// Fall back to a normal map for arbitrary application fork handlers.
final class _ZoneValues extends MapBase<Object?, Object?> {
  _ZoneValues(this._first, this._firstValue, this._second, this._secondValue)
      : assert(_first != _second);

  final Object _first, _firstValue, _second, _secondValue;
  Object? _extra, _extraValue;
  Map<Object?, Object?>? _map;

  Map<Object?, Object?> get _materialized => _map ??= {
        _first: _firstValue,
        _second: _secondValue,
        if (_extra != null) _extra: _extraValue,
      };

  @override
  Object? operator [](Object? key) {
    if (_map != null) return _map![key];
    if (_first == key) return _firstValue;
    if (_second == key) return _secondValue;
    return _extra == key ? _extraValue : null;
  }

  @override
  void operator []=(Object? key, Object? value) {
    if (_map == null &&
        _extra == null &&
        key != null &&
        _first != key &&
        _second != key) {
      _extra = key;
      _extraValue = value;
    } else {
      _materialized[key] = value;
    }
  }

  @override
  void forEach(void Function(Object?, Object?) action) {
    if (_map != null) return _map!.forEach(action);
    action(_first, _firstValue);
    action(_second, _secondValue);
    if (_extra != null) action(_extra, _extraValue);
  }

  @override
  Iterable<Object?> get keys => _materialized.keys;

  @override
  Object? remove(Object? key) => _materialized.remove(key);

  @override
  void clear() => _materialized.clear();
}

/// The low-level global entry point for accessing the [LevitScope] system.
///
/// [Ls] ("Levit Scope") acts as a static proxy to the currently active [LevitScope].
/// It uses [Zone] values to determine the current scope context, defaulting to the
/// root scope if none is active.
///
/// High-level kits (`levit`, `levit_dart`, and `levit_flutter`) intentionally
/// hide [Ls] in favor of the unified `Levit` facade (`Levit.currentScope`,
/// `Levit.put`, `Levit.find`, etc.).
///
/// ```dart
/// // Finds AuthService in the current scope
/// final auth = Ls.find<AuthService>();
/// ```
///
/// {@category Scopes & DI}
class Ls {
  static final _root = LevitScope.root();
  static LevitScope? _syncScope;
  static int _activeZoneScopeDepth = 0;

  /// Returns the currently active [LevitScope].
  ///
  /// Resolution precedence:
  /// 1. Active synchronous scope bridge ([LsSpi.runSyncWithScope] /
  ///    [LsSpi.enterSyncScope]).
  /// 2. Enclosing [Zone] bound by [LevitScopeImplicitScopeExtension.run] (or
  ///    [LsSpi.zoneScopeKey]).
  /// 3. The global root scope.
  static LevitScope get currentScope {
    final sync = _syncScope;
    if (sync != null) return sync;
    if (_activeZoneScopeDepth == 0 && !LsSpi._zoneKeyExposed) {
      return _root;
    }
    final implicit = Zone.current[LsSpi._zoneScopeKey];
    if (implicit is LevitScope) return implicit;
    return _root;
  }

  /// {@macro levit_scope.put}
  ///
  /// Delegates to [currentScope].
  static S put<S>(S Function() builder, {Object? tag, bool permanent = false}) {
    return currentScope.put<S>(builder, tag: tag, permanent: permanent);
  }

  /// {@macro levit_scope.lazy_put}
  ///
  /// Delegates to [currentScope].
  static void lazyPut<S>(
    S Function() builder, {
    Object? tag,
    bool permanent = false,
  }) {
    currentScope.lazyPut<S>(
      builder,
      tag: tag,
      permanent: permanent,
    );
  }

  /// {@macro levit_scope.put_factory}
  ///
  /// Delegates to [currentScope].
  static void putFactory<S>(
    S Function() builder, {
    Object? tag,
    bool permanent = false,
  }) {
    currentScope.putFactory<S>(
      builder,
      tag: tag,
      permanent: permanent,
    );
  }

  /// {@macro levit_scope.lazy_put_async}
  ///
  /// Delegates to [currentScope].
  static Future<S> Function() lazyPutAsync<S>(
    Future<S> Function() builder, {
    Object? tag,
    bool permanent = false,
  }) {
    return currentScope.lazyPutAsync<S>(
      builder,
      tag: tag,
      permanent: permanent,
    );
  }

  /// {@macro levit_scope.put_factory_async}
  ///
  /// Delegates to [currentScope].
  static Future<S> Function() putFactoryAsync<S>(
    Future<S> Function() builder, {
    Object? tag,
    bool permanent = false,
  }) {
    return currentScope.putFactoryAsync<S>(
      builder,
      tag: tag,
      permanent: permanent,
    );
  }

  /// {@macro levit_scope.alias}
  ///
  /// Delegates to [currentScope].
  static void alias<Alias, Concrete extends Alias>({
    Object? sourceTag,
    Object? tag,
  }) {
    currentScope.alias<Alias, Concrete>(sourceTag: sourceTag, tag: tag);
  }

  /// {@macro levit_scope.find}
  ///
  /// Delegates to [currentScope].
  static S find<S>({Object? tag}) {
    return currentScope.find<S>(tag: tag);
  }

  /// {@macro levit_scope.find_or_null}
  ///
  /// Delegates to [currentScope].
  static S? findOrNull<S>({Object? tag}) {
    return currentScope.findOrNull<S>(tag: tag);
  }

  /// {@macro levit_scope.find_async}
  ///
  /// Delegates to [currentScope].
  static Future<S> findAsync<S>({Object? tag}) {
    return currentScope.findAsync<S>(tag: tag);
  }

  /// {@macro levit_scope.find_or_null_async}
  ///
  /// Delegates to [currentScope].
  static Future<S?> findOrNullAsync<S>({Object? tag}) {
    return currentScope.findOrNullAsync<S>(tag: tag);
  }

  /// Returns `true` if `(S, tag)` is registered in [currentScope] or any
  /// ancestor (including aliases).
  static bool isRegistered<S>({Object? tag}) {
    return currentScope.isRegistered<S>(tag: tag);
  }

  /// Returns `true` if `(S, tag)` has been instantiated in [currentScope] or
  /// any ancestor (resolving aliases and nullable singletons).
  static bool isInstantiated<S>({Object? tag}) {
    return currentScope.isInstantiated<S>(tag: tag);
  }

  /// {@macro levit_scope.delete}
  ///
  /// Delegates to [currentScope].
  static Future<bool> delete<S>({Object? tag, bool force = false}) {
    return currentScope.delete<S>(tag: tag, force: force);
  }

  /// {@macro levit_scope.reset}
  ///
  /// Delegates to [currentScope].
  static Future<void> reset({bool force = false}) {
    return currentScope.reset(force: force);
  }

  /// {@macro levit_scope.create_scope}
  ///
  /// Delegates to [currentScope].
  static LevitScope createScope(String name, {bool ownedByParent = true}) {
    return currentScope.createScope(name, ownedByParent: ownedByParent);
  }

  /// The number of local registrations in [currentScope] (including aliases).
  static int get registeredCount => currentScope.registeredCount;

  /// Debug keys for all locally registered dependencies and aliases in
  /// [currentScope].
  static List<String> get registeredKeys => currentScope.registeredKeys;

  /// Adds a global middleware to intercept dependency injection events.
  ///
  /// If [token] is provided, registration is unique per token: adding another
  /// middleware with the same token replaces the previous one.
  static void addMiddleware(LevitScopeMiddleware middleware, {Object? token}) {
    LevitScope.addMiddleware(middleware, token: token);
  }

  /// Removes a global middleware.
  static void removeMiddleware(LevitScopeMiddleware middleware) {
    LevitScope.removeMiddleware(middleware);
  }

  /// Removes the global middleware registered under [token] (and any sibling
  /// tokens bound to that same instance).
  ///
  /// Returns `true` if a matching middleware was removed, or `false` otherwise.
  static bool removeMiddlewareByToken(Object token) {
    return LevitScope.removeMiddlewareByToken(token);
  }
}

// Only a live synchronous bridge needs the zone comparison.
bool _crossesScopeBoundary(Zone self, Zone zone) =>
    identical(zone, self) ||
    !identical(Zone.current[LsSpi._zoneScopeKey], zone[LsSpi._zoneScopeKey]);

R _scopeRunHandler<R>(
  Zone self,
  ZoneDelegate parent,
  Zone zone,
  R Function() f,
) {
  final previousSync = Ls._syncScope;
  if (previousSync != null && _crossesScopeBoundary(self, zone)) {
    Ls._syncScope = null;
  }
  Ls._activeZoneScopeDepth++;
  try {
    return parent.run(zone, f);
  } finally {
    Ls._activeZoneScopeDepth--;
    Ls._syncScope = previousSync;
  }
}

R _scopeRunUnaryHandler<R, T>(
  Zone self,
  ZoneDelegate parent,
  Zone zone,
  R Function(T) f,
  T arg,
) {
  final previousSync = Ls._syncScope;
  if (previousSync != null && _crossesScopeBoundary(self, zone)) {
    Ls._syncScope = null;
  }
  Ls._activeZoneScopeDepth++;
  try {
    return parent.runUnary(zone, f, arg);
  } finally {
    Ls._activeZoneScopeDepth--;
    Ls._syncScope = previousSync;
  }
}

R _scopeRunBinaryHandler<R, T1, T2>(
  Zone self,
  ZoneDelegate parent,
  Zone zone,
  R Function(T1, T2) f,
  T1 arg1,
  T2 arg2,
) {
  final previousSync = Ls._syncScope;
  if (previousSync != null && _crossesScopeBoundary(self, zone)) {
    Ls._syncScope = null;
  }
  Ls._activeZoneScopeDepth++;
  try {
    return parent.runBinary(zone, f, arg1, arg2);
  } finally {
    Ls._activeZoneScopeDepth--;
    Ls._syncScope = previousSync;
  }
}

final ZoneSpecification _staticScopeZoneSpec = ZoneSpecification(
  run: _scopeRunHandler,
  runUnary: _scopeRunUnaryHandler,
  runBinary: _scopeRunBinaryHandler,
);

/// Extensions for executing code within a specific [LevitScope].
///
/// {@category Scopes & DI}
extension LevitScopeImplicitScopeExtension on LevitScope {
  /// Executes [callback] with this scope bound as the active scope in the
  /// current [Zone].
  ///
  /// Because binding uses a Dart [Zone], this scope propagates across
  /// asynchronous gaps (`await`, timers, microtasks) created inside [callback].
  /// Unlike `Levit.runInScope`, this does not dispose the scope when [callback]
  /// completes; the caller remains responsible for awaiting [LevitScope.dispose].
  ///
  /// Returns the result of [callback].
  R run<R>(R Function() callback) {
    if (identical(Zone.current[LsSpi._zoneScopeKey], this)) {
      // The zone already binds this scope, across asynchronous gaps too. Another
      // zone would only nest, once per run, under work that keeps triggering
      // itself. A synchronous bridge to another scope must still step aside.
      final previousSync = Ls._syncScope;
      Ls._syncScope = null;
      try {
        return callback();
      } finally {
        Ls._syncScope = previousSync;
      }
    }
    return runZoned(
      callback,
      zoneValues: {LsSpi._zoneScopeKey: this},
      zoneSpecification: _staticScopeZoneSpec,
    );
  }
}
