part of 'dart_core_library.dart';

/// The central entry point for the Levit framework.
///
/// [Levit] unifies the capabilities of `levit_scope` (Dependency Injection)
/// and `levit_reactive` (Reactivity) into a single, cohesive API. It manages
/// controller lifecycles, configuration, reactive batching, and global
/// middleware.
///
/// Use [put] / [lazyPut] / [lazyPutAsync] to register dependencies and [find]
/// to resolve them in pure Dart. In Flutter widget trees that use `LScope`,
/// prefer `context.levit.find<T>()` over bare [Levit.find]. Auto-linking of
/// reactive state to [LevitController] lifecycles is enabled by default; call
/// [disableAutoLinking] only when opting into fully manual ownership.
///
/// {@category Scopes & DI}
class Levit {
  // ------------------------------------------------------------
  //    Reactive API accessors
  // ------------------------------------------------------------

  /// Whether to capture stack traces on state changes.
  ///
  /// Enabling this incurs a significant performance penalty.
  /// Use only for debugging.
  static bool get captureStackTrace => Lx.captureStackTrace;

  /// Sets whether stack traces are captured on state changes.
  static set captureStackTrace(bool value) {
    Lx.captureStackTrace = value;
  }

  /// Whether to collect performance statistics for [LxWorker].
  static bool get enableWorkerStats => Lx.enableWorkerStats;

  /// Sets whether performance statistics are collected for [LxWorker] instances.
  static set enableWorkerStats(bool value) {
    Lx.enableWorkerStats = value;
  }

  /// Executes [callback] in a synchronous batch.
  ///
  /// Notifications are deferred until the batch completes, ensuring that
  /// observers are only notified once even if multiple values change.
  ///
  /// ```dart
  /// Levit.batch(() {
  ///   firstName.value = 'Jane';
  ///   lastName.value = 'Doe';
  /// });
  /// ```
  ///
  /// Returns the value returned by [callback].
  ///
  /// Throws any exception thrown by [callback].
  static R batch<R>(R Function() callback) {
    return Lx.batch(callback);
  }

  /// Executes an asynchronous [callback] in a batch.
  ///
  /// Notifications are batched across awaits only in this execution context.
  /// Concurrent batches flush independently, and nested batches merge at the
  /// outer open boundary. Errors flush pending notifications before propagating.
  /// Values remain shared: outside writes notify immediately, including writes
  /// to the same reactive. A pending batch preserves normal listener order
  /// in other contexts, including nested writes. Batching provides neither
  /// isolation nor rollback.
  ///
  /// Returns the value returned by [callback].
  ///
  /// Throws any exception thrown by [callback].
  static Future<R> batchAsync<R>(Future<R> Function() callback) {
    return Lx.batchAsync(callback);
  }

  /// Reads reactive state without subscribing an enclosing consumer.
  static R untracked<R>(R Function() read) {
    return Lx.untracked(read);
  }

  /// Whether the current execution context has an open reactive batch.
  static bool get isBatching => Lx.isBatching;

  /// Bypasses all state middlewares for the duration of [action].
  ///
  /// Throws any exception thrown by [action].
  static void runWithoutStateMiddleware(void Function() action) {
    Lx.runWithoutMiddleware(action);
  }

  /// Clears all user/external state middlewares while preserving the internal
  /// auto-linking middleware unless [disableAutoLinking] was called.
  static void clearStateMiddlewares() {
    Lx.clearMiddlewares();
    if (!_autoLinkingDisabledByUser && _autoLinkMiddleware != null) {
      Lx.addMiddleware(_autoLinkMiddleware!);
    }
  }

  /// Checks if [middleware] is currently registered.
  static bool containsStateMiddleware(LevitReactiveMiddleware middleware) {
    return Lx.containsMiddleware(middleware);
  }

  /// Checks whether a state middleware [token] is currently registered.
  static bool containsStateMiddlewareToken(Object token) {
    return Lx.containsMiddlewareToken(token);
  }

  // ------------------------------------------------------------
  //    Levit API accessors
  // ------------------------------------------------------------

  /// The currently active [LevitScope] for this execution zone, or the root scope.
  static LevitScope get currentScope {
    _ensureDefaultAutoLinking();
    return Ls.currentScope;
  }

