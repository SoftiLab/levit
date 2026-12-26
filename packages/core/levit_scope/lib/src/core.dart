part of 'scope_library.dart';

/// An interface for objects that participate in the [LevitScope] lifecycle.
///
/// Extend or implement this class to receive callbacks for initialization,
/// scope attachment, and disposal. This ensures deterministic cleanup when the
/// owning scope is disposed.
///
/// ```dart
/// class MyService extends LevitScopeDisposable {
///   @override
///   void onInit() {
///     // Initialize internal state.
///   }
///
///   @override
///   Future<void> onClose() async {
///     // Release resources asynchronously.
///   }
/// }
/// ```
///
/// {@category Scopes & DI}
abstract class LevitScopeDisposable {
  /// Creates a [LevitScopeDisposable].
  const LevitScopeDisposable();

  /// Called immediately after the object is instantiated.
  ///
  /// Use this method for isolated initialization logic, such as setting up
  /// internal state or starting independent listeners. This runs before the
  /// object is returned to the caller.
  void onInit() {}

  /// Called when the object is attached to a [LevitScope].
  ///
  /// This occurs after [onInit]. Use this callback if your initialization
  /// logic requires access to the scope itself or the registration [key].
  ///
  /// [scope] is the [LevitScope] that manages this object.
  /// [key] is a human-readable debug key for this registration (not guaranteed
  /// collision-free across custom tags with identical `toString()`).
  ///
  /// If either [onInit] or [didAttachToScope] throws, the scope rolls back
  /// instantiation and invokes [onClose] on the aborted instance.
  /// Both hooks run under the initialization guard. Deleting the current
  /// registration or disposing its scope from either hook raises [StateError].
  void didAttachToScope(LevitScope scope, {String? key}) {}

  /// Called when the object is removed from the scope or the scope is disposed.
  ///
  /// If an object implements both [LevitScopeDisposable] and [LevitDisposable],
  /// [LevitScope] invokes [onClose] only. Use this method to release resources,
  /// close streams, or cancel timers.
  FutureOr<void> onClose() {}
}

/// A resource with an explicit, optionally asynchronous disposal operation.
///
/// Unlike [LevitScopeDisposable], this contract has no initialization hooks.
/// A directly registered instance implementing this interface is owned by its
/// registration scope and disposed when that registration is removed (if an
/// object also implements [LevitScopeDisposable], [LevitScopeDisposable.onClose]
/// takes precedence).
///
/// {@category Scopes & DI}
abstract interface class LevitDisposable {
  /// Releases resources held by this object.
  FutureOr<void> dispose();
}

/// Advanced SPI boundary that rejects cleanup from work it is currently
/// draining (`package:levit_scope/spi.dart`).
///
/// Intended for framework and runtime owners rather than application code.
///
/// {@category SPI}
abstract interface class LevitExecutionBoundary {
  /// Throws a [StateError] if called synchronously from inside work currently
  /// owned or drained by this boundary.
  void assertCanDispose();
}

/// Advanced SPI contract for drainable owners whose timed-out
/// [LevitDrainable.drain] may be abandoned by [LevitScope] during teardown
/// (`package:levit_scope/spi.dart`).
///
/// Intended for framework and runtime owners rather than application code.
///
/// {@category SPI}
abstract interface class LevitDrainAbandonable {
  /// Marks a timed-out [LevitDrainable.drain] as abandoned by the owning scope
  /// so subsequent [LevitScopeDisposable.onClose] or [LevitDisposable.dispose]
  /// can still release remaining sibling resources without re-awaiting the
  /// stalled drain.
  void markDrainAbandoned();
}

/// Advanced SPI contract for owned asynchronous work that must settle before
/// dependencies are released (`package:levit_scope/spi.dart`).
///
/// During disposal, [LevitScope] uses a two-phase protocol: it invokes
/// [requestCancel] across all owned resources first, then awaits [drain] on
/// each resource before calling [LevitScopeDisposable.onClose] or
/// [LevitDisposable.dispose].
///
/// {@category SPI}
abstract interface class LevitDrainable {
  /// Stops admission and requests cooperative cancellation immediately.
  void requestCancel();

  /// Waits for active work, including its finally blocks.
  Future<void> drain();
}

/// One failure captured while a scope or resource owner was being disposed.
///
/// {@category Scopes & DI}
final class LevitDisposalFailure {
  /// The resource whose cleanup failed.
  final Object resource;

  /// The error thrown by the resource.
  final Object error;

  /// The associated stack trace.
  final StackTrace stackTrace;

  /// Creates a disposal failure record.
  const LevitDisposalFailure({
    required this.resource,
    required this.error,
    required this.stackTrace,
  });

  @override
  String toString() => 'LevitDisposalFailure(${resource.runtimeType}: $error)';
}

/// Aggregate error thrown after best-effort disposal has finished.
///
/// Cleanup always continues after an individual failure. Callers receive this
/// exception only after every selected resource has been given a chance to
/// close.
///
/// {@category Scopes & DI}
final class LevitDisposalException implements Exception {
  /// All failures in deterministic disposal order.
  final List<LevitDisposalFailure> failures;

  /// Creates an aggregate disposal error.
  LevitDisposalException(Iterable<LevitDisposalFailure> failures)
      : failures = List<LevitDisposalFailure>.unmodifiable(failures);

  /// Flattens nested owner failures and removes duplicate reports of the same
  /// resource/error pair collected during cancellation, draining and release.
  LevitDisposalException.aggregate(Iterable<LevitDisposalFailure> failures)
      : failures = List<LevitDisposalFailure>.unmodifiable(
          _flattenFailures(failures),
        );

  static List<LevitDisposalFailure> _flattenFailures(
    Iterable<LevitDisposalFailure> input,
  ) {
    final result = <LevitDisposalFailure>[];
    void add(LevitDisposalFailure failure) {
      final error = failure.error;
      if (error is LevitDisposalException) {
        for (final child in error.failures) {
          add(child);
        }
      } else if (!result.any(
        (item) =>
            identical(item.resource, failure.resource) &&
            identical(item.error, failure.error),
      )) {
        result.add(failure);
      }
    }

    for (final failure in input) {
      add(failure);
    }
    return result;
  }

  static const int _maxDescribed = 5;

  /// Names the first five failed resources with their errors.
  @override
  String toString() {
    final omitted = failures.length - _maxDescribed;
    return [
      'LevitDisposalException(${failures.length} cleanup failure'
          '${failures.length == 1 ? '' : 's'})',
      for (final failure in failures.take(_maxDescribed))
        '${failure.resource.runtimeType}: ${failure.error}',
      if (omitted > 0) '$omitted more',
    ].join('\n  ');
  }
}

/// Metadata container for a dependency registered within a [LevitScope].
///
/// This class tracks the lifecycle state, creation strategy, and persistence
/// settings for a specific registration.
///
/// {@category Scopes & DI}
class LevitDependency<S> {
  /// The resolved instance, or `null` if not yet instantiated **or** if a
  /// nullable singleton resolved to `null`.
  ///
  /// Check [isInstantiated] to distinguish an uninstantiated lazy registration
  /// from an instantiated nullable singleton whose value is `null`.
  S? instance;

  /// The synchronous builder function for lazy or factory instantiation.
  final S Function()? builder;

  /// The asynchronous builder function for async instantiation.
  final Future<S> Function()? asyncBuilder;

  /// {@template levit_scope.permanent_warning}
  /// `permanent: true` survives a *non-forced* [LevitScope.reset] only.
  /// [LevitScope.dispose] always force-clears permanent registrations so they
  /// do not leak across disposed scopes. Prefer `permanent: true` on root or
  /// long-lived scopes.
  /// {@endtemplate}
  ///
  /// Whether the registration persists across a non-forced [LevitScope.reset].
  final bool permanent;

  /// Whether the instance creation is deferred until the first lookup.
  final bool isLazy;

  /// Whether a new instance is created for every lookup.
  final bool isFactory;

  Set<Object>? _factoryStorage;
  Set<Object> get _factoryInstances => _factoryStorage ?? const {};
  Set<Future<void>>? _pendingStorage;
  Set<Future<void>> get _pendingFactories => _pendingStorage ?? const {};
  List<LevitDisposalFailure>? _initializationFailureStorage;
  List<LevitDisposalFailure> get _initializationFailures =>
      _initializationFailureStorage ?? const [];
  List<LevitDisposalFailure> get _mutableInitializationFailures =>
      _initializationFailureStorage ??= [];
  List<LevitDisposalFailure>? _releasedFactoryFailureStorage;
  List<LevitDisposalFailure> get _releasedFactoryFailures =>
      _releasedFactoryFailureStorage ?? const [];
  List<LevitDisposalFailure> get _mutableReleasedFactoryFailures =>
      _releasedFactoryFailureStorage ??= [];
  late final Set<Future<void>> _factoryReleases = {};
  late final _releasingFactoryInstances = HashSet<Object>.identity();
  LevitScope? _scope;

  // Unfinished asynchronous registrations this unfinished build has asked for.
  Set<LevitDependency>? _waitsFor;

  /// Advanced middleware hook that includes asynchronous initialization or
  /// capture cleanup in this registration's lifetime, including work adopted
  /// while an earlier operation drains.
  ///
  /// A failure while the registration is in use is reported to the current
  /// [Zone]. A failure during its teardown is reported by awaited registration
  /// disposal. Unlike [LevitScope.runInitialization],
  /// this hook does not guard against self-disposal.
  void trackInitialization(Future<void> operation) {
    late final Future<void> tracked;
    tracked = operation.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {
        // Nobody awaits an asynchronous onInit, and disposal is too late to
        // learn that a service in use never finished initializing.
        if (!_removed && !(_scope?.isClosing ?? false)) {
          Zone.current.handleUncaughtError(error, stack);
          return;
        }
        _mutableInitializationFailures.add(
          LevitDisposalFailure(
            resource: this,
            error: error,
            stackTrace: stack,
          ),
        );
      },
    ).whenComplete(() {
      _pendingStorage?.remove(tracked);
      _scope?._notifyScopeProgress();
    });
    (_pendingStorage ??= {}).add(tracked);
    _scope?._notifyScopeProgress();
  }

  Completer<void>? _removalComplete;
  bool _removed = false;
  // Teardown is over, so a result that still arrives has no owner left.
  bool _released = false;
  _LevitScopeKey? _retiringKey;
  Future<void>? _cleanupFuture;
  bool get _hasFactoryWork =>
      _factoryInstances.isNotEmpty ||
      _pendingFactories.isNotEmpty ||
      _releasedFactoryFailures.isNotEmpty;

  bool _isInstantiated;

  /// Whether the [instance] has been created and is currently active.
  bool get isInstantiated => _isInstantiated || instance != null;

  void _setInstantiated(S value) {
    instance = value;
    _isInstantiated = true;
  }

  void _clearInstantiated() {
    instance = null;
    _isInstantiated = false;
  }

  /// Whether this registration uses an asynchronous builder.
  bool get isAsync => asyncBuilder != null;

  /// Creates metadata for a dependency registration.
  LevitDependency({
    this.instance,
    this.builder,
    this.asyncBuilder,
    this.permanent = false,
    this.isLazy = false,
    this.isFactory = false,
  }) : _isInstantiated = instance != null;
}

/// Typed key for dependency registrations.
///
/// This avoids relying on `Type.toString()` (or `S.toString()`) for identity,
/// which can change under obfuscation/minification. String representations are
/// kept for debugging/middleware only.
class _LevitScopeKey {
  static final Map<Type, String> _debugTypeCache = {};

  final Type type;
  final Object? tag;

  const _LevitScopeKey(this.type, this.tag);

  static _LevitScopeKey of<S>({Object? tag}) => _LevitScopeKey(S, tag);

  String get typeName => _debugTypeCache[type] ??= type.toString();

  String get debugString {
    final typeString = typeName;
    if (tag == null) return typeString;
    // Preserve historical format: Type_tag
    return '${typeString}_$tag';
  }

  @override
  bool operator ==(Object other) =>
      other is _LevitScopeKey && other.type == type && other.tag == tag;

