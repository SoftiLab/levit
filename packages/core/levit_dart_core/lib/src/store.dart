part of 'dart_core_library.dart';

/// A bridge for interacting with the dependency injection system from a [LevitStore].
///
/// [LevitRef] allows stores to find other dependencies, register new ones,
/// and manage their own lifecycle via [onDispose]. It provides scoped access
/// to the [Levit] tree without needing global static access.
///
/// {@category Controllers & Stores}
abstract class LevitRef {
  /// The [LevitScope] that owns this store instance.
  LevitScope get scope;

  /// Finds an instance of type [S] in the current [scope].
  ///
  /// Uses optional [tag] to disambiguate registrations of the same type.
  ///
  /// Throws if no matching registration is available.
  S find<S>({Object? tag});

  /// Asynchronously finds an instance of type [S] in the current [scope].
  ///
  /// Uses optional [tag] to disambiguate registrations of the same type.
  ///
  /// Throws if no matching registration is available.
  Future<S> findAsync<S>({Object? tag});

  /// Finds the value of [store] within the current [scope].
  ///
  /// Uses optional [tag] to select a store instance variant.
  /// With [localOnly], ancestor instances are ignored.
  ///
  /// Throws if the store cannot be created or resolved.
  R findStore<R>(LevitStore<R> store, {Object? tag, bool localOnly = false});

  /// Asynchronously finds and resolves the value of async [store] within the current [scope].
  ///
  /// Uses optional [tag] to select a store instance variant.
  /// With [localOnly], ancestor instances are ignored.
  ///
  /// Throws if the store cannot be created or resolved.
  Future<R> findStoreAsync<R>(
    LevitAsyncStore<R> store, {
    Object? tag,
    bool localOnly = false,
  });

  /// Registers a dependency in the current [scope].
  ///
  /// Creates the instance immediately with [builder].
  /// If [permanent] is `true`, deletion requires force semantics at scope level.
  S put<S>(S Function() builder, {Object? tag, bool permanent = false});

  /// Lazily registers a singleton dependency using [builder].
  ///
  /// If [permanent] is `true`, registration survives regular scope resets.
  void lazyPut<S>(
    S Function() builder, {
    Object? tag,
    bool permanent = false,
  });

  /// Registers a factory dependency using [builder] that runs on each lookup.
  ///
  /// If [permanent] is `true`, registration survives regular scope resets.
  void putFactory<S>(
    S Function() builder, {
    Object? tag,
    bool permanent = false,
  });

  /// Lazily registers an asynchronous singleton dependency using [builder].
  ///
  /// Returns a trigger function that starts resolution when invoked.
  /// If [permanent] is `true`, registration survives regular scope resets.
  Future<S> Function() lazyPutAsync<S>(
    Future<S> Function() builder, {
    Object? tag,
    bool permanent = false,
  });

  /// Registers an asynchronous factory dependency using [builder].
  ///
  /// Returns a trigger function that starts resolution when invoked.
  /// If [permanent] is `true`, registration survives regular scope resets.
  Future<S> Function() putFactoryAsync<S>(
    Future<S> Function() builder, {
    Object? tag,
    bool permanent = false,
  });

  /// Binds [Alias] to an existing local singleton [Concrete].
  void alias<Alias, Concrete extends Alias>({
    Object? sourceTag,
    Object? tag,
  });

  /// Registers [callback] to run in LIFO order alongside [own]ed resources
  /// when the store instance is disposed.
  ///
  /// Throws a [StateError] if called after closing has begun.
  void onDispose(FutureOr<void> Function() callback);

  /// Registers [object] for automatic LIFO cleanup when the store closes.
  ///
  /// Follows the exact same adapter precedence, duplicate/`null` semantics,
  /// and [StateError]/[ArgumentError] rules as [LevitController.own].
  T own<T>(T object, {FutureOr<void> Function(T object)? dispose});

