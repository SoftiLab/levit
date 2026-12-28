part of 'reactive_library.dart';

// Zone contexts can outlive their callback through escaped asynchronous work.
// Closed contexts are skipped so late work never enters a flushed queue.
class _BatchContext {
  _BatchContext(this.parent, {required this.isAsync});
  final _BatchContext? parent;
  final bool isAsync;
  bool open = true;
  final notifiers = Set<LevitReactiveNotifier>.identity();
  final entries = <(LxReactive, LevitReactiveChange)>[];
}

// A zone forked by Levit, together with every value Levit added on the way.
final class _ZoneFrame {
  _ZoneFrame(this.base, this.values);

  static final Object _key = Object();

  /// The innermost enclosing zone that Levit did not create.
  final Zone base;
  final Map<Object?, Object?> values;
  late final Zone zone;

  /// Forks a zone that behaves like a child of [parent] with [values].
  ///
  /// Work that triggers its own next run starts each run inside the zone of the
  /// previous one. Nesting those zones would keep every past run alive and
  /// deepen each zone lookup until the stack overflows. A fork made directly in
  /// a Levit zone therefore replaces that zone and carries its values over.
  /// Zones created by the application in between are never skipped.
  ///
  /// Takes over [values], so callers pass a map that they don't use again.
  static Zone fork(Zone parent, Map<Object?, Object?> values) {
    final outer = parent[_key] as _ZoneFrame?;
    final replaces = outer != null && identical(outer.zone, parent);
    final merged = replaces ? {...outer.values, ...values} : values;
    final frame = _ZoneFrame(replaces ? outer.base : parent, merged);
    merged[_key] = frame;
    final tracks =
        merged[_LevitReactiveCore.asyncComputedTrackerZoneKey] != null;
    return frame.zone = frame.base.fork(
      specification: tracks ? _staticAsyncZoneSpec : null,
      zoneValues: merged,
    );
  }

  /// The current zone without the ones that Levit added directly to it.
  static Zone get applicationZone {
    final current = Zone.current;
    final frame = current[_key] as _ZoneFrame?;
    return frame != null && identical(frame.zone, current)
        ? frame.base
        : current;
  }

  static R run<R>(Map<Object?, Object?> values, R Function() body) =>
      fork(Zone.current, values).run(body);
}

// Pending notifiers ordered by graph depth, then by arrival.
//
// Each depth has its own FIFO chain, so taking the next notifier does not scan
// the queue. A notifier whose depth grew while queued moves to its new chain,
// which keeps it behind the values it now depends on. The links live in the
// notifiers, so queueing allocates nothing.
final class _DepthQueue {
  _DepthQueue({required this.isBatch});

  // A notifier can wait in both queues at once and has a link for each.
  final bool isBatch;

  static const int _initialDepths = 16;
  static const int _retainedDepths = 1024;

  List<LevitReactiveNotifier?> _first = List.filled(_initialDepths, null);
  List<LevitReactiveNotifier?> _last = List.filled(_initialDepths, null);
  int _min = 0;
  int _length = 0;

  bool get isEmpty => _length == 0;

  @pragma('vm:prefer-inline')
  void add(LevitReactiveNotifier notifier) =>
      _addAt(notifier, notifier._graphDepth);

  void _addAt(LevitReactiveNotifier notifier, int depth) {
    if (depth >= _first.length) _grow(depth);
    final last = _last[depth];
    if (last == null) {
      _first[depth] = notifier;
    } else if (isBatch) {
      last._nextInBatch = notifier;
    } else {
      last._nextInPropagation = notifier;
    }
    _last[depth] = notifier;
    if (_length == 0 || depth < _min) _min = depth;
    _length++;
  }

  @pragma('vm:never-inline')
  void _grow(int depth) {
    var size = _first.length;
    while (size <= depth) {
      size *= 2;
    }
    _first = List.filled(size, null)..setAll(0, _first);
    _last = List.filled(size, null)..setAll(0, _last);
  }

  /// Removes the shallowest, earliest notifier, or returns `null` when empty.
  LevitReactiveNotifier? removeFirst() {
    while (_length > 0) {
      final min = _min;
      final notifier = _first[min];
      if (notifier == null) {
        _min = min + 1;
        continue;
      }
      final LevitReactiveNotifier? next;
      if (isBatch) {
        next = notifier._nextInBatch;
        notifier._nextInBatch = null;
      } else {
        next = notifier._nextInPropagation;
        notifier._nextInPropagation = null;
      }
      _first[min] = next;
      if (next == null) _last[min] = null;
      _length--;
      final depth = notifier._graphDepth;
      if (depth > min) {
        _addAt(notifier, depth);
        continue;
      }
      return notifier;
    }
    return null;
  }

  /// Resets the queue once it has been drained.
  ///
  /// Draining catches listener errors, so no notifier is left undelivered.
  void clear() {
    assert(_length == 0, 'Cleared a queue with undelivered notifiers.');
    _min = 0;
    // Release storage after an unusually deep graph.
    if (_first.length > _retainedDepths) {
      _first = List.filled(_initialDepths, null);
      _last = List.filled(_initialDepths, null);
    }
  }
}

// Only the first listener error of an update reaches the writer. Later errors
// in the same update go to the zone, so every queued notification still runs.
void _reportFurtherListenerError(Object error, StackTrace stackTrace) =>
    Zone.current.handleUncaughtError(error, stackTrace);

class _LevitReactiveCore {
  /// Whether to capture stack traces on state changes (expensive).
  static bool captureStackTrace = false;

  static LevitReactiveObserver? _proxy;

  // Last read pair cache avoids duplicate dependency reporting in tight loops.
  static LevitReactiveObserver? _lastReportedObserver;
  static LxReactive? _lastReportedReactive;

  /// The active observer capturing dependencies.
  static LevitReactiveObserver? get proxy => _proxy;

  static set proxy(LevitReactiveObserver? value) {
    if (identical(_proxy, value)) return;
    _proxy = value;
    _lastReportedObserver = null;
    _lastReportedReactive = null;
    _updateFastRead();
  }