  @override
  int get hashCode => tag == null ? type.hashCode : Object.hash(type, tag);
}

/// A hierarchical dependency injection container.
///
/// [LevitScope] manages the lifecycle of dependencies, supports hierarchical
/// scoping, and allows for deterministic cleanup.
///
/// ## Resolution Rules
/// 1.  **Local Check**: Searches the current scope's registry first.
/// 2.  **Parent Delegation**: If not found locally, recursively searches parent scopes.
/// 3.  **Isolation**: Dependencies registered in a child scope are not visible to parents.
///
/// ## Lifecycle
/// When a scope is disposed via `await scope.dispose()`:
/// * Owned child scopes are disposed first in reverse creation order (LIFO).
/// * All locally owned dependencies — including [LevitScopeDisposable]
///   ([LevitScopeDisposable.onClose]), [LevitDisposable]
///   ([LevitDisposable.dispose]), and disposable factory results — are
///   cancelled, drained, and closed in reverse registration order, including
///   `permanent: true` registrations. A dependency that another registration
///   looked up while it was being built or initialized closes after that
///   registration, whichever of the two was registered first.
/// * Multiple cleanup errors are collected and rethrown together as a
///   [LevitDisposalException].
/// * Teardown waits for work that is still running, by default for up to 30
///   seconds per step. Change that with [drainTimeout].
/// * The scope becomes unusable and should be discarded.
///
/// ```dart
/// final root = LevitScope.root('app');
/// root.put(() => DatabaseService());
///
/// final feature = root.createScope('feature');
/// feature.lazyPut(() => FeatureRepo(feature.find<DatabaseService>()));
///
/// await root.dispose(); // closes feature first, then DatabaseService
/// ```
///
/// {@category Scopes & DI}
class LevitScope implements LevitDisposable, LevitExecutionBoundary {
  /// Internal counter for unique scope IDs.
  static int _nextId = 0;

  /// The unique identifier for this scope.
  final int id;

  /// A descriptive name for debugging.
  final String name;

  /// The parent scope, or `null` if this is the root scope.
  final LevitScope? _parentScope;

  /// The local registry of dependencies (Key -> Metadata).
  final Map<_LevitScopeKey, LevitDependency> _registry = {};

  // Untagged bindings and resolved singleton aliases share the canonical
  // metadata. A second map of instances would duplicate every eager binding.
  final Map<Type, LevitDependency> _typeRegistry = {};

  /// Non-owning local aliases (alias key -> canonical local key).
  Map<_LevitScopeKey, _LevitScopeKey>? _aliasStorage;
  Map<_LevitScopeKey, _LevitScopeKey> get _aliases => _aliasStorage ?? const {};

  /// Reverse alias index used to invalidate aliases with their canonical key.
  Map<_LevitScopeKey, Set<_LevitScopeKey>>? _aliasesByCanonical;

  Map<_LevitScopeKey, LevitDependency>? _retiringStorage;

  // Local keys each registration looked up while it was being constructed.
  // Consumers are registrations, or instances that build themselves later.
  Map<Object, Set<_LevitScopeKey>>? _usesByConsumer;

  static const Object _notFound = Object();

  Future<void>? _disposeFuture;
  Completer<void>? _disposedCompleter;
  Set<LevitScope>? _ownedChildrenStorage;
  Set<LevitScope> get _ownedChildren => _ownedChildrenStorage ?? const {};
  Map<Object, int>? _opaqueTagIds;
  List<LevitDisposalFailure>? _cancellationFailures;
  bool _isClosing = false;
  bool _isDisposed = false;
  Duration? _drainTimeout;
  bool _hasDrainTimeout = false;
  static Duration? _defaultDrainTimeout = const Duration(seconds: 30);

  /// The [drainTimeout] of scopes that neither set nor inherit one (defaults to
  /// 30 seconds).
  ///
  /// Applies to the whole isolate, including scopes that already exist. Set
  /// `null` to wait for as long as the work takes. This default always counts
  /// real time, also in tests with a fake clock. Set [drainTimeout] on a scope
  /// to test the limit with one.
  ///
  /// Throws an [ArgumentError] when set to a negative duration.
  static Duration? get defaultDrainTimeout => _defaultDrainTimeout;

  static set defaultDrainTimeout(Duration? value) {
    _defaultDrainTimeout = _checkDrainTimeout(value);
  }

  /// How long teardown waits for each unfinished step, or `null` to wait for as
  /// long as the work takes.
  ///
  /// Inherited from the nearest ancestor that sets it, including one that sets
  /// `null`. Without any, [defaultDrainTimeout] applies. A step is one
  /// resource's drain or close, or the initialization still pending in this
  /// scope. Without a limit, work that never settles, such as a request without
  /// a timeout, keeps [dispose], [reset] and [delete] waiting forever.
  ///
  /// When a step exceeds the limit, teardown records a [TimeoutException] in
  /// the resulting [LevitDisposalException] and continues with the remaining
  /// resources. The abandoned work is not stopped: it may still run and use
  /// resources that have since closed. A service that an abandoned builder
  /// produces later is closed instead of being returned. Raise the limit for a
  /// scope whose cleanup legitimately takes longer, such as one that finishes
  /// an upload.
  ///
  /// Throws an [ArgumentError] when set to a negative duration.
  Duration? get drainTimeout {
    if (_hasDrainTimeout) return _drainTimeout;
    final parent = _parentScope;
    return parent == null ? _defaultDrainTimeout : parent.drainTimeout;
  }

  bool get _usesDefaultDrainTimeout =>
      !_hasDrainTimeout && (_parentScope?._usesDefaultDrainTimeout ?? true);

  set drainTimeout(Duration? value) {
    _drainTimeout = _checkDrainTimeout(value);
    _hasDrainTimeout = true;
  }

  static Duration? _checkDrainTimeout(Duration? value) {
    if (value != null && value.isNegative) {
      throw ArgumentError.value(value, 'drainTimeout', 'Must not be negative');
    }
    return value;
  }

  Future<void> _bounded(Future<void> work, Object resource) {
    final limit = drainTimeout;
    if (limit == null) return work;
    // Synchronous, so that the limit does not delay completed teardown.
    final result = Completer<void>.sync();
    // Nobody asked for the default limit, so it must not show up under a fake
    // clock: a widget test fails if a timer is still pending when it ends.
    final zone = _usesDefaultDrainTimeout ? Zone.root : Zone.current;
    Timer? timer;
    var turns = _turnsBeforeTimer;
    void expire() {
      if (result.isCompleted) return;
      result.completeError(
        TimeoutException(
          'LevitScope($name): ${resource.runtimeType} did not finish '
          'during teardown',
          limit,
        ),
        StackTrace.empty,
      );
    }

    // A timer costs more than closing most resources, and they need only a few
    // microtasks to close. Start it for work that is really waiting.
    void watch() {
      if (result.isCompleted) return;
      if (turns-- > 0) {
        zone.scheduleMicrotask(watch);
      } else {
        timer = zone.run(() => Timer(limit, expire));
      }
    }

    work.then<void>((_) {
      timer?.cancel();
      if (!result.isCompleted) result.complete();
    }, onError: (Object error, StackTrace stackTrace) {
      timer?.cancel();
      if (!result.isCompleted) result.completeError(error, stackTrace);
    });
    watch();
    return result.future;
  }

  static const int _turnsBeforeTimer = 8;

  /// Whether terminal scope disposal has started.
  bool get isClosing => _isClosing;

  /// Whether terminal scope disposal has completed.
  bool get isDisposed => _isDisposed;

  /// Completes when terminal disposal finishes, including failed cleanup.
  /// Await [dispose] to receive aggregated cleanup errors.
  Future<void> get disposed {
    final completed = _disposedCompleter ??= Completer<void>();
    if (_isDisposed && !completed.isCompleted) completed.complete();
    return completed.future;
  }

  /// Creates a new [LevitScope].
  LevitScope._(this.name, {LevitScope? parentScope})
      : id = _nextId++,
        _parentScope = parentScope {
    _notifyScopeCreate();
  }

  /// Creates a new root [LevitScope].
  ///
  /// The root scope has no parent and typically lives for the duration of the app.
  ///
  /// [name] defaults to `'root'` if not provided.
  factory LevitScope.root([String? name]) => LevitScope._(name ?? 'root');

  /// {@template levit_scope.put}
  /// Immediately instantiates and registers a dependency of type [S].
  ///
  /// The [builder] runs synchronously. Optional [tag] differentiates multiple
  /// registrations of the same type using `==` and `hashCode`. Nullable
  /// singletons resolving to `null` are cached as instantiated
  /// (`isInstantiated == true`) and do not re-run [builder].
  ///
  /// If [LevitScopeDisposable.onInit] or
  /// [LevitScopeDisposable.didAttachToScope] throws, the registration is
  /// removed with all its aliases before cleanup. The hook error propagates
  /// synchronously. Alias deletion observer errors surface on [LevitScope.dispose].
  ///
  /// Throws a [StateError] if:
  /// - this scope is closing or disposed (including during [builder]),
  /// - any registration or alias already exists for `(S, tag)` (await [delete]
  ///   first), or
  /// - `(S, tag)` is registered or retired reentrantly while [builder] runs.
  ///
  /// {@macro levit_scope.permanent_warning}
  ///
  /// Returns the created instance.
  /// {@endtemplate}
  ///
  /// ```dart
  /// scope.put(() => AuthService());
  /// ```
  S put<S>(S Function() builder, {Object? tag, bool permanent = false}) {
    _ensureUsable();
    final key = _getKey<S>(tag);
    final keyString = key.debugString;
    final existing = _registry[key];
    if ((_retiringStorage?.containsKey(key) ?? false) ||
        (existing != null && existing.isFactory && existing._hasFactoryWork)) {
      throw StateError('Await delete<$S> before replacing "$keyString".');
    }

    if (existing != null || (_aliasStorage?.containsKey(key) ?? false)) {
      throw StateError(
        'LevitScope($name): "$keyString" is already registered. '
        'Await delete<$S>(tag: ${tag == null ? 'null' : "'$tag'"}, force: true) '
        'before registering a replacement.',
      );
    }

    final info = LevitDependency<S>(permanent: permanent);

    // Instance creation happens before registration so middleware sees final metadata.
    final created = _createInstance<S>(builder, keyString, info);

    if (_isClosing ||
        _isDisposed ||
        (_retiringStorage?.containsKey(key) ?? false) ||
        _registry.containsKey(key) ||
        (_aliasStorage?.containsKey(key) ?? false)) {
      if (created != null) {
        _cleanupAbortedInstance(created);
      }
      if (_isClosing || _isDisposed) {
        throw StateError('LevitScope($name) was disposed during put<$S>().');
      }
      throw StateError(
        'LevitScope($name): "$keyString" was registered or retired during put<$S>().',
      );
    }

    info._setInstantiated(created);

    try {
      _registerBinding(key, keyString, info, 'put', tag: tag);
    } catch (_) {
      info._clearInstantiated();
      _removeCanonicalBinding(key, retiring: false);
      if (created != null) _cleanupAbortedInstance(created);
      rethrow;
    }
    if (_activeConstructions > 0) _recordUse(key);

    _initializeSingleton(created, key, keyString, info);

    return info.instance as S;
  }

  /// {@template levit_scope.lazy_put}
  /// Registers a singleton dependency of type [S] to be lazily instantiated on
  /// first [find] (or [findAsync]).
  ///
  /// Builders and setup hooks run with this scope active across awaits.
  ///
  /// - [tag]: Optional key qualifier compared by `==`/`hashCode`.
  ///
  /// Caches a singleton on first lookup (including `null` for nullable `S`).
  /// If [LevitScopeDisposable.onInit] or
  /// [LevitScopeDisposable.didAttachToScope] throws during lazy instantiation,
  /// the aborted instance is cleaned up and `isInstantiated` is cleared while
  /// keeping the lazy registration and its aliases intact. Even if a hook
  /// resolved the instance, the next lookup builds a fresh one.
  ///
  /// Duplicate key handling:
  /// - When an existing registration is already instantiated, silently no-ops.
  /// - When an existing uninstantiated, non-permanent registration has no
  ///   pending work, replaces it in place (emitting
  ///   [LevitScopeMiddleware.onDependencyDelete] with `source: 'replace'`).
  /// - Throws [StateError] if the scope is closing/disposed, the key is an
  ///   alias, retiring, has active factory work/init failures or pending async
  ///   init, or is an uninstantiated `permanent: true` registration.
  ///
  /// {@macro levit_scope.permanent_warning}
  /// {@endtemplate}
  void lazyPut<S>(
    S Function() builder, {
    Object? tag,
    bool permanent = false,
  }) =>
      _registerLazy<S>(builder,
          tag: tag, permanent: permanent, isFactory: false);