  /// Creates a synchronous [LxComputed] and registers it with [own].
  ///
  /// Forwards [equals], [staticDeps], [eager], and [name] to [LxComputed.new].
  ///
  /// [name] and [isSensitive] apply before initialization observers run.
  /// Defaults to unnamed and visible.
  LxComputed<T> lxComputed<T>(
    T Function() compute, {
    bool Function(T previous, T current)? equals,
    bool staticDeps = false,
    bool eager = false,
    String? name,
    bool isSensitive = false,
  });

  /// Creates an asynchronous [LxAsyncComputed] and registers it with [own].
  ///
  /// Forwards [equals], [staticDeps], [initial], [name], and
  /// [concurrency] to [LxAsyncComputed.new].
  ///
  /// [name] and [isSensitive] apply before initialization observers run.
  /// Defaults to unnamed and visible.
  ///
  /// First activation enters [LxWaiting]. Set [emitWaitingOnRecompute] to
  /// `true` to enter [LxWaiting] again on recomputation, retaining the last
  /// value. Defaults to `false`.
  LxAsyncComputed<T> lxAsyncComputed<T>(
    Future<T> Function() compute, {
    bool Function(T previous, T current)? equals,
    bool emitWaitingOnRecompute = false,
    bool staticDeps = false,
    T? initial,
    String? name,
    bool isSensitive = false,
    LxAsyncConcurrency concurrency = LxAsyncConcurrency.latest,
  });

  /// Creates a deferred [LxStream] and registers it with [own].
  ///
  /// Forwards [initial] and [completionPolicy] to [LxStream.defer] and assigns
  /// optional [name].
  ///
  /// [name] and [isSensitive] apply before initialization observers run.
  /// Defaults to unnamed and visible.
  LxStream<T> lxStream<T>(
    Stream<T> Function() factory, {
    T? initial,
    LxStreamCompletionPolicy completionPolicy = LxStreamCompletionPolicy.close,
    String? name,
    bool isSensitive = false,
  });

  /// Creates an [LxFuture] and registers it with [own].
  ///
  /// Forwards [initial] to [LxFuture.new] and assigns optional [name].
  ///
  /// [name] and [isSensitive] apply before initialization observers run.
  /// Defaults to unnamed and visible.
  LxFuture<T> lxFuture<T>(
    Future<T> future, {
    T? initial,
    String? name,
    bool isSensitive = false,
  });
}

/// A portable container definition for managing reusable state.
///
/// [LevitStore] works like a "recipe" for creating state. Unlike [LevitController],
/// which you register manually, [LevitStore] is passed around by reference and
/// instantiated on demand. Lookups inherit an ancestor instance by default;
/// pass `localOnly: true` to create or reuse an instance in the target scope.
/// Builders run once per successful scope/tag initialization, so return
/// reactive objects for state that changes and register owned resources with
/// `ref.own(...)`.
///
/// **Failure & cycle semantics:**
/// - Cyclic store dependencies (a store resolving itself directly or
///   transitively during its builder) throw a [StateError].
/// - If a synchronous builder throws, any resources already registered via
///   `ref.own` / `ref.onDispose` (and auto-linked reactives) are disposed in
///   reverse order and the failed registration is removed so subsequent
///   lookups retry cleanly. A store whose value is a `Future` that rejects
///   follows the [LevitAsyncStore] rules.
///
/// ```dart
/// final counterStore = LevitStore<LxInt>((ref) {
///   return ref.own(0.lx.named('counter'));
/// });
///
/// final count = counterStore.find();
/// count.increment();
/// ```
///
/// {@category Controllers & Stores}
class LevitStore<T> {
  final T Function(LevitRef ref) _builder;

  /// Optional human-readable name used in diagnostics and DevTools.
  final String? name;