  // Reused across batches. Clearing drops references so a completed
  // transaction never retains its observers.
  static final _DepthQueue _batchQueue = _DepthQueue(isBatch: true);

  @pragma('vm:prefer-inline')
  static void _enqueueBatched(LevitReactiveNotifier notifier) {
    if (notifier._isPendingSyncBatch) return;
    notifier._isPendingSyncBatch = true;
    _batchQueue.add(notifier);
  }

  static final _DepthQueue _propagationQueue = _DepthQueue(isBatch: false);

  static bool _isPropagating = false;

  static int _batchDepth = 0;

  // Logical time of the latest version change of any notifier, and of the
  // latest change that did not itself come from recomputing a sync computed.
  // Comparing them lets a computed detect an input that has changed but whose
  // notification is still queued.
  static int _clock = 0;
  static int _sourceClock = 0;

  /// Whether some written value may not have reached its dependents yet.
  static bool get _mayHaveQueuedUpdates => !_fastNotify || _asyncBatchDepth > 0;

  /// Whether a batch operation is in progress.
  static bool get isBatching =>
      _batchDepth > 0 || (_asyncBatchDepth > 0 && _currentBatch != null);

  static _BatchContext? get _currentBatch {
    var context = Zone.current[_batchZoneKey] as _BatchContext?;
    while (context != null && !context.open) {
      context = context.parent;
    }
    return context;
  }

  static _BatchContext? get _currentAsyncBatch {
    var context = _currentBatch;
    while (context != null) {
      if (context.open && context.isAsync) return context;
      context = context.parent;
    }
    return null;
  }

  /// Internal: Records a change during a batch.
  static void _recordBatchEntry(
    LxReactive reactive,
    LevitReactiveChange change,
  ) {
    // Skip Zone lookup when batch middleware is not registered.
    if (!LevitReactiveMiddleware._hasBatchMiddlewares) return;

    var context = _currentBatch;
    while (context != null) {
      if (context.open) context.entries.add((reactive, change));
      context = context.parent;
    }
  }

  static bool _fastRead = true;
  static bool _fastNotify = true;
  static int _directNotifyDepth = 0;
  static const int _maxDirectNotifyDepth = 64;

  static void _updateFastRead() {
    _fastRead = _proxy == null && _asyncTrackerDepth == 0;
  }

  static void _updateFastNotify() {
    _fastNotify = _batchDepth == 0 && !_isPropagating;
  }

  static void _flushGlobalBatch() {
    if (_batchQueue.isEmpty) return;
    if (_zonedDelivery && _deliverTriggered(_flushGlobalBatch)) return;

    _batchDepth++;
    _updateFastNotify();
    try {
      // Process shallower graph nodes first, including nodes appended during
      // flush, so derived values stay glitch-free without duplicate emissions.
      final queue = _batchQueue;
      Object? firstError;
      StackTrace? firstStack;
      // A failing listener does not strand the notifiers still queued; the
      // drain resumes and the first error is rethrown once it finishes.
      while (true) {
        try {
          for (var notifier = queue.removeFirst();
              notifier != null;
              notifier = queue.removeFirst()) {
            notifier._isPendingSyncBatch = false;
            notifier._propagateNotify();
          }
          break;
        } catch (error, stack) {
          if (firstError == null) {
            firstError = error;
            firstStack = stack;
          } else {
            _reportFurtherListenerError(error, stack);
          }
        }
      }
      if (firstError != null) {
        Error.throwWithStackTrace(firstError, firstStack!);
      }
    } finally {
      _batchQueue.clear();
      _batchDepth--;
      _updateFastNotify();
    }
  }

  /// Runs one ordinary ordered synchronous flush for the full set.
  static void _deliver(Iterable<LevitReactiveNotifier> notifiers) {
    _batchDepth++;
    _updateFastNotify();
    try {
      for (final notifier in notifiers) {
        if (!notifier._disposed) _enqueueBatched(notifier);
      }
    } finally {
      _batchDepth--;
      _updateFastNotify();
      if (_batchDepth == 0) _flushGlobalBatch();
    }
  }

  /// Internal zone key for async tracking.
  static final Object asyncComputedTrackerZoneKey = Object();

  /// Internal zone key for async batching.
  static final Object _batchZoneKey = Object();

  static int _asyncTrackerDepth = 0;
  static int _asyncBatchDepth = 0;

  // Runtime owners, such as running tasks, that tell what they do apart from
  // what their writes merely trigger.
  static int _triggerOwners = 0;
  static final Object _triggerOwnerZoneKey = Object();
  static final Object _triggeredByZoneKey = Object();

  // Whether delivery depends on the zone of the write. Ordinary writes pay
  // for this one check only.
  static bool _zonedDelivery = false;

  static void _updateZonedDelivery() {
    _zonedDelivery = _asyncBatchDepth > 0 || _triggerOwners > 0;
  }

  static R _runTriggered<R>(Object owner, R Function() body) =>
      _ZoneFrame.run({_triggeredByZoneKey: owner}, body);

  /// Runs [deliver] marked as triggered by the owner of the current zone, or
  /// returns `false` when there is none or it is marked already.
  static bool _deliverTriggered(void Function() deliver) {
    if (_triggerOwners == 0) return false;
    final owner = Zone.current[_triggerOwnerZoneKey] as Object?;
    if (owner == null || identical(Zone.current[_triggeredByZoneKey], owner)) {
      return false;
    }
    _runTriggered(owner, deliver);
    return true;
  }

  static void _enterAsyncScope() {
    _asyncTrackerDepth++;
    _updateFastRead();
  }

  static void _exitAsyncScope() {
    _asyncTrackerDepth--;
    _updateFastRead();
  }

  // A dependency can finish construction and initialization without creating
  // any listeners or reactives. Only allocate owner metadata on first read.
  static String? _ownerId;
  static LxListenerContext? _listenerContext;
  static LxListenerContext? get listenerContext {
    final owner = _ownerId;
    if (owner == null) return _listenerContext;
    return _listenerContext ??= LxListenerContext(
      type: 'Owner',
      id: 0,
      data: {'ownerId': owner},
    );
  }