  /// {@template levit_scope.put_factory}
  /// Registers a factory dependency of type [S] that invokes [builder] on
  /// every [find] (or [findAsync]) call.
  ///
  /// Builders and setup hooks run with this scope active across awaits.
  /// Disposable results belong to this registering scope (even when resolved
  /// through a child) and close in reverse creation order on removal.
  ///
  /// If a synchronous [LevitScopeDisposable.onInit] or
  /// [LevitScopeDisposable.didAttachToScope] or resolution middleware throws,
  /// only a newly admitted result is rolled back. Cancellation, drain, and
  /// disposal of the aborted instance start immediately while the lookup
  /// reports the original error. [LevitScope.waitForInitialization] waits for
  /// cleanup, and awaited registration removal reports any cleanup failures.
  /// During rollback, drain and close callbacks cannot remove their own
  /// registration, dispose its scope, or wait for that scope's initialization
  /// (throwing [StateError]).
  ///
  /// Throws [StateError] if the scope is closing/disposed, the key is an alias,
  /// has aliases, is retiring, is already instantiated, has active factory work
  /// or init failures, has pending async init, or is `permanent: true`.
  ///
  /// {@macro levit_scope.permanent_warning}
  /// {@endtemplate}
  void putFactory<S>(
    S Function() builder, {
    Object? tag,
    bool permanent = false,
  }) =>
      _registerLazy<S>(builder,
          tag: tag, permanent: permanent, isFactory: true);

  void _registerLazy<S>(
    S Function() builder, {
    Object? tag,
    bool permanent = false,
    required bool isFactory,
  }) {
    final info = LevitDependency<S>(
      builder: builder,
      permanent: permanent,
      isLazy: true,
      isFactory: isFactory,
    );

    _registerLazyBinding(
      info,
      tag,
      isFactory ? 'putFactory' : 'lazyPut',
    );
  }

  void _registerLazyBinding<S>(
      LevitDependency<S> info, Object? tag, String source) {
    final isFactory = info.isFactory;
    _ensureUsable();
    final key = _getKey<S>(tag);
    final keyString = key.debugString;
    final existing = _registry[key];
    if ((_retiringStorage?.containsKey(key) ?? false) ||
        (existing != null &&
            (existing._hasFactoryWork ||
                existing._initializationFailures.isNotEmpty)) ||
        (_pendingInit?.containsKey(key) ?? false) ||
        (isFactory && existing?.isInstantiated == true)) {
      throw StateError('Await delete<$S> before replacing "$keyString".');
    }

    if (_aliasStorage?.containsKey(key) ?? false) {
      throw StateError(
        'LevitScope($name): "$keyString" is already registered as an alias.',
      );
    }
    if (isFactory && (_aliasesByCanonical?[key]?.isNotEmpty ?? false)) {
      throw StateError(
        'LevitScope($name): Cannot replace aliased registration "$keyString" '
        'with a factory. Delete its aliases or await delete<$S> first.',
      );
    }
    if (!isFactory && existing != null && existing.isInstantiated) {
      return;
    }
    if (existing != null && existing.permanent) {
      throw StateError(
        'LevitScope($name): "$keyString" is permanent. '
        'Await delete<$S>(tag: ${tag == null ? 'null' : "'$tag'"}, force: true) '
        'before registering a replacement.',
      );
    }
    if (existing != null) {
      final failures = _notifyDelete(keyString, existing, 'replace');
      if (failures != null) throw LevitDisposalException.aggregate(failures);
    }

    _registerBinding(key, keyString, info, source, tag: tag);
  }

  /// {@template levit_scope.lazy_put_async}
  /// Registers an asynchronous singleton dependency of type [S] to be lazily
  /// instantiated on first [findAsync].
  ///
  /// Concurrent [findAsync] calls for an uninstantiated singleton share the
  /// same in-flight [Future]. Once instantiated, the singleton (including
  /// `null` for nullable `S`) is cached and may also be retrieved via
  /// synchronous [find] or [findOrNull]. If the scope is disposed or the key
  /// is removed while [builder] is in flight, [findAsync] throws [StateError].
  /// If initialization throws, the aborted instance is cleaned up while
  /// keeping the lazy registration and aliases intact for retry. Cached
  /// references to the rejected instance are cleared before retry.
  ///
  /// Builders and setup hooks run with this scope active across awaits.
  ///
  /// - [tag]: Optional key qualifier compared by `==`/`hashCode`.
  ///
  /// Follows the same duplicate-key and [StateError] rules as [lazyPut].
  ///
  /// {@macro levit_scope.permanent_warning}
  ///
  /// Returns a convenience trigger function equivalent to
  /// `() => findAsync<S>(tag: tag)`.
  /// {@endtemplate}
  Future<S> Function() lazyPutAsync<S>(
    Future<S> Function() builder, {
    Object? tag,
    bool permanent = false,
  }) =>
      _registerLazyAsync<S>(
        builder,
        tag: tag,
        permanent: permanent,
        isFactory: false,
      );

  /// {@template levit_scope.put_factory_async}
  /// Registers an asynchronous factory dependency of type [S] that invokes
  /// [builder] for every [findAsync] call.
  ///
  /// Builders and setup hooks run with this scope active across awaits. This
  /// scope owns disposable results and awaits pending creation on teardown. A
  /// synchronous initialization, attachment or resolution hook failure rejects the lookup
  /// without waiting for rollback; cleanup follows [LevitScope.putFactory].
  ///
  /// Follows the same duplicate-key and [StateError] rules as [putFactory].
  ///
  /// {@macro levit_scope.permanent_warning}
  ///
  /// Returns a convenience trigger function equivalent to
  /// `() => findAsync<S>(tag: tag)`.
  /// {@endtemplate}
  Future<S> Function() putFactoryAsync<S>(
    Future<S> Function() builder, {
    Object? tag,
    bool permanent = false,
  }) =>
      _registerLazyAsync<S>(
        builder,
        tag: tag,
        permanent: permanent,
        isFactory: true,
      );

  Future<S> Function() _registerLazyAsync<S>(
    Future<S> Function() builder, {
    Object? tag,
    bool permanent = false,
    required bool isFactory,
  }) {
    final info = LevitDependency<S>(
      asyncBuilder: builder,
      permanent: permanent,
      isLazy: true,
      isFactory: isFactory,
    );

    _registerLazyBinding(
      info,
      tag,
      isFactory ? 'putFactoryAsync' : 'lazyPutAsync',
    );

    return () => findAsync<S>(tag: tag);
  }

  /// {@template levit_scope.alias}
  /// Binds [Alias] (qualified by [tag]) to an existing local singleton
  /// registration of [Concrete] (qualified by [sourceTag]).
  ///
  /// The alias is non-owning: resolving it returns the canonical instance,
  /// deleting it does not dispose that instance, and disposing the canonical
  /// registration removes all of its aliases before disposing it once. If the
  /// canonical registration is an uninstantiated [lazyPutAsync], resolve the
  /// alias via [findAsync] until instantiated.
  ///
  /// Throws [StateError] if this scope is closing/disposed, `(Concrete, sourceTag)`
  /// is not registered locally, targets a factory registration, or
  /// `(Alias, tag)` is already registered. Throws [ArgumentError] if the alias
  /// and canonical keys are identical.
  /// {@endtemplate}
  void alias<Alias, Concrete extends Alias>({
    Object? sourceTag,
    Object? tag,
  }) {
    _ensureUsable();

    final aliasKey = _getKey<Alias>(tag);
    final canonicalKey = _getKey<Concrete>(sourceTag);
    final canonical = _registry[canonicalKey];

    if (canonical == null) {
      throw StateError(
        'LevitScope($name): Cannot bind alias "${aliasKey.debugString}" '
        'because local source "${canonicalKey.debugString}" is not registered.',
      );
    }
    if (canonical.isFactory) {
      throw StateError(
        'LevitScope($name): Factory registration '
        '"${canonicalKey.debugString}" cannot be aliased.',
      );
    }
    if (aliasKey == canonicalKey) {
      throw ArgumentError(
        'Alias and canonical registration must use different keys.',
      );
    }
    if (_registry.containsKey(aliasKey) || _aliases.containsKey(aliasKey)) {
      throw StateError(
        'LevitScope($name): Alias key "${aliasKey.debugString}" is already '
        'registered.',
      );
    }

    (_aliasStorage ??= {})[aliasKey] = canonicalKey;
    ((_aliasesByCanonical ??= {})[canonicalKey] ??= <_LevitScopeKey>{}).add(
      aliasKey,
    );
    _invalidateLookupCaches(aliasKey);
    _notifyRegister(aliasKey.debugString, canonical, 'alias');
  }

  void _registerBinding<S>(
    _LevitScopeKey key,
    String keyString,
    LevitDependency<S> info,
    String source, {
    Object? tag,
  }) {
    _registry[key] = info;

    // Tag-less bindings are mirrored in type registries for O(1) lookups.
    if (tag == null) {
      _typeRegistry[S] = info;
    }

    _notifyRegister(keyString, info, source);
  }

  @pragma('vm:prefer-inline')
  Object? _lookupSync<S>(Object? tag) {
    if (tag == null) {
      for (LevitScope? scope = this;
          scope != null;
          scope = scope._parentScope) {
        scope._ensureUsable();
        // Aliases always target a local registration. Empty scopes still
        // participate in the lifetime check, but need no map lookups.
        if (scope._registry.isEmpty) continue;
        final info = scope._typeRegistry[S];
        if (info != null) {
          if (_activeConstructions > 0) {
            final key = _LevitScopeKey.of<S>();
            scope._recordUse(scope._aliasStorage?[key] ?? key);
          }
          if (info.isInstantiated && !info.isFactory) {
            return info.instance;
          }
          return scope._findLocal<S>(
            info as LevitDependency<S>,
            _LevitScopeKey.of<S>(),
          );
        }

        final aliases = scope._aliasStorage;
        if (aliases != null && aliases.isNotEmpty) {
          final aliasKey = _LevitScopeKey.of<S>();
          final canonicalKey = aliases[aliasKey];
          if (canonicalKey != null) {
            if (_activeConstructions > 0) scope._recordUse(canonicalKey);
            final result = scope._findAliasLocal<S>(
              aliasKey: aliasKey,
              canonicalKey: canonicalKey,
            );
            // Observers can synchronously delete or rebind this alias. Only
            // cache the exact binding that survived the resolution callback.
            if (result != null && identical(aliases[aliasKey], canonicalKey)) {
              scope._typeRegistry[S] = scope._registry[canonicalKey]!;
            }
            return result;
          }
        }
      }
      return _notFound;
    }

    // Tagged lookups use composite key registries and defer debugString until needed.
    final key = _getKey<S>(tag);
    for (LevitScope? scope = this; scope != null; scope = scope._parentScope) {
      scope._ensureUsable();
      if (scope._registry.isEmpty) continue;
      final info = scope._registry[key];
      if (info != null) {
        if (_activeConstructions > 0) scope._recordUse(key);
        if (info.isInstantiated && !info.isFactory) {
          return info.instance;
        }
        return scope._findLocal<S>(
          info as LevitDependency<S>,
          key,
        );
      }

      final aliases = scope._aliasStorage;
      if (aliases != null && aliases.isNotEmpty) {
        final canonicalKey = aliases[key];
        if (canonicalKey != null) {
          if (_activeConstructions > 0) scope._recordUse(canonicalKey);
          return scope._findAliasLocal<S>(
            aliasKey: key,
            canonicalKey: canonicalKey,
          );
        }
      }
    }
    return _notFound;
  }