  /// Creates a scoped store definition from the given builder function.
  ///
  /// The builder runs once per scope/tag instance on first successful
  /// resolution; if it throws synchronously, partially owned resources are
  /// disposed and subsequent resolutions retry it.
  LevitStore(this._builder, {this.name});

  late final _LevitStoreKey _defaultKey =
      _LevitStoreKey(this, null, name: name);

  /// Overrides this recipe in a receiving scope, before its first local lookup.
  ///
  /// Override builders follow the same ownership rules as ordinary store
  /// builders. Installing the returned [LevitOverride] throws a [StateError] if
  /// this store (for the matching [tag]) is already registered (for example via
  /// an earlier override) or resolved locally in the target scope.
  LevitOverride overrideWith(T Function(LevitRef ref) builder, {Object? tag}) {
    Levit._ensureDefaultAutoLinking();
    final key =
        tag == null ? _defaultKey : _LevitStoreKey(this, tag, name: name);
    return _LevitStoreOverride<T>._((scope) {
      if (scope.isRegisteredLocally<_LevitStoreInstance>(tag: key)) {
        final existing = scope.isInstantiated<_LevitStoreInstance>(tag: key)
            ? scope.findOrNull<_LevitStoreInstance>(tag: key)
            : null;
        if (existing != null &&
            !existing._builderRun &&
            !existing._pendingBuild &&
            !existing._isOverride) {
          existing._replaceBuilder(builder);
          return;
        }
        throw StateError(
          'Install a store override before its first local resolution.',
        );
      }
      scope.lazyPut(
        () => _LevitStoreInstance(builder, isOverride: true),
        tag: key,
      );
    });
  }

  /// Creates an asynchronous store definition from [builder].
  ///
  /// Returns a [LevitAsyncStore] typed over `T` (rather than `Future<T>`) for
  /// async lookup and widget APIs such as
  /// [LevitScopeStoreOverrides.findStoreAsync] and `LView.asyncStore`.
  static LevitAsyncStore<T> async<T>(
    Future<T> Function(LevitRef ref) builder, {
    String? name,
  }) {
    return LevitAsyncStore<T>(builder, name: name);
  }

  /// Finds or creates the store instance within [scope].
  ///
  /// Uses optional [tag] to isolate independent instances of the same store
  /// definition. With [localOnly], reuses or creates only in [scope] without
  /// inheriting from ancestors.
  ///
  /// Throws a [StateError] on circular store dependencies, or rethrows any
  /// synchronous builder error immediately. The scope awaits rollback of
  /// partially owned resources and reports cleanup failures on disposal.
  /// Circular lookups after an await fail the asynchronous build with a
  /// [StateError].
  T findIn(LevitScope scope, {Object? tag, bool localOnly = false}) {
    Levit._ensureDefaultAutoLinking();
    final instanceKey =
        tag != null ? _LevitStoreKey(this, tag, name: name) : _defaultKey;

    final existing = localOnly &&
            !scope.isRegisteredLocally<_LevitStoreInstance>(
              tag: instanceKey,
            )
        ? null
        : scope.findOrNull<_LevitStoreInstance>(tag: instanceKey);
    final instance = existing ??
        scope.put<_LevitStoreInstance>(
          () => _LevitStoreInstance(_builder),
          tag: instanceKey,
        );

    return instance.value as T;
  }

  /// Deletes the store instance from [scope].
  ///
  /// If [force] is `true`, removes even permanent registrations.
  ///
  /// Returns `true` when an instance registration was removed.
  Future<bool> deleteIn(LevitScope scope, {Object? tag, bool force = false}) {
    final instanceKey =
        tag != null ? _LevitStoreKey(this, tag, name: name) : _defaultKey;
    return scope.delete<_LevitStoreInstance>(tag: instanceKey, force: force);
  }