  static T runWithContext<T>(
    T Function() fn, {
    LxListenerContext? context,
    String? ownerId,
  }) {
    assert((context == null) != (ownerId == null));
    final previousContext = _listenerContext;
    final previousOwner = _ownerId;
    _listenerContext = context;
    _ownerId = ownerId;
    try {
      return fn();
    } finally {
      _listenerContext = previousContext;
      _ownerId = previousOwner;
    }
  }

  /// Executes [callback] in a synchronous batch.
  ///
  /// Changes are collected and passed to middleware hooks.
  /// Returns the result of [callback], or throws if a middleware cancels.
  static R batch<R>(R Function() callback) {
    if (!LevitReactiveMiddleware._hasBatchMiddlewares) {
      _batchDepth++;
      _updateFastNotify();
      try {
        return callback();
      } finally {
        _batchDepth--;
        _updateFastNotify();
        if (_batchDepth == 0) {
          _flushGlobalBatch();
        }
      }
    }

    // Middleware path records batch entries in Zone-local storage.
    final context = _BatchContext(_currentBatch, isAsync: false);
    final batchChange = LevitReactiveBatch(context.entries);

    dynamic coreExecution() {
      _batchDepth++;
      _updateFastNotify();
      try {
        return _ZoneFrame.run({_batchZoneKey: context}, callback);
      } finally {
        context.open = false;
        _batchDepth--;
        _updateFastNotify();
        if (_batchDepth == 0) {
          _flushGlobalBatch();
        }
      }
    }

    // Middleware may wrap execution with interception and cancellation.
    final wrapped = _LevitReactiveMiddlewareChain.applyOnBatch(
      coreExecution,
      batchChange,
    );
    return wrapped() as R;
  }

  /// Batches notifications in this execution context across asynchronous gaps.
  /// Unrelated contexts remain independent; shared values are not isolated.
  static Future<R> batchAsync<R>(Future<R> Function() callback) async {
    final context = _BatchContext(_currentBatch, isAsync: true);
    final change = LevitReactiveBatch(context.entries, isAsync: true);
    Future<R> execute() async {
      _asyncBatchDepth++;
      _updateZonedDelivery();
      try {
        return await _ZoneFrame.run({_batchZoneKey: context}, callback);
      } finally {
        context.open = false;
        _asyncBatchDepth--;
        _updateZonedDelivery();
        try {
          final parent = _currentAsyncBatch;
          if (parent != null) {
            parent.notifiers.addAll(context.notifiers);
          } else {
            _deliver(context.notifiers);
          }
        } finally {
          context.notifiers.clear();
        }
      }
    }

    if (!LevitReactiveMiddleware._hasBatchMiddlewares) return execute();
    final wrapped = _LevitReactiveMiddlewareChain.applyOnBatch(execute, change);
    return await (wrapped() as Future<dynamic>);
  }
}

/// The foundational read-only interface for reactive sources.
///
/// [LxReadable] unifies reactive sources (variables, computed values,
/// collections, collection entries, resources, futures, and streams) under a
/// consistent API for observation and notification.
///
/// Implementations of this interface can be tracked by [LxComputed],
/// [LxWorker], and Flutter observers without exposing mutating or ownership
/// controls.
///
/// {@category Reactive State}
abstract interface class LxReadable<T> {
  /// The current value of this reactive source.
  ///
  /// Reading this getter registers the source as a dependency of the currently
  /// active observer (for example inside an [LxComputed]).
  T get value;

  /// A unique runtime identifier for this reactive source.
  int get id;

  /// A broadcast [Stream] that emits updates as the value changes.
  Stream<T> get stream;

  /// Registers a synchronous [listener] to be called on value updates.
  void addListener(void Function() listener);

  /// Unregisters a previously registered [listener].
  void removeListener(void Function() listener);
}

/// A reactive source whose owner may refresh and close it.
///
/// {@category Reactive State}
abstract interface class LxReactive<T> implements LxReadable<T> {
  /// The current state of the reactive object.
  ///
  /// Reading this property automatically registers the object as a dependency
  /// of the currently active observer (e.g., inside an [LxComputed] builder).
  T get value;

  /// A unique runtime identifier for this reactive instance.
  int get id;

  /// A [Stream] that emits the latest value whenever it updates.
  Stream<T> get stream;

  /// Registers a synchronous [listener] to be called on every value update.
  void addListener(void Function() listener);

  /// Unregisters a previously added [listener].
  void removeListener(void Function() listener);

  /// Triggers a notification to listeners without changing the value.
  ///
  /// This ensures that all current listeners are notified of the current state,
  /// and any associated streams emit the latest value.
  void refresh();

  /// Permanently disposes the reactive object and releases all internal resources.
  ///
  /// Disposing immediately stops further notifications and async admission,
  /// drains pending async work and subscriptions, and aggregates cleanup
  /// failures into [LxCleanupException].
  ///
  /// Post-dispose behavior by type:
  /// - [LxVar]: writes (`value =`, `mutate`, `updateValue`, `refresh`) silently
  ///   no-op while reading `value` returns the last stored value; `bind` throws
  ///   [StateError].
  /// - [LxList], [LxMap], [LxSet]: mutations leave the backing collection
  ///   unchanged, and those that must return an element or value throw
  ///   [StateError]; borrowed entries ([LxListEntry], [LxMapEntry]) throw
  ///   [StateError] on access or listen.
  /// - [LxStream], [LxFuture]: `restart`/`restartDeferred` and `valueStream`
  ///   throw [StateError].
  Future<void> dispose();

  /// An optional descriptive name for debugging and profiling.
  String? get name;

  /// Updates the descriptive [name] and notifies metadata observers.
  set name(String? value);

  /// The registration key of the owning scope resource, if applicable.
  String? get ownerId;

  /// Updates the owning [ownerId] and notifies metadata observers.
  set ownerId(String? value);

