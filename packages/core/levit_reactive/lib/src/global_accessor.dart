part of 'reactive_library.dart';

/// The low-level global entry point for the Levit reactive engine.
///
/// [Lx] provides static access to core functionality, including configuration,
/// untracked reads, middleware registration, and batching.
///
/// High-level kits (`levit`, `levit_dart`, and `levit_flutter`) intentionally
/// hide [Lx] in favor of the unified `Levit` facade (`Levit.batch`,
/// `Levit.batchAsync`, `Levit.untracked`, `Levit.isBatching`).
///
/// {@category Reactive State}
class Lx {
  /// Reads reactive state without subscribing an enclosing consumer.
  ///
  /// ```dart
  /// final label = LxComputed(() {
  ///   final current = count(); // tracked
  ///   final tag = Lx.untracked(() => labelPrefix()); // not tracked
  ///   return '$tag: $current';
  /// });
  /// ```
  static R untracked<R>(R Function() read) {
    final previous = _LevitReactiveCore.proxy;
    if (previous == null && _LevitReactiveCore._asyncTrackerDepth == 0) {
      return read();
    }
    _LevitReactiveCore.proxy = null;
    try {
      if (_LevitReactiveCore._asyncTrackerDepth != 0) {
        return _ZoneFrame.run(
          {_LevitReactiveCore.asyncComputedTrackerZoneKey: null},
          read,
        );
      }
      return read();
    } finally {
      _LevitReactiveCore.proxy = previous;
    }
  }

  /// Whether to capture stack traces on state changes (performance intensive).
  static bool get captureStackTrace => _LevitReactiveCore.captureStackTrace;

  /// Sets whether stack traces are captured on state changes.
  static set captureStackTrace(bool value) {
    _LevitReactiveCore.captureStackTrace = value;
  }

  static bool _enableWorkerStats = false;

  /// Global flag to enable or disable performance statistics for all [LxWorker]
  /// instances.
  ///
  /// When `true`, workers track execution counts and durations.
  static bool get enableWorkerStats => _enableWorkerStats;

  /// Sets whether performance statistics are collected globally for [LxWorker]
  /// instances.
  static set enableWorkerStats(bool value) {
    _enableWorkerStats = value;
  }

  /// Registers a new [LevitReactiveMiddleware] to intercept or observe state changes.
  ///
  /// If [token] is provided, registration is unique for that token.
  static LevitReactiveMiddleware addMiddleware(
    LevitReactiveMiddleware middleware, {
    Object? token,
  }) {
    return LevitReactiveMiddleware.add(middleware, token: token);
  }

  /// Unregisters a previously added middleware.
  static bool removeMiddleware(LevitReactiveMiddleware middleware) {
    return LevitReactiveMiddleware.remove(middleware);
  }

  /// Unregisters a middleware by [token].
  static bool removeMiddlewareByToken(Object token) {
    return LevitReactiveMiddleware.removeByToken(token);
  }

  /// Removes all active middlewares.
  static void clearMiddlewares() {
    LevitReactiveMiddleware.clear();
  }

  /// Checks if a particular middleware is currently registered.
  static bool containsMiddleware(LevitReactiveMiddleware middleware) {
    return LevitReactiveMiddleware.contains(middleware);
  }

  /// Checks whether a middleware token is currently registered.
  static bool containsMiddlewareToken(Object token) {
    return LevitReactiveMiddleware.containsToken(token);
  }

  /// Executes [action] while synchronously bypassing `onSet` (including batch
  /// entry recording) and `onDispose` middleware hooks.
  ///
  /// Observer and lifecycle hooks (`onInit`, `onBatch`, `onGraphChange`,
  /// `startedListening`, `stoppedListening`, `onReactiveError`, and metadata
  /// observers) continue to run. The bypass applies only to synchronous work
  /// inside [action] and does not span `await` boundaries.
  static void runWithoutMiddleware(void Function() action) {
    LevitReactiveMiddleware.runWithoutMiddleware(action);
  }

  /// Executes [callback] in a synchronous batch.
  ///
  /// Synchronous listener notifications (`addListener`, [LxComputed], `LWatch`,
  /// and default [LxWorker]) for all variables mutated inside the batch are
  /// deferred until the outermost batch completes (or throws), coalesced to at
  /// most one notification per reactive, and flushed in topological graph-depth
  /// order. Broadcast [LxReadable.stream] events are emitted immediately on
  /// each write and are not deferred.
  ///
  /// Writes are not rolled back if [callback] throws. If listeners throw during
  /// flush, all remaining queued notifiers still flush; unless an
  /// [LevitReactiveMiddleware.onReactiveError] observer handles them, the first
  /// error is rethrown and subsequent errors are routed to
  /// [Zone.handleUncaughtError] on [Zone.current].
  ///
  /// Nested `Lx.batch` calls coalesce into the enclosing batch (including an
  /// enclosing [batchAsync] context). Do not pass an `async` callback here; use
  /// [batchAsync] for async work.
  ///
  /// ```dart
  /// Lx.batch(() {
  ///   firstName.value = 'Ada';
  ///   lastName.value = 'Lovelace';
  /// });
  /// ```
  static R batch<R>(R Function() callback) {
    return _LevitReactiveCore.batch(callback);
  }