  /// {@template levit_scope.find}
  /// Finds and returns a registered instance of type [S] (qualified by [tag]).
  ///
  /// Walks this scope first, then ancestor scopes iteratively, instantiating
  /// lazy registrations on first lookup.
  ///
  /// Throws an [Exception] if `(S, tag)` is not registered in this scope or any
  /// ancestor. Throws a [StateError] if this scope or any walked ancestor is
  /// closing/disposed, if the matched registration (or aliased canonical
  /// registration) is an uninstantiated [lazyPutAsync] registration, or if
  /// constructing the match requires the match itself (circular dependency).
  /// {@endtemplate}
  S find<S>({Object? tag}) {
    final result = _lookupSync<S>(tag);
    if (!identical(result, _notFound)) return result as S;
    throw Exception(
      tag == null
          ? 'LevitScope($name): Type "$S" is not registered.\n'
              'Not found in scope or any parent.'
          : 'LevitScope($name): Type "$S" with tag "$tag" is not registered.\n'
              'Not found in scope or any parent.',
    );
  }

  /// {@template levit_scope.find_or_null}
  /// Finds and returns a registered instance of type [S] (qualified by [tag]),
  /// or `null` if not registered.
  ///
  /// Returns `null` **only** when `(S, tag)` is missing; builder errors, init
  /// errors, and [StateError]s (closing/disposed scope or ancestor, or an
  /// uninstantiated [lazyPutAsync] registration) still propagate.
  /// {@endtemplate}
  S? findOrNull<S>({Object? tag}) {
    final result = _lookupSync<S>(tag);
    return identical(result, _notFound) ? null : result as S?;
  }

  Future<Object?> _lookupAsync<S>(Object? tag) async {
    final key = _getKey<S>(tag);
    for (LevitScope? scope = this; scope != null; scope = scope._parentScope) {
      scope._ensureUsable();
      if (scope._registry.isEmpty) continue;
      final info = scope._registry[key];
      if (info != null) {
        if (_activeConstructions > 0) scope._recordUse(key);
        if (info.isInstantiated && !info.isFactory) {
          return info.instance;
        }
        return scope._findLocalAsync<S>(
          info as LevitDependency<S>,
          key,
        );
      }

      final aliases = scope._aliasStorage;
      if (aliases != null && aliases.isNotEmpty) {
        final canonicalKey = aliases[key];
        if (canonicalKey != null) {
          if (_activeConstructions > 0) scope._recordUse(canonicalKey);
          return scope._findAliasLocalAsync<S>(
            aliasKey: key,
            canonicalKey: canonicalKey,
          );
        }
      }
    }
    return _notFound;
  }

  /// {@template levit_scope.find_async}
  /// Asynchronously finds and returns a registered instance of type [S]
  /// (qualified by [tag]), walking this scope and ancestors.
  ///
  /// Works for both asynchronous ([lazyPutAsync]) and synchronous ([put],
  /// [lazyPut], sync factories, aliases) registrations, deduplicating
  /// concurrent async singleton initializations.
  ///
  /// Throws an [Exception] if `(S, tag)` is not registered. Throws a
  /// [StateError] if this scope or any walked ancestor is closing/disposed, or
  /// if the scope is disposed or the key is removed while initialization is in
  /// flight.
  ///
  /// Also throws a [StateError] on a circular dependency: when an unfinished
  /// builder looks up a registration whose own unfinished builder has already
  /// asked for it, directly or through others. Such builders would otherwise
  /// wait for each other forever. This applies even if the caller does not
  /// await the result.
  /// {@endtemplate}
  Future<S> findAsync<S>({Object? tag}) async {
    final result = await _lookupAsync<S>(tag);
    if (!identical(result, _notFound)) return result as S;
    throw Exception(
      'LevitScope($name): Type "$S"${tag != null ? ' with tag "$tag"' : ''} is not registered.\n'
      'Not found in scope or any parent.',
    );
  }

  /// {@template levit_scope.find_or_null_async}
  /// Asynchronously finds an instance of type [S] (qualified by [tag]), or
  /// returns `null` if not registered.
  ///
  /// Supports both async and sync registrations and deduplicates concurrent
  /// async singleton builds. Returns `null` **only** when `(S, tag)` is
  /// missing; builder, init, and [StateError] failures still propagate.
  /// {@endtemplate}
  Future<S?> findOrNullAsync<S>({Object? tag}) async {
    final result = await _lookupAsync<S>(tag);
    return identical(result, _notFound) ? null : result as S?;
  }

  // In-flight async singleton initializations keyed by dependency key.
  Map<_LevitScopeKey, Future<dynamic>>? _pendingInit;
  Set<Future<void>>? _pendingInitializationStorage;
  Set<Future<void>> get _pendingInitializations =>
      _pendingInitializationStorage ?? const {};

  /// Waits for currently tracked initialization, including work added while
  /// waiting, without rethrowing initialization errors.
  ///
  /// Ongoing services are not stopped. Await [dispose] to observe cleanup
  /// failures. Calling this on a scope from inside its own active
  /// initialization or failed factory rollback returns a future that fails with
  /// [StateError] because the caller is part of the work being awaited.
  Future<void> waitForInitialization() async {
    _assertOutsideInitialization();
    while (true) {
      final pending = <Future<void>>[
        ..._pendingInitializations,
        for (final info in {..._registry.values, ...?_retiringStorage?.values})
          ...info._pendingFactories,
      ];
      if (pending.isEmpty) return;
      await Future.wait(pending);
    }
  }

  /// Takes an immutable metadata snapshot. Dependency values and raw tags are
  /// excluded; tagged registrations expose only an opaque tag identifier.
  LevitScopeDescription describe() {
    final ancestors = _parentScope == null
        ? const <LevitScopeIdentity>[]
        : <LevitScopeIdentity>[];
    for (var parent = _parentScope;
        parent != null;
        parent = parent._parentScope) {
      ancestors.add(LevitScopeIdentity(parent.id, parent.name));
    }
    String keyId(_LevitScopeKey key) {
      final tag = key.tag;
      if (tag == null) return '${key.typeName}#default';
      final ids = _opaqueTagIds ??= <Object, int>{};
      final opaqueId = ids.putIfAbsent(tag, () => ids.length + 1);
      return '${key.typeName}#tag$opaqueId';
    }

    final retiring = _retiringStorage;
    // Active and retiring bindings are disjoint. Capture entries before
    // opaque tag lookup can call application hashCode or equality.
    final registrations = retiring == null || retiring.isEmpty
        ? _registry.entries.toList(growable: false)
        : [..._registry.entries, ...retiring.entries];
    return LevitScopeDescription(
      id: id,
      name: name,
      isClosing: isClosing,
      isDisposed: isDisposed,
      ancestry: ancestors,
      ownedChildren: _ownedChildren.isEmpty
          ? const []
          : _ownedChildren.map(
              (child) => LevitScopeIdentity(child.id, child.name),
            ),
      pendingInitializations: _pendingInitializations.length,
      registrations: registrations.isEmpty && _aliases.isEmpty
          ? const []
          : [
              for (final entry in registrations)
                LevitRegistrationDescription(
                  key: keyId(entry.key),
                  type: entry.key.typeName,
                  isFactory: entry.value.isFactory,
                  isAsync: entry.value.isAsync,
                  isLazy: entry.value.isLazy,
                  permanent: entry.value.permanent,
                  isInstantiated: entry.value.isInstantiated,
                  isClosing: isClosing || entry.value._removed,
                  pendingInitializations: entry.value._pendingFactories.length,
                  ownedInstances: entry.value._factoryInstances.length +
                      (entry.value.isInstantiated ? 1 : 0),
                ),
              for (final alias in _aliases.entries)
                LevitRegistrationDescription(
                  key: keyId(alias.key),
                  type: alias.key.typeName,
                  aliasOf: keyId(alias.value),
                ),
            ],
    );
  }

  /// Registers initialization performed outside a DI builder (for example a
  /// widget scope factory). Its completion is included in scope disposal.
  ///
  /// The caller remains responsible for observing the operation's error.
  /// Prefer [runInitialization] for work that has not started: it also guards
  /// against initialization attempting to await its own scope's disposal.
  /// Throws a [StateError] if this scope is closing or disposed.
  Future<T> trackInitialization<T>(Future<T> operation) {
    _ensureUsable();
    late final Future<void> settled;
    settled = operation
        .then<void>((_) {}, onError: (Object _, StackTrace __) {})
        .whenComplete(() {
      _pendingInitializationStorage?.remove(settled);
      _notifyScopeProgress();
    });
    (_pendingInitializationStorage ??= {}).add(settled);
    _notifyScopeProgress();
    return operation;
  }

  /// Admits initialization before invoking [initialize], including synchronous
  /// reentrant replacement. Its scope cannot be disposed from that execution
  /// until the returned operation settles. Cancellation may still be requested.
  ///
  /// Throws a [StateError] if this scope is closing or disposed.
  FutureOr<T> runInitialization<T>(FutureOr<T> Function() initialize) {
    _ensureUsable();
    final completed = Completer<void>();
    unawaited(trackInitialization(completed.future));
    try {
      final result = _guardInitialization(initialize);
      if (result is Future<T>) return result.whenComplete(completed.complete);
      completed.complete();
      return result;
    } catch (_) {
      completed.complete();
      rethrow;
    }
  }

  static final Object _initializationZone = Object();

  // Lookups only inspect the zone while something is being constructed.
  static int _activeConstructions = 0;

  static _ScopeInitialization? get _currentInitialization =>
      Zone.current[_initializationZone] as _ScopeInitialization?;

  // Remembers that the innermost running construction in this scope uses [key].
  void _recordUse(_LevitScopeKey key) {
    for (var execution = _currentInitialization;
        execution != null;
        execution = execution.parent) {
      final consumer = execution.consumer;
      if (!execution.active || consumer == null) continue;
      // Child scopes always close before their parents.
      if (!identical(execution.scope, this)) return;
      ((_usesByConsumer ??= Map.identity())[consumer] ??= {}).add(key);
      return;
    }
  }

  // Reverse registration order, except that a registration never closes before
  // one that is known to have used it.
  // Both callers already took a snapshot before running cleanup callbacks.
  List<LevitDependency> _closingOrder(List<LevitDependency> selected) {
    if (selected.length < 2) return selected;
    final uses = _usesByConsumer;
    if (uses == null || uses.isEmpty) {
      return selected.reversed.toList(growable: false);
    }

    final byKey = {for (final info in selected) info._retiringKey: info};
    final consumers = Map<LevitDependency, List<LevitDependency>>.identity();
    for (final info in selected.reversed) {
      for (final key in {...?uses[info], ...?uses[info.instance]}) {
        final used = byKey[key];
        if (used != null) (consumers[used] ??= []).add(info);
      }
    }

    final order = LinkedHashSet<LevitDependency>.identity();
    final visiting = HashSet<LevitDependency>.identity();
    void add(LevitDependency info) {
      // Mutual lookups after construction have no safe order; keep this one.
      if (!visiting.add(info)) return;
      consumers[info]?.forEach(add);
      order.add(info);
    }

    selected.reversed.forEach(add);
    return order.toList(growable: false);
  }

  // Recursive factories may be intentional, but never without an end.
  static const int _maxFactoryNesting = 100;

  // Rejects a construction that is already running further up this call chain.
  void _assertNotConstructing(LevitDependency info, String key) {
    if (_activeConstructions == 0) return;
    final path = <String>[key];
    var nesting = 0;
    for (var execution = _currentInitialization;
        execution != null;
        execution = execution.parent) {
      if (!execution.active || execution.key == null) continue;
      path.add(execution.key!);
      if (!identical(execution.registration, info)) continue;
      if (info.isFactory && ++nesting < _maxFactoryNesting) continue;
      throw StateError(
        'LevitScope($name): Circular dependency detected: '
        '${path.reversed.take(12).join(' -> ')}.',
      );
    }
  }