  /// Checks whether this store is registered in [scope].
  ///
  /// Returns `true` when registration metadata exists, even if not instantiated.
  bool isRegisteredIn(LevitScope scope, {Object? tag}) {
    final instanceKey =
        tag != null ? _LevitStoreKey(this, tag, name: name) : _defaultKey;
    return scope.isRegistered<_LevitStoreInstance>(tag: instanceKey);
  }

  /// Checks whether this store is instantiated in [scope].
  ///
  /// Returns `true` when the store value has already been built.
  bool isInstantiatedIn(LevitScope scope, {Object? tag}) {
    final instanceKey =
        tag != null ? _LevitStoreKey(this, tag, name: name) : _defaultKey;
    if (!scope.isInstantiated<_LevitStoreInstance>(tag: instanceKey)) {
      return false;
    }
    final instance = scope.findOrNull<_LevitStoreInstance>(tag: instanceKey);
    return instance != null && instance._builderRun;
  }

  /// Finds the value of this store in [Levit.currentScope].
  ///
  /// Uses optional [tag] to select an instance variant. Inherits an ancestor
  /// instance by default unless [localOnly] is `true`.
  ///
  /// Throws any error thrown while creating the store value.
  T find({Object? tag, bool localOnly = false}) =>
      findIn(Ls.currentScope, tag: tag, localOnly: localOnly);

  /// Removes this store from the active scope.
  ///
  /// If [force] is `true`, removes even permanent registrations.
  ///
  /// Returns `true` when a registration was removed.
  Future<bool> delete({Object? tag, bool force = false}) =>
      deleteIn(Ls.currentScope, tag: tag, force: force);

  @override
  String toString() =>
      name != null ? 'LevitStore<$T>($name)' : 'LevitStore<$T>(id: $hashCode)';
}

/// A specialized store recipe for asynchronous initialization.
///
/// Carries the resolved value type `T` directly (rather than `Future<T>`) so
/// async APIs such as [LevitScopeStoreOverrides.findStoreAsync],
/// [LevitScopeStoreOverrides.overrideStoreAsync], and async view widgets can
/// expose `T` cleanly while resolving via `Future<T>`.
///
/// **Failure & cycle semantics:**
/// - Cyclic store dependencies throw a [StateError].
/// - If the builder throws synchronously before returning a `Future<T>`,
///   partially owned resources are disposed and the next lookup retries.
/// - If the returned `Future<T>` rejects asynchronously, lookups that were
///   already waiting receive the error, partially owned resources are
///   disposed, and the next lookup runs the builder again. A temporary outage
///   therefore never disables the store for the rest of the scope's lifetime.
///
/// ```dart
/// final configStore = LevitStore.async<AppConfig>((ref) async {
///   final client = ref.find<HttpClient>();
///   return await client.fetchConfig();
/// });
///
/// final config = await configStore.find();
/// ```
///
/// {@category Controllers & Stores}
class LevitAsyncStore<T> {
  final LevitStore<Future<T>> _inner;

  /// Optional human-readable name used in diagnostics and DevTools.
  String? get name => _inner.name;

  /// Creates an asynchronous store definition from [builder].
  ///
  /// [builder] is evaluated lazily per scope/tag instance.
  LevitAsyncStore(Future<T> Function(LevitRef ref) builder, {String? name})
      : _inner = LevitStore<Future<T>>(builder, name: name);

  /// Provides an asynchronous replacement in the receiving scope.
  ///
  /// Installing the returned [LevitOverride] throws a [StateError] if this
  /// store (for the matching [tag]) is already registered (e.g. via a prior
  /// override) or resolved locally in the target scope.
  LevitOverride overrideWith(
    Future<T> Function(LevitRef ref) builder, {
    Object? tag,
  }) {
    final override = _inner.overrideWith(builder, tag: tag);
    return _LevitStoreOverride<T>._(override.installIn);
  }