  /// Instantiates and registers a dependency.
  ///
  /// The [builder] is executed immediately. A directly registered [LxReactive]
  /// is owned by this registration and closed on removal, including when
  /// auto-linking is disabled. Collection contents remain borrowed.
  /// If [permanent] is `true`, the instance survives a *non-forced* [reset].
  /// Scope disposal always force-clears permanent registrations so they do not
  /// leak across disposed scopes. Prefer `permanent: true` on root or
  /// long-lived scopes.
  ///
  /// ```dart
  /// final service = Levit.put(() => AuthService());
  /// ```
  static S put<S>(S Function() builder, {Object? tag, bool permanent = false}) {
    _ensureDefaultAutoLinking();
    return Ls.put<S>(builder, tag: tag, permanent: permanent);
  }

  /// Registers a lazy singleton dependency builder.
  ///
  /// The [builder] runs only when the dependency is first requested.
  ///
  /// * If [permanent] is `true`, registration survives a *non-forced* [reset].
  ///   Scope disposal always force-clears permanent registrations.
  static void lazyPut<S>(
    S Function() builder, {
    Object? tag,
    bool permanent = false,
  }) {
    _ensureDefaultAutoLinking();
    Ls.lazyPut<S>(
      builder,
      tag: tag,
      permanent: permanent,
    );
  }

  /// Registers a factory dependency builder that runs on every lookup.
  ///
  /// Disposable results belong to the registering scope and close in reverse
  /// creation order on removal.
  static void putFactory<S>(
    S Function() builder, {
    Object? tag,
    bool permanent = false,
  }) {
    _ensureDefaultAutoLinking();
    Ls.putFactory<S>(
      builder,
      tag: tag,
      permanent: permanent,
    );
  }

  /// Registers an asynchronous lazy singleton dependency builder.
  ///
  /// Retrieve the instance using [findAsync].
  /// - [tag]: Optional key qualifier.
  /// - [permanent]: When `true`, survives a *non-forced* [reset] only (scope
  ///   disposal always force-clears permanent registrations).
  ///
  /// Returns a convenience trigger function equivalent to
  /// `() => Levit.findAsync<S>(tag: tag)`.
  static Future<S> Function() lazyPutAsync<S>(
    Future<S> Function() builder, {
    Object? tag,
    bool permanent = false,
  }) {
    _ensureDefaultAutoLinking();
    return Ls.lazyPutAsync<S>(
      builder,
      tag: tag,
      permanent: permanent,
    );
  }

  /// Registers an asynchronous factory dependency builder that runs on every
  /// [findAsync] lookup.
  ///
  /// Disposable results belong to the registering scope and close in reverse
  /// creation order on removal.
  ///
  /// Returns a convenience trigger function equivalent to
  /// `() => Levit.findAsync<S>(tag: tag)`.
  static Future<S> Function() putFactoryAsync<S>(
    Future<S> Function() builder, {
    Object? tag,
    bool permanent = false,
  }) {
    _ensureDefaultAutoLinking();
    return Ls.putFactoryAsync<S>(
      builder,
      tag: tag,
      permanent: permanent,
    );
  }

  /// Binds [Alias] to an existing local singleton [Concrete] without creating
  /// a second ownership lifecycle.
  ///
  /// Use [sourceTag] to select a tagged [Concrete] registration and [tag] to
  /// disambiguate the alias. Deleting the alias does not dispose [Concrete].
  /// Throws [StateError] if [Concrete] is missing, is a factory, or [Alias] is
  /// already registered, and [ArgumentError] if both keys are identical.
  ///
  /// ```dart
  /// Levit.put(() => HttpUsersRepository());
  /// Levit.alias<UsersRepository, HttpUsersRepository>();
  /// ```
  static void alias<Alias, Concrete extends Alias>({
    Object? sourceTag,
    Object? tag,
  }) {
    Ls.alias<Alias, Concrete>(sourceTag: sourceTag, tag: tag);
  }

  /// Finds a registered instance of type [S] (qualified by [tag]) in
  /// [currentScope] or an ancestor scope.
  ///
  /// Throws an [Exception] if missing, or a [StateError] if a walked scope is
  /// closing/disposed or the match is an uninstantiated [lazyPutAsync].
  ///
  /// ```dart
  /// final service = Levit.find<AuthService>();
  /// ```
  static S find<S>({Object? tag}) {
    return Ls.find<S>(tag: tag);
  }

  /// Finds an instance of type [S] (qualified by [tag]), or returns `null` if
  /// missing. Propagates builder, init, and [StateError] failures.
  static S? findOrNull<S>({Object? tag}) {
    return Ls.findOrNull<S>(tag: tag);
  }

  /// Asynchronously finds an instance of type [S] (qualified by [tag]).
  ///
  /// Works for both [lazyPutAsync] and synchronous registrations. Throws an
  /// [Exception] if missing or a [StateError] if a walked scope is
  /// closing/disposed.
  static Future<S> findAsync<S>({Object? tag}) {
    return Ls.findAsync<S>(tag: tag);
  }