  // Builders started by independent lookups share no call chain, but can still
  // wait for each other. Follow what every unfinished builder has asked for.
  void _recordWait(LevitDependency target, String key) {
    if (_activeConstructions == 0) return;
    for (var execution = _currentInitialization;
        execution != null;
        execution = execution.parent) {
      final caller = execution.registration;
      // Each factory call builds independently. Charge its waits to the
      // nearest shared singleton so unrelated calls never share wait edges.
      if (!execution.active || caller == null || caller.isFactory) continue;
      final pending = [target];
      final visited = HashSet<LevitDependency>.identity();
      while (pending.isNotEmpty) {
        final next = pending.removeLast();
        if (identical(next, caller)) {
          throw StateError(
            'LevitScope($name): Circular dependency detected between '
            '"${execution.key}" and "$key".',
          );
        }
        if (visited.add(next)) pending.addAll(next._waitsFor ?? const {});
      }
      (caller._waitsFor ??= HashSet.identity()).add(target);
      return;
    }
  }

  R _guardInitialization<R>(
    R Function() initialize, {
    LevitDependency? registration,
    String? key,
    Object? consumer,
    bool isRollback = false,
  }) {
    final execution = _ScopeInitialization(
      this,
      registration,
      _currentInitialization,
      isRollback,
      key: key,
      consumer: consumer ?? (isRollback ? null : registration),
    );
    _activeConstructions++;
    void finish() {
      execution.active = false;
      _activeConstructions--;
    }

    try {
      R guarded() => runZoned(
            initialize,
            zoneValues: {_initializationZone: execution},
          );
      // Always resolve ambient dependencies from the registration owner.
      // A synchronous widget bridge alone does not survive an await.
      final R result;
      if (registration == null) {
        result = guarded();
      } else if (!identical(Zone.current[LsSpi._zoneScopeKey], this)) {
        // Like [run], in the same zone as the record of this construction.
        result = runZoned(
          initialize,
          zoneValues: {
            LsSpi._zoneScopeKey: this,
            _initializationZone: execution,
          },
          zoneSpecification: _staticScopeZoneSpec,
        );
      } else {
        result = identical(Ls.currentScope, this) ? guarded() : run(guarded);
      }
      if (result is Future) {
        unawaited(
          result.then<void>(
            (_) => finish(),
            onError: (Object _, StackTrace __) => finish(),
          ),
        );
      } else {
        finish();
      }
      return result;
    } catch (_) {
      finish();
      rethrow;
    }
  }

  Future<S> _findLocalAsync<S>(
    LevitDependency<S> info,
    _LevitScopeKey key,
  ) async {
    late final keyString = key.debugString;
    if (info.isInstantiated) {
      return info.instance as S;
    }

    // Factories always create a fresh instance.
    if (info.isFactory && info.isAsync) {
      return _createFactoryAsync(info, keyString);
    }

    // `findAsync` supports sync factories for API parity.
    if (info.isFactory && info.builder != null) {
      final instance = _createInstance<S>(info.builder!, keyString, info);
      _initializeFactoryInstance(instance, keyString, info, 'findAsync');
      return instance;
    }

    // Concurrent async resolves share one initializer future per key.
    if (info.isLazy && info.isAsync) {
      _assertNotConstructing(info, keyString);
      _recordWait(info, keyString);
      if (_pendingInit?[key] case final pending?) {
        return await pending as S;
      }

      final finished = Completer<void>();
      (info._pendingStorage ??= {}).add(finished.future);
      _notifyScopeProgress();
      late final Future<S> future;
      future = (() async {
        try {
          final instance = await _createInstanceAsync<S>(
            info.asyncBuilder!,
            keyString,
            info,
          );
          info._setInstantiated(instance);
          if (info._removed || _isClosing || _isDisposed) {
            info._pendingStorage?.remove(finished.future);
            _notifyScopeProgress();
            if (info._released && instance != null) {
              _cleanupAbortedInstance(instance);
            }
            finished.complete();
            throw StateError(
              'LevitScope($name): Dependency "$keyString" was disposed while initializing.',
            );
          }
          _initializeSingleton(instance, key, keyString, info);
          _notifyResolve(keyString, info, 'findAsync');
          return instance;
        } finally {
          info._waitsFor = null;
          info._pendingStorage?.remove(finished.future);
          _notifyScopeProgress();
          if (!finished.isCompleted) finished.complete();
          if (identical(_pendingInit?[key], future)) {
            _pendingInit?.remove(key);
          }
        }
      })();
      (_pendingInit ??= {})[key] = future;
      return future;
    }

    // `findAsync` can resolve sync registrations when no async builder exists.
    return _findLocal<S>(info, key);
  }

  S _findAliasLocal<S>({
    required _LevitScopeKey aliasKey,
    required _LevitScopeKey canonicalKey,
  }) {
    final info = _registry[canonicalKey]!;
    if (info.isAsync && !info.isInstantiated) {
      throw StateError(
        'LevitScope($name): Alias "${aliasKey.debugString}" targets an '
        'asynchronous registration. Use findAsync().',
      );
    }

    final instance = _findLocal<dynamic>(info, canonicalKey);
    _notifyResolve(aliasKey.debugString, info, 'findAlias');
    return instance as S;
  }

  Future<S> _findAliasLocalAsync<S>({
    required _LevitScopeKey aliasKey,
    required _LevitScopeKey canonicalKey,
  }) async {
    final info = _registry[canonicalKey]!;

    final instance = await _findLocalAsync<dynamic>(info, canonicalKey);
    _notifyResolve(aliasKey.debugString, info, 'findAliasAsync');
    return instance as S;
  }

  S _findLocal<S>(LevitDependency<S> info, _LevitScopeKey key) {
    final keyString = key.debugString;
    if (info.isAsync && !info.isInstantiated) {
      final tag = key.tag;
      throw StateError(
        'LevitScope($name): Type "$S"${tag != null ? ' with tag "$tag"' : ''} is registered as async and not yet instantiated. Use findAsync() to initialize it.',
      );
    }

    // Factories bypass cached instance storage.
    if (info.isFactory && info.builder != null) {
      final instance = _createInstance<S>(info.builder!, keyString, info);
      _initializeFactoryInstance(instance, keyString, info, 'find');
      return instance;
    }

    // Lazy singleton instantiates once and is reused afterward.
    if (info.isLazy && !info.isInstantiated) {
      final created = _createInstance<S>(info.builder!, keyString, info);
      info._setInstantiated(created);
      _initializeSingleton(created, key, keyString, info);
      _notifyResolve(keyString, info, 'find');
    }

    return info.instance as S;
  }

  void _initializeSingleton(Object? instance, _LevitScopeKey key,
      String keyString, LevitDependency info) {
    try {
      _initializeInstance(instance, keyString, info);
    } catch (_) {
      info._clearInstantiated();
      if (info.isLazy) {
        // Reentrant reads may have cached an alias during initialization.
        // Keep the lazy recipe and force aliases through resolution on retry.
        for (final alias
            in _aliasesByCanonical?[key] ?? const <_LevitScopeKey>{}) {
          if (alias.tag == null) _typeRegistry.remove(alias.type);
        }
      } else {
        _removeCanonicalBinding(key, retiring: false);
      }
      _notifyInitResult(keyString, info, null);
      _notifyScopeProgress();
      if (instance != null) _cleanupAbortedInstance(instance);
      rethrow;
    }
  }

  void _cleanupAbortedInstance(Object instance) {
    void recordFailure(Object error, StackTrace stack) {
      (_cancellationFailures ??= []).add(
        LevitDisposalFailure(
            resource: instance, error: error, stackTrace: stack),
      );
    }

    _requestResourceCancel(instance);
    final FutureOr<void> cleanup;
    try {
      cleanup = _disposeInstance(instance);
    } catch (error, stack) {
      // Cleanup must not replace the exception that aborted registration.
      recordFailure(error, stack);
      return;
    }
    if (cleanup is Future<void>) {
      if (!_isClosing && !_isDisposed) {
        unawaited(trackInitialization(cleanup));
      } else {
        unawaited(cleanup.catchError(recordFailure));
      }
    }
  }

  void _initializeFactoryInstance(
    Object? instance,
    String key,
    LevitDependency info,
    String source,
  ) {
    final admitted = (instance is LevitScopeDisposable ||
            instance is LevitDisposable ||
            (instance != null &&
                (LsSpi._ownsResource?.call(instance) ?? false))) &&
        (info._factoryStorage ??= LinkedHashSet<Object>.identity())
            .add(instance!);
    // Late results still belong to the removal already waiting for this build.
    if (info.isAsync && (info._removed || _isClosing || _isDisposed)) {
      if (info._released && instance != null) _cleanupAbortedInstance(instance);
      throw StateError(
        'LevitScope($name): Factory "$key" was removed while initializing.',
      );
    }
    var initialized = false;
    try {
      _initializeInstance(instance, key, info);
      initialized = true;
      _notifyResolve(key, info, source);
    } catch (_) {
      // Don't reclaim an earlier result or one already released by the hook.
      if (admitted && info._factoryStorage!.remove(instance)) {
        _rollbackFactoryInstance(info, key, instance);
      } else if (!initialized) {
        _notifyInitResult(key, info, null);
      }
      rethrow;
    }
  }

  void _rollbackFactoryInstance(
      LevitDependency info, String key, Object instance) {
    // Publish pending work before cancellation can re-enter delete or reset.
    // Isolate the failed result so it never waits for its own construction.
    final finished = Completer<void>();
    info.trackInitialization(finished.future);
    _notifyInitResult(key, info, null);
    finished.complete(
      _disposeRegistrations(
        [LevitDependency(instance: instance)],
        includeScopeInitialization: false,
        rollbackOf: info,
      ).catchError((Object error, StackTrace stack) {
        // Only registration teardown should report this failure. Other
        // factory instances can still be released independently.
        info._mutableReleasedFactoryFailures.add(
          LevitDisposalFailure(
              resource: instance, error: error, stackTrace: stack),
        );
      }),
    );
  }

  Future<S> _createFactoryAsync<S>(LevitDependency<S> info, String key) async {
    final finished = Completer<void>();
    (info._pendingStorage ??= {}).add(finished.future);
    _notifyScopeProgress();
    try {
      final instance = await _createInstanceAsync<S>(
        info.asyncBuilder!,
        key,
        info,
      );
      _initializeFactoryInstance(instance, key, info, 'findAsync');
      return instance;
    } finally {
      info._pendingStorage?.remove(finished.future);
      _notifyScopeProgress();
      finished.complete();
    }
  }

  S _createInstance<S>(S Function() builder, String key, LevitDependency info) {
    _assertNotConstructing(info, key);
    final wrappedBuilder = _applyCreateInstanceHooks<S>(builder, key, info);
    return _guardInitialization(wrappedBuilder, registration: info, key: key);
  }

  Future<S> _createInstanceAsync<S>(
    Future<S> Function() builder,
    String key,
    LevitDependency info,
  ) async {
    _assertNotConstructing(info, key);
    final wrappedBuilder = _applyCreateInstanceHooks<Future<S>>(
      builder,
      key,
      info,
    );
    return _guardInitialization(wrappedBuilder, registration: info, key: key);
  }

  void _initializeInstance(dynamic instance, String key, LevitDependency info) {
    if (instance is LevitScopeDisposable) {
      _applyInitHooks(instance, key, info);
      _notifyInitResult(key, info, instance);
    }
  }

  void _notifyInitResult(
      String key, LevitDependency info, LevitScopeDisposable? initialized) {
    for (final observer in _initObservers) {
      try {
        observer.onDependencyInitResult(this, key, info, initialized,
            ownedFactoryInstances: info._factoryInstances.length);
      } catch (error, stack) {
        dev.log('Dependency initialization observer failed',
            error: error, stackTrace: stack, name: 'levit_scope');
      }
    }
  }