  /// Finds or creates and resolves the store value within [scope].
  ///
  /// Uses optional [tag] to isolate independent instances.
  /// With [localOnly], reuse or create only in [scope].
  ///
  /// Throws if initialization fails.
  Future<T> findIn(LevitScope scope, {Object? tag, bool localOnly = false}) {
    return _inner.findIn(scope, tag: tag, localOnly: localOnly);
  }

  /// Finds and resolves the store value in [Levit.currentScope].
  ///
  /// Inherits an ancestor instance by default unless [localOnly] is `true`.
  /// Throws if initialization fails.
  Future<T> find({Object? tag, bool localOnly = false}) =>
      findIn(Ls.currentScope, tag: tag, localOnly: localOnly);

  /// Deletes the store instance from [scope].
  Future<bool> deleteIn(LevitScope scope, {Object? tag, bool force = false}) {
    return _inner.deleteIn(scope, tag: tag, force: force);
  }

  /// Checks if the store is registered in [scope].
  bool isRegisteredIn(LevitScope scope, {Object? tag}) {
    return _inner.isRegisteredIn(scope, tag: tag);
  }

  /// Checks if the store is instantiated in [scope].
  bool isInstantiatedIn(LevitScope scope, {Object? tag}) {
    return _inner.isInstantiatedIn(scope, tag: tag);
  }

  /// Removes this store from the active scope.
  Future<bool> delete({Object? tag, bool force = false}) =>
      deleteIn(Ls.currentScope, tag: tag, force: force);

  @override
  String toString() => name != null
      ? 'LevitAsyncStore<$T>($name)'
      : 'LevitAsyncStore<$T>(id: $hashCode)';
}

/// The actual holder of a [LevitStore] instance within a [LevitScope].
class _LevitStoreInstance extends LevitController implements LevitRef {
  dynamic Function(LevitRef ref) _builder;
  bool _isOverride;

  dynamic _value;
  bool _builderRun = false;
  bool _isBuilding = false;

  _LevitStoreInstance(this._builder, {bool isOverride = false})
      : _isOverride = isOverride;

  void _replaceBuilder(dynamic Function(LevitRef ref) builder) {
    _builder = builder;
    _isOverride = true;
  }

  @override
  LevitScope get scope => super.scope!;

  void _releaseFailedBuildOwned() {
    final owned = _ownedResourcesStorage;
    if (owned == null || owned.isEmpty) return;
    final items = owned.toList(growable: false).reversed;
    final disposers = _disposers;
    owned.clear();
    _disposers = null;
    Future<void> rollback() async {
      final failures = <LevitDisposalFailure>[];
      for (final item in items) {
        final custom = disposers?[item];
        try {
          final result =
              custom != null ? custom() : Levit._levitDisposeItem(item);
          if (result is Future) await result;
        } catch (error, stackTrace) {
          failures.add(LevitDisposalFailure(
            resource: item,
            error: error,
            stackTrace: stackTrace,
          ));
        }
      }
      if (failures.isNotEmpty) throw LevitDisposalException.aggregate(failures);
    }

    _trackCapturedInitialization(LsSpi.trackRollback(scope, this, rollback));
  }

  // Track edges only between unfinished builders. A zone stack alone misses
  // cycles between two stores whose initial lookups started independently.
  Set<_LevitStoreInstance>? _dependencies;
  bool _pendingBuild = false;

  void _recordDependency() {
    for (var node = Zone.current[LevitController._initializationZone]
            as _OwnerInitialization?;
        node != null;
        node = node.parent) {
      final caller = node.owner;
      if (!node.active || caller is! _LevitStoreInstance) continue;
      final pending = [this];
      final visited = Set<_LevitStoreInstance>.identity();
      while (pending.isNotEmpty) {
        final next = pending.removeLast();
        if (identical(next, caller)) {
          throw StateError('Circular LevitStore dependency detected.');
        }
        if (visited.add(next) && next._dependencies != null) {
          pending.addAll(next._dependencies!);
        }
      }
      (caller._dependencies ??= Set.identity()).add(this);
      return;
    }
  }