  /// Asynchronously finds an instance of type [S] (qualified by [tag]), or
  /// returns `null` if missing. Propagates builder, init, and [StateError]
  /// failures.
  static Future<S?> findOrNullAsync<S>({Object? tag}) {
    return Ls.findOrNullAsync<S>(tag: tag);
  }

  /// Returns `true` if type [S] is registered.
  static bool isRegistered<S>({Object? tag}) {
    return Ls.isRegistered<S>(tag: tag);
  }

  /// Returns `true` if type [S] is already instantiated (not just pending lazy init).
  static bool isInstantiated<S>({Object? tag}) {
    return Ls.isInstantiated<S>(tag: tag);
  }

  /// Removes the local registration for [S] and awaits disposal of any owned instances.
  ///
  /// Disposes [LevitScopeDisposable] (`onClose`), [LevitDisposable] (`dispose`),
  /// and disposable factory results owned by this registration. Removing an
  /// alias created by [alias] removes only the alias without disposing
  /// the canonical instance.
  ///
  /// If [force] is `true`, deletes even if the dependency was marked as `permanent`.
  /// Always `await` deletion before replacing an instantiated registration.
  /// Returns `true` if a registration was found and removed.
  static Future<bool> delete<S>({Object? tag, bool force = false}) {
    return Ls.delete<S>(tag: tag, force: force);
  }

  /// Disposes all non-permanent dependencies in the current scope.
  ///
  /// If [force] is `true`, also disposes permanent dependencies. Always `await`
  /// completion so asynchronous cleanup finishes deterministically.
  static Future<void> reset({bool force = false}) {
    return Ls.reset(force: force);
  }

  /// Creates a new child scope branching from [currentScope].
  ///
  /// Child scopes can override parent dependencies and provide their own
  /// isolated lifecycle. The [name] is used for profiling and logs. When
  /// [ownedByParent] is `true` (default), disposing the parent automatically
  /// disposes this child first; always `await scope.dispose()` when done.
  static LevitScope createScope(String name, {bool ownedByParent = true}) {
    _ensureDefaultAutoLinking();
    return Ls.createScope(name, ownedByParent: ownedByParent);
  }

  /// Runs [callback] in a fresh child scope and awaits its disposal on exit.
  ///
  /// This helper is ideal for tests and short-lived workflows where manual
  /// `createScope`/`dispose` plumbing adds noise.
  ///
  /// Uses [name] for scope diagnostics and middleware metadata.
  /// If [parentScope] is provided, the child scope is created under that scope;
  /// otherwise it is created under [currentScope].
  ///
  /// ```dart
  /// final ping = await Levit.runInScope(() async {
  ///   Levit.put(() => ApiClient());
  ///   return await Levit.find<ApiClient>().ping();
  /// });
  /// ```
  ///
  /// Returns the value returned by [callback].
  ///
  /// Throws any exception thrown by [callback] after disposing the child scope.
  static Future<R> runInScope<R>(
    FutureOr<R> Function() callback, {
    String name = 'scoped_run',
    LevitScope? parentScope,
  }) async {
    _ensureDefaultAutoLinking();
    final scope = (parentScope ?? Ls.currentScope).createScope(name);
    try {
      return await scope.run(callback);
    } finally {
      await scope.dispose();
    }
  }

  // -------------------------------------------------------------
  //    Middleware accessors
  // -------------------------------------------------------------

  /// The total number of dependencies registered in the current active scope.
  static int get registeredCount => Ls.registeredCount;

  /// A list of all registration keys (type + tag) in the current active scope.
  static List<String> get registeredKeys => Ls.registeredKeys;

  /// Adds a global middleware for receiving dependency injection events.
  ///
  /// Pass a stable [token] per concern so re-registering with the same token
  /// replaces the previous middleware in place and allows cleanup via
  /// [removeDependencyMiddlewareByToken].
  static void addDependencyMiddleware(
    LevitScopeMiddleware middleware, {
    Object? token,
  }) {
    Ls.addMiddleware(middleware, token: token);
  }

  /// Removes a previously registered DI middleware.
  static void removeDependencyMiddleware(LevitScopeMiddleware middleware) {
    Ls.removeMiddleware(middleware);
  }

  /// Removes a DI middleware by [token]. Returns `true` if one was removed.
  static bool removeDependencyMiddlewareByToken(Object token) {
    return Ls.removeMiddlewareByToken(token);
  }

  /// Adds a global reactive state middleware.
  ///
  /// Pass a stable [token] per concern so re-registering replaces in place and
  /// cleanup can use [removeStateMiddlewareByToken].
  static void addStateMiddleware(
    LevitReactiveMiddleware middleware, {
    Object? token,
  }) {
    Lx.addMiddleware(middleware, token: token);
  }