  /// Returns `true` if `(S, tag)` is registered locally in this scope
  /// (including local aliases; parent scopes are ignored).
  bool isRegisteredLocally<S>({Object? tag}) {
    if (tag == null) {
      if (_typeRegistry.containsKey(S)) return true;
      final aliases = _aliasStorage;
      return aliases != null && aliases.containsKey(_LevitScopeKey.of<S>());
    }
    return _hasLocalKey(_getKey<S>(tag));
  }

  bool _hasLocalKey(_LevitScopeKey key) =>
      _registry.containsKey(key) || (_aliasStorage?.containsKey(key) ?? false);

  /// Returns `true` if `(S, tag)` is registered in this scope or any ancestor
  /// (including aliases).
  bool isRegistered<S>({Object? tag}) {
    final key = tag == null ? null : _getKey<S>(tag);
    for (LevitScope? scope = this; scope != null; scope = scope._parentScope) {
      if (scope._registry.isEmpty) continue;
      if (key == null
          ? scope.isRegisteredLocally<S>()
          : scope._hasLocalKey(key)) {
        return true;
      }
    }
    return false;
  }

  /// Returns `true` if `(S, tag)` has already been instantiated in this scope
  /// or any ancestor (resolving aliases to their canonical registration).
  ///
  /// Returns `true` for instantiated nullable singletons whose value is `null`,
  /// and `false` for factory registrations.
  bool isInstantiated<S>({Object? tag}) {
    final key = _getKey<S>(tag);
    for (LevitScope? scope = this; scope != null; scope = scope._parentScope) {
      if (scope._registry.isEmpty) continue;
      final local = scope._registry[key];
      if (local != null) {
        return local.isInstantiated;
      }
      final canonicalKey = scope._aliasStorage?[key];
      if (canonicalKey != null) {
        return scope._registry[canonicalKey]?.isInstantiated ?? false;
      }
    }
    return false;
  }

  /// {@template levit_scope.delete}
  /// Removes a local dependency or alias `(S, tag)` from this scope only
  /// (ancestor scopes are untouched).
  ///
  /// - Deleting an alias removes only the alias and leaves the canonical
  ///   instance alive.
  /// - Existing owners receive cancellation before initialization is awaited.
  /// - Deleting a canonical registration removes its aliases, cancels and
  ///   drains any [LevitDrainable] work, closes owned disposable factory
  ///   instances in reverse creation order, and invokes
  ///   [LevitScopeDisposable.onClose] (taking precedence) or
  ///   [LevitDisposable.dispose].
  /// - Permanent registrations are skipped (returning `false`) unless [force]
  ///   is `true`.
  ///
  /// Throws a [StateError] if this scope is closing/disposed or if called from
  /// inside work that the registration is draining (self-disposal). Aggregates
  /// cleanup and middleware failures into [LevitDisposalException].
  ///
  /// Returns `true` if the registration or alias was found and deleted.
  /// {@endtemplate}
  Future<bool> delete<S>({Object? tag, bool force = false}) async {
    _ensureUsable();
    final key = _getKey<S>(tag);
    final keyString = key.debugString;

    if (_aliases.containsKey(key)) {
      final canonicalKey = _aliases[key]!;
      final info = _registry[canonicalKey];
      _removeAlias(key);
      if (info != null) {
        final failures = _notifyDelete(keyString, info, 'deleteAlias');
        if (failures != null) throw LevitDisposalException.aggregate(failures);
      }
      return true;
    }

    final info = _registry[key];
    if (info == null) return false;

    if (info.permanent && !force) return false;

    _assertRegistrationCanDispose(info);
    final failures = _notifyDelete(keyString, info, 'delete');
    if (failures != null) info._mutableInitializationFailures.addAll(failures);
    _removeCanonicalBinding(key);

    await _disposeRegistrations([info]);
    return true;
  }

  /// Releases a disposable factory result early without removing its recipe,
  /// walking ancestor scopes if the factory is registered in a parent.
  ///
  /// Returns `false` when [instance] is not owned by the resolved factory or is
  /// already being released. Waits for admitted registration initialization
  /// (bounded by [drainTimeout]), then cancels, drains, and closes the
  /// instance.
  ///
  /// Throws [StateError] if this scope is closing/disposed or called from
  /// inside work that would await its own disposal. Failures from releasing
  /// [instance] (including a wait timeout) are reported via
  /// [LevitDisposalException] and retained for registration/scope disposal
  /// without replaying unrelated sibling initialization failures.
  Future<bool> releaseFactoryInstance<S>(S instance, {Object? tag}) async {
    _ensureUsable();
    final info = _registry[_getKey<S>(tag)];
    if (info == null) {
      return await _parentScope?.releaseFactoryInstance<S>(
            instance,
            tag: tag,
          ) ??
          false;
    }
    if (!info.isFactory ||
        !info._factoryInstances.contains(instance) ||
        info._releasingFactoryInstances.contains(instance)) {
      return false;
    }
    _assertNotInitializing(info);
    _checkResourceBoundary(instance);
    info._releasingFactoryInstances.add(instance as Object);
    final finished = Completer<void>();
    (info._pendingStorage ??= {}).add(finished.future);
    info._factoryReleases.add(finished.future);
    _notifyScopeProgress();
    try {
      final released = LevitDependency(instance: instance);
      while (true) {
        final initializing = info._pendingFactories
            .where((work) => !info._factoryReleases.contains(work))
            .toList();
        if (initializing.isEmpty) break;
        try {
          await _bounded(Future.wait(initializing), info);
        } on TimeoutException catch (error, stackTrace) {
          released._mutableInitializationFailures.add(
            LevitDisposalFailure(
              resource: info,
              error: error,
              stackTrace: stackTrace,
            ),
          );
          break;
        }
      }
      await _disposeRegistrations([
        released,
      ], includeScopeInitialization: false);
      return true;
    } catch (error, stackTrace) {
      info._mutableReleasedFactoryFailures.add(
        LevitDisposalFailure(
          resource: instance,
          error: error,
          stackTrace: stackTrace,
        ),
      );
      rethrow;
    } finally {
      info._factoryStorage?.remove(instance);
      info._releasingFactoryInstances.remove(instance);
      info._factoryReleases.remove(finished.future);
      info._pendingStorage?.remove(finished.future);
      _notifyScopeProgress();
      finished.complete();
    }
  }

  /// {@template levit_scope.reset}
  /// Disposes locally registered dependencies in this scope only (in LIFO
  /// order), along with their owned factory instances and aliases.
  ///
  /// Does **not** dispose owned child scopes or modify ancestor scopes.
  /// Dependencies marked `permanent: true` are preserved unless [force] is
  /// `true`.
  ///
  /// Throws a [StateError] if this scope is closing/disposed or called from
  /// inside initializing/draining work (self-disposal). Aggregates cleanup and
  /// middleware failures into [LevitDisposalException].
  /// {@endtemplate}
  Future<void> reset({bool force = false}) async {
    _ensureUsable();
    final entriesToRemove = <MapEntry<_LevitScopeKey, LevitDependency>>[];

    for (final entry in _registry.entries.toList(growable: false)) {
      final info = entry.value;

      if (info.permanent && !force) continue;

      _assertRegistrationCanDispose(info);
      entriesToRemove.add(entry);
    }

    for (final entry in entriesToRemove) {
      final failures = _notifyDelete(
        entry.key.debugString,
        entry.value,
        'reset',
      );
      if (failures != null) {
        entry.value._mutableInitializationFailures.addAll(failures);
      }
      _removeCanonicalBinding(entry.key);
    }

    if (force) {
      // Force reset also drops cached aliases.
      _typeRegistry.clear();
    }

    await _disposeRegistrations(
      _closingOrder([for (final entry in entriesToRemove) entry.value]),
    );
  }

  void _assertNotInitializing(LevitDependency info) {
    for (var execution =
            Zone.current[_initializationZone] as _ScopeInitialization?;
        execution != null;
        execution = execution.parent) {
      if (execution.active && identical(execution.registration, info)) {
        throw StateError('Initialization cannot release its own registration.');
      }
    }
  }

  void _assertRegistrationCanDispose(LevitDependency info) {
    _assertNotInitializing(info);
    _assertResourcesCanDispose(info);
  }

  static void _assertResourcesCanDispose(LevitDependency info) {
    _checkResourceBoundary(info.instance);
    for (final resource in info._factoryStorage?.toList() ?? const <Object>[]) {
      _checkResourceBoundary(resource);
    }
  }

  static void _checkResourceBoundary(Object? resource) {
    if (resource is LevitExecutionBoundary) resource.assertCanDispose();
    if (resource != null) LsSpi._checkResource?.call(resource);
  }

  void _assertOutsideInitialization() {
    for (var execution =
            Zone.current[_initializationZone] as _ScopeInitialization?;
        execution != null;
        execution = execution.parent) {
      if (execution.active && identical(execution.scope, this)) {
        throw StateError(
          'Initialization or rollback cannot wait for its own scope to finish.',
        );
      }
    }
  }

  /// Rejects disposal from this scope's initialization, factory rollback or
  /// owned tracked work, including registrations already removed from lookup.
  @override
  void assertCanDispose() {
    _assertOutsideInitialization();
    for (final child in _ownedChildren) {
      child.assertCanDispose();
    }
    for (final info in _registry.values) {
      _assertResourcesCanDispose(info);
    }
    // Registrations leave lookup before their work drains. Their execution
    // boundaries must still reject a task awaiting its own closing scope.
    final retiring = _retiringStorage;
    if (retiring != null && retiring.isNotEmpty) {
      for (final info in retiring.values) {
        _assertResourcesCanDispose(info);
      }
    }
  }

  /// Disposes this scope and all owned resources in deterministic LIFO order.
  ///
  /// Disposal is idempotent: subsequent calls return the same completion
  /// [Future] (and rethrow the same [LevitDisposalException], if any).
  ///
  /// Execution order:
  /// 1. Synchronously guards against self-disposal via [assertCanDispose]
  ///    (throwing [StateError]).
  /// 2. Calls [requestCancel] recursively across owned children and local
  ///    [LevitDrainable] resources.
  /// 3. Disposes owned child scopes in reverse creation order (LIFO).
  /// 4. Cancels, drains, and closes all local registrations—including
  ///    `permanent: true` and owned factory instances—in LIFO order, keeping
  ///    each dependency open until the registrations built with it have closed.
  /// 5. Marks `isDisposed = true`, detaches from its parent, completes
  ///    [disposed], notifies [LevitScopeMiddleware.onScopeDispose], and throws
  ///    [LevitDisposalException] if any cleanup or middleware step failed.
  @override
  Future<void> dispose() {
    assertCanDispose();
    final existing = _disposeFuture;
    if (existing != null) return existing;
    final completed = Completer<void>();
    _disposeFuture = completed.future;
    try {
      completed.complete(_disposeScope());
    } catch (error, stack) {
      completed.completeError(error, stack);
    }
    return completed.future;
  }

  /// Stops admission throughout this owned scope tree and requests cooperative
  /// cancellation immediately.
  ///
  /// Sets `isClosing = true` (subsequent registrations, lookups, and resets
  /// throw [StateError]) and is idempotent. Errors thrown by
  /// [LevitDrainable.requestCancel] are collected and surfaced when [dispose]
  /// is awaited.
  void requestCancel() {
    if (_isClosing || _isDisposed) return;
    _isClosing = true;
    _notifyScopeProgress();
    if (_ownedChildren.isNotEmpty) {
      for (final child in _ownedChildren.toList()) {
        child.requestCancel();
      }
    }
    if (_registry.length == 1) {
      _cancelRegistration(_registry.values.first);
    } else if (_registry.isNotEmpty) {
      for (final info in _registry.values.toList(growable: false)) {
        _cancelRegistration(info);
      }
    }
  }

  void _cancelRegistration(LevitDependency info) {
    // Snapshot ownership before callbacks can mutate it.
    final factories = info._factoryStorage?.toList(growable: false);
    _requestResourceCancel(info.instance);
    if (factories == null) return;
    for (final resource in factories) {
      _requestResourceCancel(resource);
    }
  }