  void _finishBuild() {
    _pendingBuild = false;
    _dependencies = null;
  }

  // Callers already waiting share the failure. The next lookup builds again.
  void _discardFailedBuild() {
    _finishBuild();
    _builderRun = false;
    _value = null;
    if (!scope.isClosing && !scope.isDisposed) _releaseFailedBuildOwned();
  }

  dynamic get value {
    if (_isBuilding) {
      throw StateError('Circular LevitStore dependency detected.');
    }
    if (!_builderRun || _pendingBuild) _recordDependency();
    if (!_builderRun) {
      _isBuilding = true;
      try {
        // Capture builder-created reactives so store-owned state is auto-disposed.
        // `_builderRun` stays false on failure, allowing a retry on next read.
        _value = _AutoLinkScope.runCaptured(
          () => scope.run(
            () => _runInitialization(
              // The registration precedes the lookups made here, so tell the
              // scope which dependencies must outlive this store.
              () => LsSpi.runConstruction(scope, this, () => _builder(this)),
            ),
          ),
          (captured, _) {
            for (final reactive in captured) {
              _adoptCaptured(reactive);
            }
          },
          ownerId: ownerPath,
          onSettled: _trackCapturedInitialization,
          releasable: true,
        );
        if (_value is Future && !scope.isClosing && !scope.isDisposed) {
          _pendingBuild = true;
          unawaited(
            scope.trackInitialization(
              (_value as Future).then<void>(
                (_) => _finishBuild(),
                onError: (Object _, StackTrace __) => _discardFailedBuild(),
              ),
            ),
          );
        }
        _builderRun = true;
      } catch (_) {
        _releaseFailedBuildOwned();
        rethrow;
      } finally {
        _isBuilding = false;
        if (!_pendingBuild) _dependencies = null;
      }
    }
    return _value;
  }

  @override
  S find<S>({Object? tag}) {
    return scope.find<S>(tag: tag);
  }

  @override
  Future<S> findAsync<S>({Object? tag}) {
    return scope.findAsync<S>(tag: tag);
  }

  @override
  R findStore<R>(LevitStore<R> store, {Object? tag, bool localOnly = false}) {
    return store.findIn(scope, tag: tag, localOnly: localOnly);
  }

  @override
  Future<R> findStoreAsync<R>(
    LevitAsyncStore<R> store, {
    Object? tag,
    bool localOnly = false,
  }) {
    return store.findIn(scope, tag: tag, localOnly: localOnly);
  }

  @override
  S put<S>(S Function() builder, {Object? tag, bool permanent = false}) {
    return scope.put<S>(builder, tag: tag, permanent: permanent);
  }

  @override
  void lazyPut<S>(
    S Function() builder, {
    Object? tag,
    bool permanent = false,
  }) {
    scope.lazyPut<S>(
      builder,
      tag: tag,
      permanent: permanent,
    );
  }

  @override
  void putFactory<S>(
    S Function() builder, {
    Object? tag,
    bool permanent = false,
  }) {
    scope.putFactory<S>(
      builder,
      tag: tag,
      permanent: permanent,
    );
  }

  @override
  Future<S> Function() lazyPutAsync<S>(
    Future<S> Function() builder, {
    Object? tag,
    bool permanent = false,
  }) {
    return scope.lazyPutAsync<S>(
      builder,
      tag: tag,
      permanent: permanent,
    );
  }

  @override
  Future<S> Function() putFactoryAsync<S>(
    Future<S> Function() builder, {
    Object? tag,
    bool permanent = false,
  }) {
    return scope.putFactoryAsync<S>(
      builder,
      tag: tag,
      permanent: permanent,
    );
  }

  @override
  void alias<Alias, Concrete extends Alias>({
    Object? sourceTag,
    Object? tag,
  }) {
    scope.alias<Alias, Concrete>(sourceTag: sourceTag, tag: tag);
  }