  /// Whether this reactive object contains sensitive data.
  ///
  /// If `true`, the value is obfuscated in monitor events and logs.
  bool get isSensitive;

  /// Updates the [isSensitive] flag and notifies metadata observers.
  set isSensitive(bool value);
}

/// Advanced SPI observer interface used to automatically track reactive
/// dependencies (`package:levit_reactive/spi.dart`).
///
/// Intended for framework and widget integrations rather than application code.
///
/// {@category SPI}
abstract class LevitReactiveObserver {
  /// Registers a [LevitReactiveNotifier] dependency with this observer.
  void addNotifier(LevitReactiveNotifier notifier);

  /// Tracks the [LxReactive] source for dependency graph visualization.
  void addReactive(LxReactive reactive) {}
}

/// Advanced SPI marker for observers that subscribe to an [LxComputed] itself
/// (`package:levit_reactive/spi.dart`).
///
/// Other observers of a computed value without listeners receive its sources
/// instead, and so can't tell whether a change of a source changed the result.
/// An observer with this marker receives the computed value, and has to add a
/// listener to it right after the read. If the computation fails, the observer
/// receives the sources that it read before the failure. An observer that
/// reads the value again when notified adds its listener with
/// [LxSpi.addReader].
///
/// {@category SPI}
abstract interface class LevitComputedObserver
    implements LevitReactiveObserver {}

/// Advanced optional SPI interface for observers that canonicalize reactive
/// reads (`package:levit_reactive/spi.dart`).
///
/// {@category SPI}
abstract interface class LevitReactiveReadResolver {
  /// Returns the canonical [LxReactive] to attribute a read of [reactive] to.
  LxReactive resolveReactiveRead(LxReactive reactive);
}

/// Advanced SPI low-latency notifier for synchronous reactive updates
/// (`package:levit_reactive/spi.dart`).
///
/// Intended for framework and tooling integrations rather than direct
/// application use. Unlike [StreamController], it provides zero-latency
/// notifications through synchronous callbacks and implements several
/// optimizations for large-scale reactive graphs.
///
/// ## Performance Optimizations
/// 1.  **Fast Path**: Direct call for single-listener, no-batch scenarios.
/// 2.  **Topological Ordering**: Derived values (like computeds) notify only
///     after their dependencies have updated, preventing "glitches".
/// 3.  **Deduplication**: Prevents duplicate propagation in complex "diamond"
///     dependency patterns.
/// 4.  **Zero-Allocation Snapshots**: Caches listener lists to avoid allocation
///     during notification cycles.
///
/// {@category SPI}
class LevitReactiveNotifier {
  void Function()? _singleListener;
  Set<void Function()>? _setListeners;
  bool _disposed = false;
  // Sync batch deduplication state.
  bool _isPendingSyncBatch = false;
  // Prevent duplicate queue inserts in diamond-shaped dependency graphs.
  bool _isPendingPropagate = false;
  // Links of the queue that this notifier waits in.
  LevitReactiveNotifier? _nextInBatch;
  LevitReactiveNotifier? _nextInPropagation;
  // Reused snapshot of listeners for stable notify loops.
  List<void Function()>? _notifySnapshot;

  /// The distance of this notifier from the primary state sources.
  /// Used to ensure correct notification order.
  int _graphDepth = 0;

  /// Logical time of the latest change, used by computed values to detect an
  /// input that changed before its notification arrives.
  int _version = 0;

  // A computed value announces that its inputs changed before it knows whether
  // its result did. Only a new result gets a new version.
  @pragma('vm:prefer-inline')
  void _touchOnNotify() {
    if (this is! LxComputed) _touch();
  }

  @pragma('vm:prefer-inline')
  void _touch() {
    final now = ++_LevitReactiveCore._clock;
    _version = now;
    // A computed changes only because one of its sources already did.
    if (this is! LxComputed) _LevitReactiveCore._sourceClock = now;
  }

  /// Returns the current depth in the dependency graph.
  int get graphDepth => _graphDepth;

  /// Creates a reactive notifier with no initial listeners.
  LevitReactiveNotifier();

  /// Adds a listener.
  ///
  /// When a listener throws and no middleware handles reactive errors,
  /// the rest of the update still runs: the remaining listeners and every
  /// queued dependent are notified. The first error is then rethrown to the
  /// code that wrote the value, and any later error from the same update is
  /// reported to the current [Zone]. Register a [LevitReactiveMiddleware] with
  /// [LevitReactiveMiddleware.onReactiveError] to handle listener errors
  /// without throwing. Attaching a monitor does not handle them.
  ///
  /// When the update comes from an async source that completes, such as an
  /// [LxFuture] or [LxAsyncComputed], no code is left to receive the error and
  /// it goes to the [Zone] of that source. If the source is closing already,
  /// the error is part of its [LxCleanupException].
  void addListener(void Function() listener) {
    if (_disposed) return;

    var added = false;
    if (_singleListener == null && _setListeners == null) {
      _singleListener = listener;
      added = true;
    } else if (_setListeners != null) {
      if (_setListeners!.add(listener)) {
        _notifySnapshot = null;
        added = true;
      }
    } else if (_singleListener != listener) {
      _setListeners = {_singleListener!, listener};
      _singleListener = null;
      added = true;
    }

    // Listener middleware receives context for diagnostics/monitoring.
    if (added &&
        LevitReactiveMiddleware._hasListenerMiddlewares &&
        this is LxReactive) {
      _LevitReactiveMiddlewareChain.applyOnListenerAdd(
        this as LxReactive,
        _LevitReactiveCore.listenerContext,
      );
    }
  }

  /// Removes a listener.
  void removeListener(void Function() listener) {
    if (_disposed) return;

    var removed = false;
    if (_singleListener != null) {
      if (_singleListener == listener) {
        _singleListener = null;
        removed = true;
      }
    } else {
      final listeners = _setListeners;
      if (listeners != null && listeners.remove(listener)) {
        // An in-flight dispatch keeps its local snapshot. Release the field
        // immediately so a quiet source cannot retain a detached listener.
        _notifySnapshot = null;
        removed = true;
        if (listeners.length == 1) {
          _singleListener = listeners.first;
          _setListeners = null;
        }
      }
    }

    // Listener middleware receives context for diagnostics/monitoring.
    if (removed &&
        LevitReactiveMiddleware._hasListenerMiddlewares &&
        this is LxReactive) {
      _LevitReactiveMiddlewareChain.applyOnListenerRemove(
        this as LxReactive,
        _LevitReactiveCore.listenerContext,
      );
    }
  }