  void _requestResourceCancel(Object? resource) {
    if (resource is! LevitDrainable) return;
    try {
      resource.requestCancel();
    } catch (error, stackTrace) {
      (_cancellationFailures ??= []).add(
        LevitDisposalFailure(
          resource: resource,
          error: error,
          stackTrace: stackTrace,
        ),
      );
    }
  }

  FutureOr<void> _disposeScope() {
    if (_isDisposed) return null;
    requestCancel();
    final failures = <LevitDisposalFailure>[];

    void finish([Object? error, StackTrace? stack]) {
      // Rollbacks admitted before closing may report errors while we wait.
      if (_cancellationFailures != null) {
        failures.addAll(_cancellationFailures!);
      }
      if (error != null) {
        failures.add(
          LevitDisposalFailure(
            resource: this,
            error: error,
            stackTrace: stack!,
          ),
        );
      }
      _isDisposed = true;
      _parentScope?._ownedChildrenStorage?.remove(this);
      _disposedCompleter?.complete();
      _notifyScopeProgress();
      try {
        _notifyScopeDispose();
      } catch (error, stack) {
        failures.add(
          LevitDisposalFailure(resource: this, error: error, stackTrace: stack),
        );
      }
      if (failures.isNotEmpty) {
        throw LevitDisposalException.aggregate(failures);
      }
    }

    FutureOr<void> releaseRegistrations() {
      FutureOr<void> cleanup;
      try {
        cleanup = _resetWhileClosing(failures);
      } catch (error, stack) {
        finish(error, stack);
        return null;
      }
      if (cleanup is Future<void>) {
        return cleanup.then<void>(
          (_) => finish(),
          onError: (Object error, StackTrace stack) => finish(error, stack),
        );
      }
      finish();
    }

    // A synchronous leaf scope needs only the published disposal future. Keep
    // asynchronous continuations exclusively where owned work actually awaits.
    if (_ownedChildren.isEmpty) return releaseRegistrations();
    return () async {
      for (final child in _ownedChildren.toList().reversed) {
        try {
          await child.dispose();
        } on LevitDisposalException catch (error) {
          failures.addAll(error.failures);
        } catch (error, stackTrace) {
          failures.add(
            LevitDisposalFailure(
              resource: child,
              error: error,
              stackTrace: stackTrace,
            ),
          );
        }
      }
      await releaseRegistrations();
    }();
  }

  /// {@template levit_scope.create_scope}
  /// Creates a new child scope inheriting lookups from this scope.
  ///
  /// - [name]: Descriptive label for debugging (emits a debug-mode warning if
  ///   an ancestor scope shares the same name).
  /// - [ownedByParent]: When `true` (default), the child closes automatically
  ///   before parent dependencies during [LevitScope.dispose]. Pass `false` for a
  ///   borrowed lookup-only relationship.
  ///
  /// Throws a [StateError] if this scope is closing or disposed.
  /// {@endtemplate}
  LevitScope createScope(String name, {bool ownedByParent = true}) {
    _ensureUsable();
    assert(() {
      LevitScope? current = this;
      while (current != null) {
        if (current.name == name) {
          _emitScopeDebugWarning(
            'LevitScope: Child scope "$name" has the same name as ancestor '
            'scope "${current.name}" (id: ${current.id}). '
            'Consider unique names for debugging clarity.',
          );
          break;
        }
        current = current._parentScope;
      }
      return true;
    }());
    final child = LevitScope._(name, parentScope: this);
    if (ownedByParent) {
      (_ownedChildrenStorage ??= LinkedHashSet<LevitScope>.identity()).add(
        child,
      );
    }
    return child;
  }

  FutureOr<void> _resetWhileClosing(List<LevitDisposalFailure> failures) {
    void retire(MapEntry<_LevitScopeKey, LevitDependency> entry) {
      final notificationFailures = _notifyDelete(
        entry.key.debugString,
        entry.value,
        'dispose',
      );
      if (notificationFailures != null) failures.addAll(notificationFailures);
      _removeCanonicalBinding(entry.key);
    }

    // Capture the entry before invoking observers, even for a single binding.
    if (_registry.length == 1) {
      retire(_registry.entries.first);
    } else if (_registry.isNotEmpty) {
      for (final entry in _registry.entries.toList(growable: false)) {
        retire(entry);
      }
    }

    _aliasStorage?.clear();
    _aliasesByCanonical?.clear();
    _pendingInit?.clear();
    _typeRegistry.clear();

    // Removing each canonical binding above moves it into _retiringStorage.
    // That ordered registry already contains earlier releases and every entry here.
    final registrations = _retiringStorage?.values.toList(growable: false) ??
        const <LevitDependency>[];
    // No cancellation/drain phase is needed when there is no owned work. Check
    // after middleware callbacks: they may have adopted initialization cleanup.
    if (_pendingInitializations.isEmpty &&
        registrations.every(
          (info) =>
              info._pendingFactories.isEmpty &&
              info._factoryInstances.isEmpty &&
              info._initializationFailures.isEmpty &&
              info._releasedFactoryFailures.isEmpty &&
              info._cleanupFuture == null &&
              info.instance is! LevitDrainable,
        )) {
      return _disposeSimpleRegistrations(_closingOrder(registrations));
    }
    return _disposeRegistrations(_closingOrder(registrations));
  }

  // Avoid future/completer chains for registrations with no tracked work. A
  // disposer may still return a future; continue strictly in order after it.
  Future<void>? _disposeSimpleRegistrations(
    List<LevitDependency> registrations,
  ) {
    final failures = <LevitDisposalFailure>[];
    Set<Object>? seen;
    var index = 0;
    void failed(Object resource, Object error, StackTrace stack) {
      failures.add(
        LevitDisposalFailure(
          resource: resource,
          error: error,
          stackTrace: stack,
        ),
      );
    }

    Future<void>? advance() {
      while (index < registrations.length) {
        final info = registrations[index++];
        final instance = info.instance;
        try {
          if (instance != null &&
              (registrations.length == 1 ||
                  (seen ??= HashSet<Object>.identity()).add(instance))) {
            final cleanup = _disposeInstance(instance);
            if (cleanup is Future<void>) {
              return info._cleanupFuture = () async {
                try {
                  await _bounded(cleanup, instance);
                } catch (error, stack) {
                  failed(instance, error, stack);
                } finally {
                  _finishRegistration(info);
                }
                final remaining = advance();
                if (remaining != null) await remaining;
              }();
            }
          }
        } catch (error, stack) {
          failed(instance!, error, stack);
        }
        _finishRegistration(info);
      }
      if (failures.isNotEmpty) throw LevitDisposalException.aggregate(failures);
      return null;
    }

    return advance();
  }

  void _finishRegistration(LevitDependency info) {
    if (_usesByConsumer case final uses?) {
      uses.remove(info);
      uses.remove(info.instance);
    }
    info._released = true;
    info._factoryStorage?.clear();
    info._removalComplete?.complete();
    _retiringStorage?.remove(info._retiringKey);
    _notifyScopeProgress();
  }

  Future<void> _disposeRegistrations(
    Iterable<LevitDependency> registrations, {
    bool includeScopeInitialization = true,
    LevitDependency? rollbackOf,
  }) async {
    final failures = <LevitDisposalFailure>[];
    final seen = HashSet<Object>.identity();
    final selected = registrations.toList();
    final pending = <Future<void>>[
      for (final info in selected) ...info._pendingFactories.toList(),
      if (_isClosing && includeScopeInitialization)
        ..._pendingInitializations.toList(),
    ];
    final work = LinkedHashSet<LevitDrainable>.identity();
    void cancelAdmitted() {
      for (final info in selected) {
        for (final resource in [info.instance, ...info._factoryInstances]) {
          if (resource is! LevitDrainable || !work.add(resource)) continue;
          try {
            resource.requestCancel();
          } catch (error, stackTrace) {
            failures.add(LevitDisposalFailure(
              resource: resource,
              error: error,
              stackTrace: stackTrace,
            ));
          }
        }
      }
    }

    // An async initializer can be waiting for its own cancellation signal.
    if (pending.isNotEmpty) {
      // Full scope teardown has already signalled its live registrations.
      if (!_isClosing || !includeScopeInitialization) cancelAdmitted();
      try {
        await _bounded(Future.wait(pending), this);
      } on TimeoutException catch (error, stackTrace) {
        failures.add(LevitDisposalFailure(
          resource: this,
          error: error,
          stackTrace: stackTrace,
        ));
      }
    }
    cancelAdmitted();
    Future<void> drainAndClose() async {
      for (final resource in work) {
        try {
          await _bounded(resource.drain(), resource);
        } on TimeoutException catch (error, stackTrace) {
          if (resource is LevitDrainAbandonable) {
            (resource as LevitDrainAbandonable).markDrainAbandoned();
          }
          failures.add(
            LevitDisposalFailure(
              resource: resource,
              error: error,
              stackTrace: stackTrace,
            ),
          );
        } catch (error, stackTrace) {
          failures.add(
            LevitDisposalFailure(
              resource: resource,
              error: error,
              stackTrace: stackTrace,
            ),
          );
        }
      }
      for (final info in selected) {
        try {
          await (info._cleanupFuture ??= _disposeRegistration(info, seen));
        } on LevitDisposalException catch (error) {
          failures.addAll(error.failures);
        }
      }
      if (failures.isNotEmpty) throw LevitDisposalException.aggregate(failures);
    }

    // Cancellation can start independent deletion. Only the awaited phases
    // of rollback run inside the original registration's execution guard.
    if (rollbackOf == null) return drainAndClose();
    return _guardInitialization(drainAndClose,
        registration: rollbackOf, isRollback: true);
  }

  Future<void> _disposeRegistration(
    LevitDependency info,
    Set<Object> seen,
  ) async {
    final failures = <LevitDisposalFailure>[];
    try {
      // Initialization may adopt further cleanup while previously tracked work
      // drains. Collect failures only after that work has actually settled.
      while (info._pendingFactories.isNotEmpty) {
        try {
          await _bounded(Future.wait(info._pendingFactories.toList()), info);
        } on TimeoutException catch (error, stackTrace) {
          failures.add(LevitDisposalFailure(
            resource: info,
            error: error,
            stackTrace: stackTrace,
          ));
          break;
        }
      }
      failures.addAll(info._initializationFailures);
      failures.addAll(info._releasedFactoryFailures);
      for (final instance in [
        ...info._factoryInstances.toList().reversed,
        if (info.isInstantiated) info.instance,
      ]) {
        if (instance == null || !seen.add(instance)) continue;
        try {
          final cleanup = _guardInitialization<FutureOr<void>>(
            () => _disposeInstance(instance),
            registration: info,
          );
          if (cleanup is Future<void>) await _bounded(cleanup, instance);
        } catch (error, stackTrace) {
          failures.add(
            LevitDisposalFailure(
              resource: instance,
              error: error,
              stackTrace: stackTrace,
            ),
          );
        }
      }
    } finally {
      _finishRegistration(info);
    }
    if (failures.isNotEmpty) throw LevitDisposalException.aggregate(failures);
  }

  FutureOr<void> _disposeInstance(Object instance) {
    if (instance is LevitScopeDisposable) {
      return instance.onClose();
    }
    if (instance is LevitDisposable) {
      return instance.dispose();
    }
    if (LsSpi._ownsResource?.call(instance) ?? false) {
      return LsSpi._closeResource!(instance);
    }
  }

  void _removeCanonicalBinding(_LevitScopeKey key, {bool retiring = true}) {
    final removed = _registry.remove(key);
    if (removed != null && retiring) {
      removed._removed = true;
      removed._retiringKey = key;
      (_retiringStorage ??= {})[key] = removed;
    }
    _pendingInit?.remove(key);
    _invalidateLookupCaches(key);

    final aliases = _aliasesByCanonical?.remove(key);
    if (aliases != null) {
      final retired = aliases.toList(growable: false);
      for (final alias in retired) {
        _aliasStorage?.remove(alias);
        _invalidateLookupCaches(alias);
      }
      // Commit all removals before calling observers. Only the canonical
      // registration participates in disposal.
      if (removed != null) {
        for (final alias in retired) {
          final failures =
              _notifyDelete(alias.debugString, removed, 'deleteAlias');
          if (failures != null) {
            // Failed eager registration has no remaining registration owner.
            final target = retiring
                ? removed._mutableInitializationFailures
                : (_cancellationFailures ??= []);
            target.addAll(failures);
          }
        }
      }
    }
  }