  /// Removes a global reactive state middleware.
  static void removeStateMiddleware(LevitReactiveMiddleware middleware) {
    Lx.removeMiddleware(middleware);
  }

  /// Removes a state middleware by [token]. Returns `true` if one was removed.
  static bool removeStateMiddlewareByToken(Object token) {
    return Lx.removeMiddlewareByToken(token);
  }

  // -------------------------------------------------------------
  //   Auto-Linking
  // -------------------------------------------------------------

  static LevitReactiveMiddleware? _autoLinkMiddleware;
  static LevitScopeMiddleware? _autoDisposeMiddleware;
  static bool _autoLinkingDisabledByUser = false;

  static bool _resourcesInstalled = false;

  static void _installResources() {
    if (_resourcesInstalled) return;
    LsSpi.installResourceAdapter(
      matches: (item) => item is LxReactive,
      check: (item) {
        if (item is LxReactive && LxSpi.isExecuting(item)) {
          throw StateError('A reactive cannot remove its own registration.');
        }
      },
      close: (item) => LxSpi.closeSyncOrAsync(item as LxReactive),
    );
    _resourcesInstalled = true;
  }

  static void _ensureDefaultAutoLinking() {
    _installResources();
    if (!_autoLinkingDisabledByUser) {
      if (_autoLinkMiddleware == null) {
        enableAutoLinking();
      } else if (!Lx.containsMiddleware(_autoLinkMiddleware!)) {
        Lx.addMiddleware(_autoLinkMiddleware!);
      }
    }
  }

  /// Whether automatic linking of reactive state to [LevitController]
  /// lifecycles is currently enabled.
  ///
  /// Auto-linking is enabled by default across pure Dart and Flutter runtimes
  /// unless explicitly opted out via [disableAutoLinking]. Reading this getter
  /// lazily activates the default auto-linking middleware if it has not been
  /// initialized yet and was not opted out.
  static bool get isAutoLinkingEnabled {
    _ensureDefaultAutoLinking();
    return _autoLinkMiddleware != null &&
        Lx.containsMiddleware(_autoLinkMiddleware!);
  }

  /// Enables automatic linking of reactive state to [LevitController]
  /// lifecycles.
  ///
  /// Auto-linking is enabled by default; call this method only to re-enable it
  /// after [disableAutoLinking]. When enabled, [LxReactive] objects created
  /// while instantiating or initializing a [LevitController] (or inside a
  /// [LevitStore] builder) are automatically registered through
  /// [LevitController.own] and closed when that owner closes. Async capture
  /// follows the initializer across awaits. Unrelated contexts retain their
  /// own ownership rules while it is pending.
  ///
  /// Monitoring (`levit_monitor`) never alters the auto-linking preference.
  /// External/non-reactive resources and reactives created outside construction
  /// or `onInit` must still be registered explicitly with `own(...)` (or an
  /// `lx*` shorthand such as `lxComputed`, `lxAsyncComputed`, `lxStream`, or
  /// `lxFuture`).
  static void enableAutoLinking() {
    _installResources();
    _autoLinkingDisabledByUser = false;
    if (_autoLinkMiddleware != null) {
      if (!Lx.containsMiddleware(_autoLinkMiddleware!)) {
        Lx.addMiddleware(_autoLinkMiddleware!);
      }
      return;
    }

    _autoLinkMiddleware = _AutoLinkMiddleware();
    _autoDisposeMiddleware = _AutoDisposeMiddleware();

    Lx.addMiddleware(_autoLinkMiddleware!);
    LevitScope.addMiddleware(_autoDisposeMiddleware!);
  }

  /// Disables automatic linking and opts out of default activation.
  ///
  /// Advanced option for applications that prefer fully manual `own(...)`
  /// registration without constructor/`onInit` capture zones.
  static void disableAutoLinking() {
    _installResources();
    _autoLinkingDisabledByUser = true;
    if (_autoLinkMiddleware == null) return; // Already disabled

    Lx.removeMiddleware(_autoLinkMiddleware!);
    LevitScope.removeMiddleware(_autoDisposeMiddleware!);

    _autoLinkMiddleware = null;
    _autoDisposeMiddleware = null;
  }

  // -------------------------------------------------------------
  //    Internal utils
  // -------------------------------------------------------------

