part of 'scope_library.dart';

/// Interface for observing and intercepting [LevitScope] lifecycle events.
///
/// Implement this interface to create middleware for logging, profiling, or
/// custom lifecycle management.
///
/// ```dart
/// class ScopeAuditMiddleware extends LevitScopeMiddleware {
///   @override
///   void onScopeCreate(int scopeId, String scopeName, int? parentScopeId) {
///     print('Scope created: $scopeName ($scopeId)');
///   }
/// }
///
/// LevitScope.addMiddleware(ScopeAuditMiddleware(), token: #audit);
/// ```
///
/// {@category Middleware & Monitoring}
abstract class LevitScopeMiddleware {
  /// Creates a [LevitScopeMiddleware].
  const LevitScopeMiddleware();

  /// Called when a new [LevitScope] is created.
  void onScopeCreate(int scopeId, String scopeName, int? parentScopeId) {}

  /// Called when a [LevitScope] finishes disposal (after `isDisposed == true`
  /// and [LevitScope.disposed] completes).
  ///
  /// Failures are aggregated into [LevitDisposalException] after every disposal
  /// observer has been attempted.
  void onScopeDispose(int scopeId, String scopeName) {}

  /// Called when a dependency or alias is registered in a scope.
  ///
  /// Triggers on [LevitScope.put] (`source: 'put'`), [LevitScope.lazyPut]
  /// (`'lazyPut'` / `'putFactory'`), [LevitScope.lazyPutAsync]
  /// (`'lazyPutAsync'` / `'putFactoryAsync'`), and [LevitScope.alias]
  /// (`'alias'`).
  void onDependencyRegister(
    int scopeId,
    String scopeName,
    String key,
    LevitDependency info, {
    required String source,
    int? parentScopeId,
  }) {}

  /// Called when a dependency resolution instantiates a lazy or factory
  /// registration (`source: 'find'` / `'findAsync'`), or resolves an uncached
  /// alias (`'alias'`).
  ///
  /// Already-instantiated singletons returned from the scope's instance cache
  /// do not invoke this callback on subsequent reads.
  void onDependencyResolve(
    int scopeId,
    String scopeName,
    String key,
    LevitDependency info, {
    required String source,
    int? parentScopeId,
  }) {}

  /// Called when a dependency or alias is removed or replaced.
  ///
  /// Triggers on [LevitScope.delete] (`source: 'delete'` / `'deleteAlias'`),
  /// in-place uninstantiated replacement in [LevitScope.lazyPut] /
  /// [LevitScope.lazyPutAsync] (`'replace'`), [LevitScope.reset] (`'reset'`),
  /// or [LevitScope.dispose] (`'dispose'`). A failure does not prevent other
  /// deletion observers or resource cleanup; the awaited operation reports all
  /// failures after cleanup finishes.
  void onDependencyDelete(
    int scopeId,
    String scopeName,
    String key,
    LevitDependency info, {
    required String source,
    int? parentScopeId,
  }) {}

  /// Intercepts the instantiation logic of a dependency.
  ///
  /// Override this to wrap [builder], enabling custom behavior like executing
  /// within a specific [Zone]. Later-registered middlewares wrap outermost;
  /// for [LevitScope.lazyPutAsync], `S` is `Future<T>`.
  ///
  /// Returns the functional wrapper around [builder].
  S Function() onDependencyCreate<S>(
    S Function() builder,
    LevitScope scope,
    String key,
    LevitDependency info,
  ) =>
      builder;

  /// Intercepts [LevitScopeDisposable.onInit] before
  /// [LevitScopeDisposable.didAttachToScope] runs.
  ///
  /// Runs only for instances implementing [LevitScopeDisposable]. Override this
  /// to wrap [onInit] execution, for example to auto-capture reactive objects
  /// created during initialization.
  ///
  /// Returns the functional wrapper around [onInit].
  void Function() onDependencyInit<S>(
    void Function() onInit,
    S instance,
    LevitScope scope,
    String key,
    LevitDependency info,
  ) =>
      onInit;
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