  @override
  void onDispose(FutureOr<void> Function() callback) {
    own(callback);
  }
}

/// A typed, reusable store override. Installation never modifies an ancestor.
///
/// {@category Controllers & Stores}
abstract interface class LevitOverride {
  /// Installs this override into [scope].
  ///
  /// Throws a [StateError] if the target store is already registered (for
  /// example via a prior override) or resolved locally in [scope].
  void installIn(LevitScope scope);
}

final class _LevitStoreOverride<T> implements LevitOverride {
  _LevitStoreOverride._(this._install);
  final void Function(LevitScope) _install;
  @override
  void installIn(LevitScope scope) => _install(scope);
}

/// Extension methods for installing [LevitStore] and [LevitAsyncStore]
/// overrides into any [LevitScope].
///
/// Production scopes and test scopes share this same explicit override
/// mechanism.
///
/// ```dart
/// final testScope = Levit.createScope('test');
/// testScope.applyOverrides([
///   counterStore.overrideWith((ref) => ref.own(42.lx)),
/// ]);
/// ```
///
/// {@category Controllers & Stores}
extension LevitScopeStoreOverrides on LevitScope {
  /// Installs every override in [overrides] into this scope in iteration order.
  ///
  /// Throws a [StateError] if any overridden store is already registered
  /// (including duplicate overrides in [overrides]) or resolved locally in
  /// this scope.
  void applyOverrides(Iterable<LevitOverride> overrides) {
    for (final override in overrides) {
      override.installIn(this);
    }
  }

  /// Resolves [store] in this scope (inheriting from ancestors unless
  /// [localOnly] is `true`).
  T findStore<T>(
    LevitStore<T> store, {
    Object? tag,
    bool localOnly = false,
  }) =>
      store.findIn(this, tag: tag, localOnly: localOnly);

  /// Asynchronously resolves [store] in this scope (inheriting from ancestors
  /// unless [localOnly] is `true`).
  Future<T> findStoreAsync<T>(
    LevitAsyncStore<T> store, {
    Object? tag,
    bool localOnly = false,
  }) =>
      store.findIn(this, tag: tag, localOnly: localOnly);

  /// Overrides [store] locally in this scope with [builder] (optionally scoped
  /// to [tag]).
  ///
  /// Must be called before [store] is registered or resolved locally in this
  /// scope; otherwise throws a [StateError].
  void overrideStore<T>(
    LevitStore<T> store,
    T Function(LevitRef) builder, {
    Object? tag,
  }) =>
      store.overrideWith(builder, tag: tag).installIn(this);

  /// Overrides async [store] locally in this scope with [builder] (optionally
  /// scoped to [tag]).
  ///
  /// Must be called before [store] is registered or resolved locally in this
  /// scope; otherwise throws a [StateError].
  void overrideStoreAsync<T>(
    LevitAsyncStore<T> store,
    Future<T> Function(LevitRef) builder, {
    Object? tag,
  }) =>
      store.overrideWith(builder, tag: tag).installIn(this);
}

final class _LevitStoreKey {
  static final int _variantSalt = math.Random.secure().nextInt(0x7fffffff);

  _LevitStoreKey(this.definition, this.variant, {this.name})
      : _hashCode = Object.hash(identityHashCode(definition), variant);

  final Object definition;
  final Object? variant;
  final String? name;
  final int _hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is _LevitStoreKey &&
          identical(definition, other.definition) &&
          variant == other.variant);

  @override
  int get hashCode => _hashCode;

  @override
  String toString() {
    final variantLabel = variant == null
        ? 'default'
        : Object.hash(
            _variantSalt,
            variant,
          ).toUnsigned(32).toRadixString(16);
    final base = name == null
        ? 'store#${identityHashCode(definition)}'
        : 'store:$name#${identityHashCode(definition)}';
    return '$base:$variantLabel';
  }
}