  static bool _canDisposeItem(Object item) {
    if (item is LxReactive ||
        item is LevitScopeDisposable ||
        item is LevitDisposable ||
        item is StreamSubscription ||
        item is Timer ||
        item is Sink ||
        item is FutureOr<void> Function()) {
      return true;
    }
    for (final adapter in LevitResourceDisposerSpi._adapters) {
      if (adapter.matches(item)) return true;
    }
    return false;
  }

  /// Runs a supported typed cleanup operation. Other resources need an adapter.
  static FutureOr<void> _levitDisposeItem(Object item) => switch (item) {
        LxReactive() => LxSpi.closeSyncOrAsync(item),
        LevitScopeDisposable() => item.onClose(),
        LevitDisposable() => item.dispose(),
        _ => _disposeExternalResource(item),
      };

  static FutureOr<void> _disposeExternalResource(Object item) {
    if (item is StreamSubscription) return item.cancel();
    if (item is Timer) {
      item.cancel();
      return null;
    }
    if (item is StreamSink) return item.close().then<void>((_) {});
    if (item is Sink) {
      item.close();
      return null;
    }
    if (item is FutureOr<void> Function()) return item();
    for (final adapter in LevitResourceDisposerSpi._adapters) {
      if (adapter.matches(item)) return adapter.dispose(item);
    }
    return null;
  }
}

final class _LevitResourceAdapter {
  final Object token;
  final bool Function(Object resource) matches;
  final FutureOr<void> Function(Object resource) dispose;

  const _LevitResourceAdapter({
    required this.token,
    required this.matches,
    required this.dispose,
  });
}

/// Service Provider Interface for registering external resource disposal
/// adapters with [LevitController.own] and [LevitRef.own].
///
/// Platform packages such as `levit_flutter_core` use this SPI to teach
/// `own(...)` how to dispose platform-specific types (for example Flutter's
/// `ChangeNotifier`) without coupling `levit_dart_core` to platform SDKs.
///
/// **Adapter precedence:**
/// 1. Explicit `dispose:` callback passed to `own(resource, dispose: ...)`.
/// 2. Built-in adapters ([LxReactive], [LevitScopeDisposable],
///    [LevitDisposable], [StreamSubscription], [Timer], [StreamSink], [Sink],
///    and `FutureOr<void> Function()`).
/// 3. Registered SPI adapters in registration order (first match wins).
///
/// {@category SPI}
abstract final class LevitResourceDisposerSpi {
  static final List<_LevitResourceAdapter> _adapters = [];

  /// Registers a resource disposal adapter keyed by [token].
  ///
  /// Re-registering the same [token] replaces the existing adapter entry,
  /// keeping registration idempotent.
  static void registerAdapter({
    required Object token,
    required bool Function(Object resource) matches,
    required FutureOr<void> Function(Object resource) dispose,
  }) {
    final entry = _LevitResourceAdapter(
      token: token,
      matches: matches,
      dispose: dispose,
    );
    final existingIndex = _adapters.indexWhere((a) => a.token == token);
    if (existingIndex >= 0) {
      _adapters[existingIndex] = entry;
    } else {
      _adapters.add(entry);
    }
  }

  /// Removes the adapter registered under [token], if any.
  ///
  /// Returns `true` if an adapter was removed, or `false` if [token] was not
  /// registered.
  static bool unregisterAdapter(Object token) {
    final initialLength = _adapters.length;
    _adapters.removeWhere((a) => a.token == token);
    return _adapters.length != initialLength;
  }

  /// Returns `true` when an adapter is registered under [token].
  static bool hasAdapter(Object token) =>
      _adapters.any((a) => a.token == token);

  /// Internal, unstable. Whether `own(resource)` could dispose [resource]
  /// without an explicit `dispose:` callback, through a built-in adapter or a
  /// registered SPI adapter.
  static bool canDispose(Object resource) => Levit._canDisposeItem(resource);

  /// Internal, unstable. Disposes [resource] with the same adapter precedence
  /// as `own(...)` (built-in adapters, then registered SPI adapters) and
  /// returns the cleanup result.
  ///
  /// Synchronous adapters complete before this returns; asynchronous cleanup
  /// is returned as a [Future] for the caller to await or report. Unsupported
  /// resources are ignored; check [canDispose] first.
  static FutureOr<void> disposeResource(Object resource) =>
      Levit._levitDisposeItem(resource);
}

/// Fluent extensions for naming and configuring reactive objects.
///
/// {@category Reactive State}
extension LxNamingExtension<R extends LxReactive> on R {
  /// Assigns a debug [name] to this reactive object and returns `this`.
  R named(String name) {
    this.name = name;
    return this;
  }

  /// Associates this reactive object with an owner ID for diagnostics.
  R ownedBy(String ownerId) {
    this.ownerId = ownerId;
    return this;
  }
}