  /// Notifies all listeners of a change.
  void notify() => _notifyCore();

  void _notifyCore() {
    if (_disposed) return;
    if (_LevitReactiveCore._zonedDelivery) {
      // Only this zone's open batch can defer delivery. Forcing unrelated
      // writes through the propagation queue would coalesce nested writes.
      final asyncBatch = _LevitReactiveCore._asyncBatchDepth > 0
          ? _LevitReactiveCore._currentAsyncBatch
          : null;
      if (asyncBatch != null) {
        _touchOnNotify();
        asyncBatch.notifiers.add(this);
        return;
      }
      // A queued delivery is marked when its batch or propagation starts.
      if (_LevitReactiveCore._fastNotify &&
          hasListener &&
          _LevitReactiveCore._deliverTriggered(_notifyCore)) {
        return;
      }
    }
    _touchOnNotify();

    // Fast path for zero-listener and bounded single-listener notifications.
    if (_LevitReactiveCore._fastNotify) {
      final listener = _singleListener;
      if (listener == null) {
        if (_setListeners == null) return;
      } else if (_LevitReactiveCore._directNotifyDepth <
          _LevitReactiveCore._maxDirectNotifyDepth) {
        _LevitReactiveCore._directNotifyDepth++;
        try {
          if (LevitReactiveMiddleware._hasErrorMiddlewares) {
            try {
              listener();
            } catch (e, s) {
              _observeListenerError(e, s);
              if (!LevitReactiveMiddleware._hasErrorHandlers) rethrow;
            }
          } else {
            listener();
          }
        } finally {
          _LevitReactiveCore._directNotifyDepth--;
        }
        return;
      }
    }

    // Sync batch context coalesces repeated notifications per notifier.
    if (_LevitReactiveCore._batchDepth > 0) {
      _LevitReactiveCore._enqueueBatched(this);
      return;
    }

    // During propagation, enqueue once to avoid duplicate reactive updates.
    if (_LevitReactiveCore._isPropagating) {
      if (!_isPendingPropagate) {
        _isPendingPropagate = true;
        _LevitReactiveCore._propagationQueue.add(this);
      }
      return;
    }

    // Start iterative propagation cycle.
    _LevitReactiveCore._isPropagating = true;
    _LevitReactiveCore._updateFastNotify();
    try {
      Object? firstError;
      StackTrace? firstStack;
      try {
        _notifyListeners();
      } catch (error, stack) {
        firstError = error;
        firstStack = stack;
      }

      // A failing listener does not strand the notifiers still queued; the
      // drain resumes and the first error is rethrown once it finishes.
      final queue = _LevitReactiveCore._propagationQueue;
      while (true) {
        try {
          for (var notifier = queue.removeFirst();
              notifier != null;
              notifier = queue.removeFirst()) {
            notifier._isPendingPropagate = false; // Clear before processing
            notifier._propagateNotify();
          }
          break;
        } catch (error, stack) {
          if (firstError == null) {
            firstError = error;
            firstStack = stack;
          } else {
            _reportFurtherListenerError(error, stack);
          }
        }
      }
      if (firstError != null) {
        Error.throwWithStackTrace(firstError, firstStack!);
      }
    } finally {
      _LevitReactiveCore._isPropagating = false;
      _LevitReactiveCore._updateFastNotify();
      _LevitReactiveCore._propagationQueue.clear();
    }
  }

  /// Queues this notifier behind the update being delivered, or returns
  /// `false` when no synchronous batch or propagation is running.
  bool _enqueueDuringUpdate() {
    if (_LevitReactiveCore._batchDepth > 0) {
      _LevitReactiveCore._enqueueBatched(this);
      return true;
    }
    if (_LevitReactiveCore._isPropagating) {
      if (!_isPendingPropagate) {
        _isPendingPropagate = true;
        _LevitReactiveCore._propagationQueue.add(this);
      }
      return true;
    }
    return false;
  }

  /// Hook invoked when dequeuing from batch or propagation queues.
  /// Overridden by [LxComputed] to run deferred eager recomputations in
  /// topological order.
  void _propagateNotify() => _notifyListeners();

  void _observeListenerError(Object error, StackTrace stack) =>
      _LevitReactiveMiddlewareChain.applyOnReactiveError(
        error,
        stack,
        this is LxReactive ? this as LxReactive : null,
      );

  void _notifyListeners() {
    if (_singleListener != null) {
      if (!LevitReactiveMiddleware._hasErrorMiddlewares) {
        _singleListener!();
        return;
      }
      try {
        _singleListener!();
      } catch (e, s) {
        _observeListenerError(e, s);
        if (!LevitReactiveMiddleware._hasErrorHandlers) rethrow;
      }
      return;
    }

    // Snapshot avoids concurrent modification while listeners mutate subscriptions.
    var snapshot = _notifySnapshot;
    if (snapshot == null) {
      final listeners = _setListeners;
      if (listeners == null || listeners.isEmpty) return;
      snapshot = listeners.toList(growable: false);
      _notifySnapshot = snapshot;
    }

    final length = snapshot.length;

    // Unless a middleware handles errors, the first failure reaches the writer.
    // One try around the loop keeps the common path free of per-listener cost.
    if (!LevitReactiveMiddleware._hasErrorHandlers) {
      var i = 0;
      try {
        for (; i < length; i++) {
          if (_disposed) return;
          snapshot[i]();
        }
      } catch (error, stack) {
        _observeListenerError(error, stack);
        // Deliver the remaining listeners before surfacing the failure.
        for (i++; i < length; i++) {
          if (_disposed) break;
          try {
            snapshot[i]();
          } catch (error, stack) {
            _observeListenerError(error, stack);
            _reportFurtherListenerError(error, stack);
          }
        }
        rethrow;
      }
      return;
    }

    // Error middleware path preserves loop continuity on listener failures.
    for (var i = 0; i < length; i++) {
      if (_disposed) break;
      try {
        snapshot[i]();
      } catch (e, s) {
        _observeListenerError(e, s);
      }
    }
  }