  /// Executes asynchronous [callback] in a batch.
  ///
  /// Synchronous listener notifications are collected in the current execution
  /// context across `await`s (broadcast [LxReadable.stream] events still emit
  /// immediately on each write). Concurrent outer batches flush independently;
  /// nested [batch] or [batchAsync] calls merge into the enclosing open batch.
  /// Errors flush pending changes and close the batch context without rollback.
  ///
  /// Values remain shared: outside writes notify immediately, even to a source
  /// touched by a pending batch. Nested writes in unrelated listeners keep
  /// their usual delivery order and count. Work escaping [callback] uses an
  /// enclosing open batch or normal delivery.
  static Future<R> batchAsync<R>(Future<R> Function() callback) {
    return _LevitReactiveCore.batchAsync(callback);
  }

  /// Returns `true` if the current execution context has an open batch.
  static bool get isBatching => _LevitReactiveCore.isBatching;
}

/// Advanced Service Provider Interface (SPI) exposed via
/// `package:levit_reactive/spi.dart`.
///
/// Intended for framework, DI, widget, and tooling integrations rather than
/// application code.
///
/// {@category SPI}
abstract final class LxSpi {
  /// Cached initial value for telemetry, without tracking a read, recomputing
  /// or activating a source. External implementations have no cached slot.
  static Object? cachedValue(LxReactive reactive) =>
      reactive is LxBase ? reactive._value : null;

  /// Internal, unstable version of the current result of [computed].
  ///
  /// Doesn't track a read or recompute. Pass it to [hasChangedSince].
  static int resultVersion(LxComputed<Object?> computed) => computed._version;

  /// Whether [computed] has another result than at [version].
  ///
  /// Recomputes an active value if needed, and rethrows its error. Returns
  /// `true` as well if the computation returned the same object again, unless
  /// that is a number, string, boolean, enum or `null`: the object can have
  /// changed in place.
  static bool hasChangedSince(LxComputed<Object?> computed, int version) {
    if (!computed._isActive) return true;
    computed._ensureFresh();
    return computed._version != version;
  }

  /// Internal, unstable variant of [LxComputed.addListener] for a [listener]
  /// that makes its owner read [computed] again.
  ///
  /// The read reports the error of a failed eager computation, so a failure
  /// notifies the listeners. Without a reader it doesn't. If anything other
  /// than readers observes [computed], the error reaches the write as well.
  /// Remove the listener with [removeReader].
  static void addReader(
    LxComputed<Object?> computed,
    void Function() listener,
  ) =>
      computed._addReader(listener);

  /// Removes a [listener] added with [addReader].
  static void removeReader(
    LxComputed<Object?> computed,
    void Function() listener,
  ) =>
      computed._removeReader(listener);

  /// Internal, unstable hook for indexed maps owned by higher Levit layers.
  ///
  /// Wraps [backing] by reference, initially unnamed and non-sensitive.
  /// The backing must use ordinary Dart key equality and hash codes so that
  /// writes can notify only observers of equal keys. A replacement backing
  /// automatically restores conservative observation. Use [LxMap.new] for
  /// maps with unknown or custom key equality.
  static LxMap<K, V> wrapStandardMap<K, V>(Map<K, V> backing) =>
      LxMap<K, V>._standard(backing);

  /// Zone key under which a runtime owner, such as a running task, identifies
  /// itself to [isTriggeredBy].
  ///
  /// Has an effect only between [enterTriggerOwner] and [exitTriggerOwner].
  static Object get triggerOwnerZoneKey =>
      _LevitReactiveCore._triggerOwnerZoneKey;

  /// Starts marking listeners that run because of a write by a zone owner.
  ///
  /// Every call must be paired with [exitTriggerOwner] once the owner ends.
  /// Writes cost slightly more while any owner is active.
  static void enterTriggerOwner() {
    _LevitReactiveCore._triggerOwners++;
    _LevitReactiveCore._updateZonedDelivery();
  }

  /// Ends one [enterTriggerOwner].
  static void exitTriggerOwner() {
    _LevitReactiveCore._triggerOwners--;
    _LevitReactiveCore._updateZonedDelivery();
  }

  /// Runs [body] as code that [owner] triggers without waiting for it.
  ///
  /// The mark also covers what [body] does after an `await`.
  static R runTriggered<R>(Object owner, R Function() body) =>
      _LevitReactiveCore._runTriggered(owner, body);

  /// Forks a zone that behaves like a child of [parent] with [values].
  ///
  /// A fork made directly in a zone that Levit created replaces that zone and
  /// carries its values over, so work that keeps triggering its own next run
  /// does not nest one zone per run.
  static Zone forkZone(Zone parent, Map<Object?, Object?> values) =>
      _ZoneFrame.fork(parent, values);