  void _removeAlias(_LevitScopeKey aliasKey) {
    final canonicalKey = _aliasStorage?.remove(aliasKey);
    if (canonicalKey == null) return;

    final reverse = _aliasesByCanonical?[canonicalKey];
    reverse?.remove(aliasKey);
    if (reverse != null && reverse.isEmpty) {
      _aliasesByCanonical?.remove(canonicalKey);
    }
    _invalidateLookupCaches(aliasKey);
  }

  void _invalidateLookupCaches(_LevitScopeKey key) {
    if (key.tag == null) {
      _typeRegistry.remove(key.type);
    }
  }

  void _ensureUsable() {
    if (_isClosing || _isDisposed) {
      throw StateError('LevitScope($name) is closing or disposed.');
    }
  }

  _LevitScopeKey _getKey<S>(Object? tag) => _LevitScopeKey.of<S>(tag: tag);

  /// The number of local registrations in this scope (including aliases).
  int get registeredCount => _registry.length + _aliases.length;

  /// Debug keys for all locally registered dependencies and aliases.
  List<String> get registeredKeys => <_LevitScopeKey>[
        ..._registry.keys,
        ..._aliases.keys,
      ].map((k) => k.debugString).toList();

  @override
  String toString() {
    return 'LevitScope($name, $registeredCount local registrations)';
  }

  // Global scope middleware registry.
  static final List<LevitScopeMiddleware> _middlewares = [];
  static List<LevitScopeMiddleware> _middlewareSnapshot = const [];
  static final Map<Object, LevitScopeMiddleware> _middlewaresByToken = {};
  static List<LevitScopeProgressObserver> _progressObservers = const [];
  static List<LevitDependencyInitObserver> _initObservers = const [];
  static void _refreshProgressObservers() {
    _middlewareSnapshot = List<LevitScopeMiddleware>.unmodifiable(_middlewares);
    _initObservers = _middlewares
        .whereType<LevitDependencyInitObserver>()
        .toList(growable: false);
    _progressObservers = _middlewares
        .whereType<LevitScopeProgressObserver>()
        .toList(growable: false);
  }

  /// Adds a global middleware to be notified of DI events.
  ///
  /// Registration is idempotent by instance identity.
  /// If [token] is provided, registration is unique per token:
  /// adding another middleware with the same token replaces the previous one.
  static void addMiddleware(LevitScopeMiddleware middleware, {Object? token}) {
    if (token != null) return _addMiddlewareWithToken(token, middleware);
    if (_middlewares.contains(middleware)) return;
    _middlewares.add(middleware);
    _refreshProgressObservers();
  }

  static void _addMiddlewareWithToken(
    Object token,
    LevitScopeMiddleware middleware,
  ) {
    final existingByToken = _middlewaresByToken[token];
    if (existingByToken != null && !identical(existingByToken, middleware)) {
      return _replaceMiddlewareToken(existingByToken, token, middleware);
    }
    if (existingByToken == null) _attachMiddlewareToken(token, middleware);
  }

  static void _attachMiddlewareToken(
    Object token,
    LevitScopeMiddleware middleware,
  ) {
    if (_middlewares.contains(middleware)) {
      _middlewaresByToken[token] = middleware;
      return;
    }
    _middlewares.add(middleware);
    _middlewaresByToken[token] = middleware;
    _refreshProgressObservers();
  }

  static void _replaceMiddlewareToken(
    LevitScopeMiddleware existingByToken,
    Object token,
    LevitScopeMiddleware middleware,
  ) {
    _middlewaresByToken[token] = middleware;
    final existingStillTokenized = _middlewaresByToken.values.any(
      (registered) => identical(registered, existingByToken),
    );
    final alreadyRegistered = _middlewares.contains(middleware);
    final index = _middlewares.indexOf(existingByToken);
    if (existingStillTokenized) {
      if (!alreadyRegistered) _middlewares.add(middleware);
    } else if (alreadyRegistered) {
      _middlewares.removeAt(index);
    } else {
      assert(index >= 0);
      _middlewares[index] = middleware;
    }
    _refreshProgressObservers();
  }

  /// Removes a previously added middleware.
  static void removeMiddleware(LevitScopeMiddleware middleware) {
    if (_middlewares.remove(middleware)) {
      _middlewaresByToken.removeWhere(
        (_, registered) => identical(registered, middleware),
      );
      _refreshProgressObservers();
    }
  }

  /// Removes the middleware registered under [token] (along with any other
  /// tokens bound to that same middleware instance).
  ///
  /// Returns `true` if a matching middleware was removed, or `false` if
  /// [token] was not registered.
  static bool removeMiddlewareByToken(Object token) {
    final middleware = _middlewaresByToken.remove(token);
    if (middleware == null) return false;
    _middlewaresByToken.removeWhere(
      (_, registered) => identical(registered, middleware),
    );
    if (!_middlewares.remove(middleware)) return false;
    _refreshProgressObservers();
    return true;
  }

  /// Returns `true` if [middleware] is currently registered.
  static bool containsMiddleware(LevitScopeMiddleware middleware) =>
      _middlewares.contains(middleware);

  /// Returns `true` if a middleware is currently registered under [token].
  static bool containsMiddlewareToken(Object token) =>
      _middlewaresByToken.containsKey(token);

  /// Returns `true` if at least one [LevitScopeMiddleware] is registered.
  static bool get hasMiddlewares => _middlewares.isNotEmpty;

  void _notifyRegister(String key, LevitDependency info, String source) {
    info._scope = this;
    _notifyScopeProgress();
    _LevitScopeMiddlewareChain.applyOnRegister(
      id,
      name,
      key,
      info,
      source,
      _parentScope?.id,
    );
  }

  void _notifyResolve(String key, LevitDependency info, String source) {
    _LevitScopeMiddlewareChain.applyOnResolve(
      id,
      name,
      key,
      info,
      source,
      _parentScope?.id,
    );
  }

  S Function() _applyCreateInstanceHooks<S>(
    S Function() builder,
    String key,
    LevitDependency info,
  ) {
    return _LevitScopeMiddlewareChain.applyOnCreate<S>(
      builder,
      this,
      key,
      info,
    );
  }

  List<LevitDisposalFailure>? _notifyDelete(
    String key,
    LevitDependency info,
    String source,
  ) {
    _notifyScopeProgress();
    return _LevitScopeMiddlewareChain.applyOnDelete(
      id,
      name,
      key,
      info,
      source,
      _parentScope?.id,
    );
  }

  void _applyInitHooks<S extends LevitScopeDisposable>(
    S instance,
    String key,
    LevitDependency info,
  ) {
    final wrapped = _LevitScopeMiddlewareChain.applyOnDependencyInit<S>(
      instance.onInit,
      instance,
      this,
      key,
      info,
    );
    _guardInitialization<FutureOr<void>>(() {
      wrapped();
      instance.didAttachToScope(this, key: key);
      if (info._pendingFactories.isNotEmpty) {
        return Future.wait(info._pendingFactories.toList()).then<void>((_) {});
      }
    }, registration: info, key: key);
    _notifyScopeProgress();
  }

  void _notifyScopeProgress() {
    if (_progressObservers.isEmpty) return;
    for (final observer in _progressObservers) {
      try {
        observer.onScopeProgress(describe());
      } catch (error, stack) {
        dev.log(
          'Scope progress observer failed',
          error: error,
          stackTrace: stack,
          name: 'levit_scope',
        );
      }
    }
  }

  void _notifyScopeCreate() {
    _LevitScopeMiddlewareChain.applyOnScopeCreate(id, name, _parentScope?.id);
  }

  void _notifyScopeDispose() {
    _LevitScopeMiddlewareChain.applyOnScopeDispose(id, name);
  }
}

final class _ScopeInitialization {
  _ScopeInitialization(
      this.scope, this.registration, this.parent, this.isRollback,
      {this.key, this.consumer});
  final LevitScope scope;
  final String? key;
  // Whoever later releases what this execution looks up.
  final Object? consumer;
  final LevitDependency? registration;
  final _ScopeInitialization? parent;
  final bool isRollback;
  bool active = true;
}

void _emitScopeDebugWarning(String message) {
  dev.log(message, name: 'levit_scope');
  Zone.current.print(message);
}

/// Internal helper to apply observer hooks in a single place.
///
/// Consolidates iteration logic for better maintainability and optimization.
class _LevitScopeMiddlewareChain {
  static S Function() applyOnCreate<S>(
    S Function() builder,
    LevitScope scope,
    String key,
    LevitDependency info,
  ) {
    if (LevitScope._middlewares.isEmpty) return builder;
    var wrapped = builder;
    for (final observer in LevitScope._middlewareSnapshot) {
      wrapped = observer.onDependencyCreate<S>(wrapped, scope, key, info);
    }
    return wrapped;
  }

  static void Function() applyOnDependencyInit<S>(
    void Function() onInit,
    S instance,
    LevitScope scope,
    String key,
    LevitDependency info,
  ) {
    if (LevitScope._middlewares.isEmpty) return onInit;
    var wrapped = onInit;
    for (final observer in LevitScope._middlewareSnapshot) {
      wrapped = observer.onDependencyInit<S>(
        wrapped,
        instance,
        scope,
        key,
        info,
      );
    }
    return wrapped;
  }

  static void applyOnRegister(
    int scopeId,
    String scopeName,
    String key,
    LevitDependency info,
    String source,
    int? parentScopeId,
  ) {
    if (LevitScope._middlewares.isEmpty) return;
    for (final observer in LevitScope._middlewareSnapshot) {
      observer.onDependencyRegister(
        scopeId,
        scopeName,
        key,
        info,
        source: source,
        parentScopeId: parentScopeId,
      );
    }
  }

  static void applyOnResolve(
    int scopeId,
    String scopeName,
    String key,
    LevitDependency info,
    String source,
    int? parentScopeId,
  ) {
    if (LevitScope._middlewares.isEmpty) return;
    for (final observer in LevitScope._middlewareSnapshot) {
      observer.onDependencyResolve(
        scopeId,
        scopeName,
        key,
        info,
        source: source,
        parentScopeId: parentScopeId,
      );
    }
  }

  static List<LevitDisposalFailure>? applyOnDelete(
    int scopeId,
    String scopeName,
    String key,
    LevitDependency info,
    String source,
    int? parentScopeId,
  ) {
    if (LevitScope._middlewares.isEmpty) return null;
    List<LevitDisposalFailure>? failures;
    for (final observer in LevitScope._middlewareSnapshot) {
      try {
        observer.onDependencyDelete(
          scopeId,
          scopeName,
          key,
          info,
          source: source,
          parentScopeId: parentScopeId,
        );
      } catch (error, stack) {
        (failures ??= []).add(
          LevitDisposalFailure(
            resource: observer,
            error: error,
            stackTrace: stack,
          ),
        );
      }
    }
    return failures;
  }

  static void applyOnScopeCreate(
    int scopeId,
    String scopeName,
    int? parentScopeId,
  ) {
    if (LevitScope._middlewares.isEmpty) return;
    for (final observer in LevitScope._middlewareSnapshot) {
      observer.onScopeCreate(scopeId, scopeName, parentScopeId);
    }
  }

  static void applyOnScopeDispose(int scopeId, String scopeName) {
    if (LevitScope._middlewares.isEmpty) return;
    List<LevitDisposalFailure>? failures;
    for (final observer in LevitScope._middlewareSnapshot) {
      try {
        observer.onScopeDispose(scopeId, scopeName);
      } catch (error, stack) {
        (failures ??= []).add(
          LevitDisposalFailure(
            resource: observer,
            error: error,
            stackTrace: stack,
          ),
        );
      }
    }
    if (failures != null) throw LevitDisposalException.aggregate(failures);
  }
}