  /// Disposes the raw notifier synchronously.
  /// Clears all listeners and marks this notifier as disposed.
  ///
  /// [LxBase] and [LxReactive] subclasses override this method to run full
  /// asynchronous teardown (stream closure, binding cancellation, async drain,
  /// and [LevitReactiveMiddleware.onDispose]).
  FutureOr<void> dispose() {
    _disposeNotifier();
  }

  void _disposeNotifier() {
    _disposed = true;
    // A computed value has to run again without this input.
    if (this is! _EntryChannel) {
      _LevitReactiveCore._sourceClock = ++_LevitReactiveCore._clock;
    }
    _singleListener = null;
    _setListeners = null;
    _notifySnapshot = null;
  }

  /// Whether the notifier is disposed.
  bool get isDisposed => _disposed;

  int get _listenerCount =>
      _setListeners?.length ?? (_singleListener == null ? 0 : 1);

  /// Whether there are active listeners.
  bool get hasListener {
    return _singleListener != null ||
        (_setListeners != null && _setListeners!.isNotEmpty);
  }
}

/// Advanced SPI implementation base for reactive objects
/// (`package:levit_reactive/spi.dart`).
///
/// Intended for custom reactive primitives and runtime integrations rather than
/// application code. [LxBase] provides the core mechanics for value storage,
/// stream propagation, and middleware integration.
///
/// {@category SPI}
abstract class LxBase<T> extends LevitReactiveNotifier
    implements LxReactive<T> {
  static int _nextId = 0;

  /// A unique runtime identifier for this reactive instance.
  @override
  final int id = _nextId++;

  /// Exposes this reactive object as a read-only [LxReadable] view.
  ///
  /// Returns `this` statically typed as [LxReadable] with zero wrapper
  /// allocation and identical [id]/object identity, keeping mutations and
  /// disposal private inside a controller.
  LxReadable<T> get asReadable => this;

  String? _name;
  @override
  String? get name => _name;
  @override
  set name(String? value) {
    if (_name == value) return;
    _name = value;
    _notifyMetadata();
  }

  /// Custom equality function. When `null`, uses `==`.
  final bool Function(T previous, T current)? equals;

  /// Creates a reactive wrapper around [initial].
  ///
  /// - [onListen]: Called when the first listener or stream subscriber attaches.
  /// - [onCancel]: Called when the last listener and stream subscriber detach.
  /// - [name]: Optional descriptive name for debugging and monitoring.
  /// - [isSensitive]: When `true`, obfuscates values in logs and monitor
  ///   events from creation time (including initial `INIT` events).
  /// - [equals]: Optional custom equality predicate overriding `==`.
  LxBase(
    T initial, {
    this.onListen,
    this.onCancel,
    String? name,
    bool isSensitive = false,
    this.equals,
  })  : _value = initial,
        _name = name,
        _isSensitive = isSensitive {
    if (isSensitive && this is! _EntryChannel) _hasSensitiveSources = true;
    if (LevitReactiveMiddleware._hasInitMiddlewares) {
      _LevitReactiveMiddlewareChain.applyOnInit(this);
    }
  }

  /// Compares two values using the custom [equals] function or `==`.
  bool _isEqual(T a, T b) => equals != null ? equals!(a, b) : a == b;

  T _value;
  StreamController<T>? _controller;

  /// Called when the first listener (via [addListener] or [stream]) attaches.
  final void Function()? onListen;

  /// Called when the last listener (both direct and [stream]) detaches.
  final void Function()? onCancel;

  bool _isActive = false;

  String? _ownerId;
  @override
  String? get ownerId => _ownerId;
  @override
  set ownerId(String? value) {
    if (_ownerId == value) return;
    _ownerId = value;
    _notifyMetadata();
  }

  void _notifyMetadata() {
    for (final middleware in LevitReactiveMiddleware._middlewareSnapshot) {
      if (middleware is LevitReactiveMetadataObserver) {
        (middleware as LevitReactiveMetadataObserver).onReactiveMetadata(this);
      }
    }
  }

  bool _isSensitive = false;

  // Lets computed values skip looking for sensitive inputs until one exists.
  static bool _hasSensitiveSources = false;

  @override
  bool get isSensitive => _isSensitive;

  @override
  set isSensitive(bool value) {
    if (_isSensitive == value) return;
    _isSensitive = value;
    if (value) _hasSensitiveSources = true;
    _notifyMetadata();
  }

  void _protectedOnActive() {
    onListen?.call();
  }

  void _protectedOnInactive() {
    onCancel?.call();
  }

  void _checkActive() {
    final shouldBeActive = !isDisposed && hasListener;
    if (shouldBeActive && !_isActive) {
      _isActive = true;
      _protectedOnActive();
    } else if (!shouldBeActive && _isActive) {
      _isActive = false;
      _protectedOnInactive();
    }
  }

  @override
  T get value {
    if (_LevitReactiveCore._fastRead) return _value;

    final proxy = _LevitReactiveCore.proxy;
    if (proxy != null) {
      if (proxy is _DependencyTracker && proxy.takeExpected(this)) {
        return _value;
      }
      LxReactive resolved = this;
      if (proxy is LevitReactiveReadResolver) {
        resolved = (proxy as LevitReactiveReadResolver).resolveReactiveRead(
          this,
        );
      }
      if (!identical(resolved, this) && resolved is LxReactive<T>) {
        return resolved.value;
      }
      _reportRead(proxy, resolvedReactive: resolved);
    } else if (_LevitReactiveCore._asyncTrackerDepth > 0) {
      final zoneTracker =
          Zone.current[_LevitReactiveCore.asyncComputedTrackerZoneKey];
      if (zoneTracker is LevitReactiveObserver) {
        LxReactive resolved = this;
        if (zoneTracker is LevitReactiveReadResolver) {
          resolved = (zoneTracker as LevitReactiveReadResolver)
              .resolveReactiveRead(this);
        }
        if (!identical(resolved, this) && resolved is LxReactive<T>) {
          return resolved.value;
        }
        _reportRead(zoneTracker, resolvedReactive: resolved);
      }
    }
    return _value;
  }

  /// Notifies listeners without changing the value or triggering middlewares.
  ///
  /// Used by subclasses (like [LxComputed]) to propagate "dirty" state
  /// lazily without triggering a full value update cycle usually associated
  /// with middleware.
  @pragma('vm:prefer-inline')
  void _notifyListenersOnly() {
    if (_LevitReactiveCore._batchDepth > 0 &&
        _LevitReactiveCore._asyncBatchDepth == 0) {
      if (!isDisposed) {
        _touchOnNotify();
        _LevitReactiveCore._enqueueBatched(this);
      }
      return;
    }
    super.notify();
  }

  void _reportRead(
    LevitReactiveObserver observer, {
    LxReactive? resolvedReactive,
  }) {
    final trackedReactive = resolvedReactive ?? this;
    final LevitReactiveNotifier trackedNotifier =
        trackedReactive is LevitReactiveNotifier
            ? trackedReactive as LevitReactiveNotifier
            : this;

    if (identical(trackedReactive, _LevitReactiveCore._lastReportedReactive) &&
        identical(observer, _LevitReactiveCore._lastReportedObserver)) {
      return;
    }

    _LevitReactiveCore._lastReportedObserver = observer;
    _LevitReactiveCore._lastReportedReactive = trackedReactive;

    observer.addNotifier(trackedNotifier);

    // Reactive graph reporting is opt-in to avoid overhead by default.
    if (LevitReactiveMiddleware._hasGraphChangeMiddlewares) {
      observer.addReactive(trackedReactive);
    }
  }

  // Collections share this publication hook for whole-value writes, binding,
  // middleware restores, and explicit refresh.
  void _publishMutation() => super.notify();

  // Computed values hold back a value produced by a read until its
  // notification is due.
  void _emitToStream() => _controller?.add(_value);

  /// Internal setter for subclasses (Computed, etc.)
  void _setValueInternal(T val, {bool notifyListeners = true}) {
    if (isDisposed) return;
    final recordBatch = LevitReactiveMiddleware._hasBatchMiddlewares &&
        _LevitReactiveCore.isBatching;
    // Fast path bypasses middleware interception.
    if (LevitReactiveMiddleware.bypassMiddleware ||
        (!LevitReactiveMiddleware._hasSetMiddlewares && !recordBatch)) {
      if (_isEqual(_value, val)) return;
      _value = val;
      _touch();
      if (_controller != null) _emitToStream();
      if (notifyListeners) {
        _publishMutation();
      }
      return;
    }

    // Keep the restore and setter closures off the ordinary write path.
    _setWithMiddleware(val, notifyListeners);
  }

  void _setWithMiddleware(T val, bool notifyListeners) {
    // Slow path builds change payload for middleware and time-travel hooks.
    if (_isEqual(_value, val)) return;

    final oldValue = _value;

    final change = LevitReactiveChange<T>(
      valueType: T,
      oldValue: oldValue,
      newValue: val,
      stackTrace:
          _LevitReactiveCore.captureStackTrace ? StackTrace.current : null,
      restore: (v) {
        if (isDisposed) return;
        _value = v;
        _touch();
        _emitToStream();
        if (notifyListeners) {
          _publishMutation();
        }
      },
    );

    // Centralized setter reused by middleware wrappers.
    void performSet(T v) {
      if (isDisposed) return;
      _value = v;
      _touch();
      _emitToStream();
      if (notifyListeners) {
        _publishMutation();
      }
      // Batch middleware expects all writes to be recorded with shared batch id.
      if (_LevitReactiveCore.isBatching) {
        _LevitReactiveCore._recordBatchEntry(this, change);
      }
    }

    if (!LevitReactiveMiddleware._hasSetMiddlewares) {
      performSet(val);
      return;
    }

    final wrapped = _LevitReactiveMiddlewareChain.applyOnSet<T>(
      performSet,
      this,
      change,
    );
    wrapped(val);
  }

  @override
  Stream<T> get stream {
    if (_controller == null && (isDisposed || _closeFuture != null)) {
      return Stream<T>.empty();
    }
    _controller ??= StreamController<T>.broadcast(
      onListen: () => _checkActive(),
      onCancel: () => _checkActive(),
    );
    return _controller!.stream;
  }

  /// Whether there are active listeners.
  @override
  bool get hasListener {
    return (_controller?.hasListener ?? false) || super.hasListener;
  }

  /// Whether there are active stream listeners.
  bool get _hasStreamListener {
    return _controller?.hasListener ?? false;
  }

  /// Hook for subclasses to clean up binding resources during [dispose].
  /// Overridden by [LxVar] and precise collections.
  FutureOr<void> _cleanupBinding() {}

  Future<void>? _closeFuture;

  /// Disposes synchronously when possible, returning `null` if finished or a
  /// [Future] when asynchronous cleanup is required.
  FutureOr<void> _closeSyncOrAsync() {
    if (_closeFuture != null) return _closeFuture!;
    if (_controller == null &&
        onCancel == null &&
        (LevitReactiveMiddleware.bypassMiddleware ||
            !LevitReactiveMiddleware._hasDisposeMiddlewares)) {
      super._disposeNotifier();
      AsyncError? bindingFailure;
      FutureOr<void> binding;
      try {
        binding = _cleanupBinding();
      } catch (e, s) {
        bindingFailure = AsyncError(e, s);
        binding = null;
      }
      if (binding is! Future) {
        _checkActive();
        if (bindingFailure != null) {
          return _closeFuture = Future<void>.error(
            LxCleanupException([bindingFailure]),
            bindingFailure.stackTrace,
          );
        }
        _closeFuture = Future<void>.value();
        return null;
      }
      final completion = Completer<void>();
      _closeFuture = completion.future;
      _checkActive();
      binding.then<void>(
        (_) => completion.complete(),
        onError: (Object e, StackTrace s) {
          completion.completeError(LxCleanupException([AsyncError(e, s)]), s);
        },
      );
      return _closeFuture!;
    }
    return _closeFull();
  }

  /// Stops observation immediately, then drains binding and stream cleanup.
  /// Middleware failures cannot skip cleanup; all failures are reported together
  /// after every cleanup attempt finishes.
  @override
  Future<void> dispose() {
    final result = _closeSyncOrAsync();
    if (result is Future<void>) return result;
    return _closeFuture!;
  }

  Future<void> _closeFull() {
    final completion = Completer<void>();
    _closeFuture = completion.future;
    List<Future<void>>? pending;
    List<AsyncError>? failures;
    void attempt(FutureOr<void> Function() action) {
      try {
        final result = action();
        if (result is Future) {
          (pending ??= []).add(
            result.then<void>(
              (_) {},
              onError: (Object e, StackTrace s) {
                (failures ??= []).add(AsyncError(e, s));
              },
            ),
          );
        }
      } catch (e, s) {
        (failures ??= []).add(AsyncError(e, s));
      }
    }

    var released = false;
    void release() {
      if (released) return;
      released = true;
      // Stop synchronous observers before awaiting stream cancellation.
      super._disposeNotifier();
      attempt(_cleanupBinding);
      attempt(() => _controller?.close());
      attempt(_checkActive);
    }

    try {
      if (LevitReactiveMiddleware.bypassMiddleware ||
          !LevitReactiveMiddleware._hasDisposeMiddlewares) {
        release();
      } else {
        _LevitReactiveMiddlewareChain.applyOnDispose(release, this)();
      }
    } catch (error, stackTrace) {
      (failures ??= []).add(AsyncError(error, stackTrace));
    } finally {
      release();
    }
    void finish() {
      if (failures == null) {
        completion.complete();
      } else {
        completion.completeError(LxCleanupException(failures!));
      }
    }

    if (pending case final operations?) {
      Future.wait(operations).then((_) => finish());
    } else {
      finish();
    }
    return _closeFuture!;
  }

  /// Functor-like call to get value.
  T call() {
    return value;
  }

  /// Triggers a notification without changing the value.
  ///
  /// This also triggers middleware hooks to ensure mutations are tracked.
  @override
  void refresh() {
    if (isDisposed) return;
    final recordBatch = LevitReactiveMiddleware._hasBatchMiddlewares &&
        _LevitReactiveCore.isBatching;
    // Refresh fast path without middleware interception.
    if (LevitReactiveMiddleware.bypassMiddleware ||
        (!LevitReactiveMiddleware._hasSetMiddlewares && !recordBatch)) {
      _controller?.add(_value);
      _publishMutation();
      return;
    }

    // Refresh middleware path emits a synthetic change event.
    final change = LevitReactiveChange<T>(
      valueType: T,
      oldValue: _value,
      newValue: _value,
      stackTrace:
          _LevitReactiveCore.captureStackTrace ? StackTrace.current : null,
      restore: (v) {
        _value = v;
        _controller?.add(_value);
        _publishMutation();
      },
    );

    void performRefresh(T v) {
      _controller?.add(
        v,
      ); // Uses v in case middleware modified it (unlikely for refresh but consistent)
      _publishMutation();
      if (_LevitReactiveCore.isBatching) {
        _LevitReactiveCore._recordBatchEntry(this, change);
      }
    }

    if (!LevitReactiveMiddleware._hasSetMiddlewares) {
      performRefresh(_value);
      return;
    }

    final wrapped = _LevitReactiveMiddlewareChain.applyOnSet<T>(
      performRefresh,
      this,
      change,
    );
    wrapped(_value);
  }

  /// Alias for [refresh].
  @override
  void notify() => refresh();

  @override
  void addListener(void Function() listener) {
    try {
      super.addListener(listener);
    } finally {
      _checkActive();
    }
  }

  @override
  void removeListener(void Function() listener) {
    try {
      super.removeListener(listener);
    } finally {
      _checkActive();
    }
  }

  @override
  String toString() => isSensitive ? '***' : _value.toString();

  /// Whether the reactive object has been closed/disposed.
  @override
  bool get isDisposed => super.isDisposed;
}