  /// The current [Zone] without the ones that Levit added directly to it.
  ///
  /// A future keeps the zone it was created in alive, with all of its values.
  /// Create long-lived completers here so that they retain no past execution.
  /// Scheduling and error handling by the application, such as a fake clock in
  /// tests, still apply.
  static Zone get applicationZone => _ZoneFrame.applicationZone;

  /// Whether the current code runs because [owner] triggered it, as a listener
  /// of something it wrote or through [runTriggered], rather than as part of
  /// the work of [owner] itself.
  static bool isTriggeredBy(Object owner) =>
      identical(Zone.current[_LevitReactiveCore._triggeredByZoneKey], owner);

  static List<(LxReactive, void Function())>? _construction;

  /// Runs a synchronous factory whose returned object has an explicit owner.
  /// Dependency capture still receives independent reactive allocations.
  static R createOwned<R>(R Function() create) {
    final parent = _construction;
    final captured = <(LxReactive, void Function())>[];
    _construction = captured;
    Object? result;
    try {
      final created = create();
      result = created;
      return created;
    } finally {
      _construction = parent;
      for (final item in captured) {
        if (!identical(item.$1, result)) {
          if (parent == null) {
            item.$2();
          } else {
            parent.add(item);
          }
        }
      }
    }
  }

  /// Whether a synchronous [createOwned] construction frame is currently active.
  static bool get isConstructingOwned => _construction != null;

  /// Framework hook for automatic ownership capture during [createOwned].
  static bool deferAutoLink(LxReactive reactive, void Function() capture) {
    final frame = _construction;
    if (frame == null) return false;
    frame.add((reactive, capture));
    return true;
  }

  /// The active observer capturing dependencies.
  static LevitReactiveObserver? get proxy => _LevitReactiveCore.proxy;

  /// Sets the active observer.
  static set proxy(LevitReactiveObserver? value) {
    _LevitReactiveCore.proxy = value;
  }

  /// Whether any registered reactive middleware implements `onInit`.
  static bool get hasInitMiddlewares =>
      LevitReactiveMiddleware._hasInitMiddlewares;

  /// Whether any registered reactive middleware tracks listener activity.
  static bool get hasListenerMiddlewares =>
      LevitReactiveMiddleware._hasListenerMiddlewares;

  /// Runs [fn] with [context] installed as the active [listenerContext].
  ///
  /// [LevitReactiveMiddleware.startedListening] and
  /// [LevitReactiveMiddleware.stoppedListening] receive [context] for listener
  /// changes triggered synchronously inside [fn]. The previous context is
  /// restored when [fn] completes or throws.
  static T runWithContext<T>(LxListenerContext context, T Function() fn) {
    return _LevitReactiveCore.runWithContext(fn, context: context);
  }

  /// Returns the current active listener context, if any.
  static LxListenerContext? get listenerContext =>
      _LevitReactiveCore.listenerContext;

  /// Associates reactive allocations with [ownerId] during the synchronous
  /// part of [fn]. Reads of [listenerContext] share one context for this call.
  /// Restores the previous context when [fn] throws or returns, including
  /// when it returns a future.
  static T runWithOwner<T>(String ownerId, T Function() fn) {
    // A producer factory can resolve another owner. Let the nested owner
    // capture its own allocations before its construction completes.
    final outerConstruction = _construction;
    _construction = null;
    try {
      return _LevitReactiveCore.runWithContext(fn, ownerId: ownerId);
    } finally {
      _construction = outerConstruction;
    }
  }

  /// Enters an asynchronous tracking scope.
  ///
  /// Every call must be paired with [exitAsyncScope] in a `try`/`finally`
  /// block to avoid leaving async tracking permanently enabled.
  static void enterAsyncScope() {
    _LevitReactiveCore._enterAsyncScope();
  }

  /// Exits an asynchronous tracking scope previously entered via
  /// [enterAsyncScope].
  static void exitAsyncScope() {
    _LevitReactiveCore._exitAsyncScope();
  }

  /// Zone key for identifying the active async computed tracker.
  static Object get asyncComputedTrackerZoneKey =>
      _LevitReactiveCore.asyncComputedTrackerZoneKey;

  /// Overrides the dependency graph depth on [notifier] for internal testing.
  static void setGraphDepth(LevitReactiveNotifier notifier, int value) {
    notifier._graphDepth = value;
  }

  /// Disposes [reactive] synchronously when no stream, binding, or dispose
  /// middleware requires asynchronous teardown; otherwise returns its [Future].
  static FutureOr<void> closeSyncOrAsync(LxReactive reactive) {
    if (reactive is LxBase && reactive is! _LxAsyncLifecycle) {
      return reactive._closeSyncOrAsync();
    }
    return reactive.dispose();
  }

  /// Whether [variable] has no pending binding cancellations or failures.
  static bool isDrainedSync(LxVar<dynamic> variable) => variable._isDrainedSync;

  /// Whether [resource] is currently executing in the active reactive context.
  static bool isExecuting(Object resource) {
    return LxExecutionContext._isExecuting(resource);
  }
}