/// A standard context descriptor for reactive listeners.
///
/// Used by [LevitReactiveMiddleware] and [LxSpi] to identify who is listening
/// to a reactive variable.
///
/// {@category Middleware & Monitoring}
class LxListenerContext {
  /// The string representation of the listener's runtime type.
  final String type;

  /// Caller-provided identifier for the listener (typically `identityHashCode`,
  /// or `0` when bound via [LxSpi.runWithOwner]).
  final int id;

  /// Additional metadata or payload for the listener.
  final Object? data;

  /// Creates a standard listener context.
  const LxListenerContext({required this.type, required this.id, this.data});

  /// Serializes the context to a JSON map.
  Map<String, dynamic> toJson() => {'type': type, 'id': id, 'data': data};

  @override
  String toString() => 'LxContext(type: $type, id: $id, data: $data)';
}

/// Derives an independently owned selector from an observation-only source.
///
/// {@category Reactive State}
extension LxReadableSelection<T> on LxReadable<T> {
  /// Creates an eager, `staticDeps: true` [LxComputed] projecting this source
  /// through [selector].
  ///
  /// [selector] should be a pure projection of `value`; because `staticDeps`
  /// is `true`, conditional reads of other reactive sources inside [selector]
  /// are not re-tracked dynamically.
  ///
  /// The caller owns the returned [LxComputed] and must `own(...)` or call
  /// [LxReactive.dispose] when no longer needed.
  LxComputed<R> select<R>(R Function(T value) selector) =>
      LxComputed(() => selector(value), staticDeps: true, eager: true);
}
