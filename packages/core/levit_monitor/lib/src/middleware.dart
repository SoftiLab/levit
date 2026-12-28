part of 'monitor_library.dart';

/// The foundational middleware that connects the Levit ecosystem to the monitor.
///
/// [LevitMonitorMiddleware] implements the necessary middleware interfaces to
/// intercept and capture lifecycle events from across the entire framework.
/// It acts as the bridge between internal state transitions and the external
/// [LevitTransport].
///
/// ```dart
/// final middleware = LevitMonitorMiddleware(
///   transport: LevitConsoleTransport(),
///   historyCapacity: 200,
/// )..enable();
/// // Later:
/// await middleware.close();
/// ```
///
/// {@category SPI}
class LevitMonitorMiddleware
    implements
        LevitReactiveMiddleware,
        LevitScopeMiddleware,
        LevitDependencyInitObserver,
        LevitScopeProgressObserver,
        LevitReactiveErrorObserver,
        LevitReactiveMetadataObserver {
  bool _enabled = false;

  /// A session identifier generated at initialization to correlate events
  /// within a single application run.
  late final String sessionId;

  /// Whether to capture stack traces on state-change events and include error
  /// stack traces on reactive-error events.
  bool includeStackTrace;

  /// The primary destination for captured events.
  ///
  /// Prefer [updateTransport] rather than direct assignment so pending events
  /// flush and the previous transport closes cleanly.
  LevitTransport transport;

  final LevitStateSnapshot _stateSnapshot;
  // Batch summaries can repeat writes already streamed individually, including
  // in enclosing async batches. The weak keys expire with the runtime changes.
  final _batchWrites = Expando<LevitEventEnvelope>();
  Expando<bool>? _failedBatchWrites;
  final _redactedThrough = Expando<int>();
  final _redactPrevious = Expando<bool>();

  /// Maximum number of buffered outbound events before dropping oldest entries.
  final int maxPendingEvents;
  final ListQueue<LevitFrozenMonitorEvent> _pending = ListQueue();
  final List<AsyncError> _failures = [];
  final List<Future<void>> _subscriptionCleanup = [];
  StreamSubscription<void>? _connectSubscription;
  Future<void>? _pumping;
  Future<void>? _closeFuture;
  Future<void> _transition = Future.value();
  bool _closed = false;
  bool _paused = false;
  int _droppedEvents = 0;
  int _listenerErrors = 0;

  /// Total events dropped by this middleware buffer and [transport].
  int get droppedEvents => _droppedEvents + transport.droppedEvents;

  /// Number of frozen events currently queued for delivery to [transport].
  int get pendingEvents => _pending.length;

  /// Bounded unmodifiable history of captured [LevitEventEnvelope]s.
  List<LevitEventEnvelope> get history => _stateSnapshot.events;

  /// Immutable JSON-only snapshot of current scopes, dependencies, variables,
  /// and task trees.
  Map<String, dynamic> get snapshot => LevitEventEnvelope({
        'sessionId': sessionId,
        'seq': 0,
        'type': 'snapshot',
        'category': 'snapshot',
        ..._stateSnapshot.toJson(),
        'droppedEvents': droppedEvents,
      }).data;

  /// Creates a monitor middleware targeting [transport] (defaults to
  /// [LevitConsoleTransport]).
  ///
  /// Throws a [RangeError] if [maxPendingEvents] < 1 or [historyCapacity] < 0.
  LevitMonitorMiddleware({
    LevitTransport? transport,
    this.includeStackTrace = false,
    String? sessionId,
    this.maxPendingEvents = 1024,
    int historyCapacity = 0,
  })  : transport = transport ?? LevitConsoleTransport(),
        _stateSnapshot = LevitStateSnapshot(maxEvents: historyCapacity) {
    if (maxPendingEvents < 1) {
      throw RangeError.value(maxPendingEvents, 'maxPendingEvents');
    }
    this.sessionId = sessionId ?? _generateSessionId();
  }

  void Function()? _stopObservingCleanup;

  void _onCleanup(LevitController owner, LxReactive resource, bool registered) {
    final model = _stateSnapshot.variables[resource.id];
    // Never resurrect a disposed, filtered or evicted variable.
    if (model == null) return;
    if (!registered && !identical(model._cleanupOwner?.target, owner)) return;
    final path = registered ? owner.ownerPath : null;
    if (registered &&
        identical(model._cleanupOwner?.target, owner) &&
        path == model.cleanupOwnerId) {
      return;
    }
    final event = _addToBuffer(LevitReactiveMetadataEvent._cleanup(
      sessionId: sessionId,
      reactive: resource,
      cleanupOwnerId: path,
    ));
    if (event != null) {
      model._cleanupOwner = registered ? WeakReference(owner) : null;
      if (_inferNames) {
        model._fieldHash = registered ? identityHashCode(resource) : null;
      }
    }
  }

  static const _inferNames = bool.fromEnvironment('LEVIT_INFER_NAMES') &&
      !bool.fromEnvironment('dart.vm.product') &&
      !bool.fromEnvironment('dart.vm.profile');

  /// Internal, unstable VM-only inspection hints, never included in telemetry.
  /// Opt in at compile time with LEVIT_INFER_NAMES. Hashes are only hints,
  /// scoped to an owner. Ambiguous matches must be discarded by the client.
  static Map<Object, Map<int, int>> debugFieldOwners() {
    final owners = Map<Object, Map<int, int>>.identity();
    final state = LevitMonitor._middleware?._stateSnapshot;
    if (!_inferNames || state == null) return owners;
    for (final model in state.variables.values) {
      final owner = model._cleanupOwner?.target;
      final hash = model._fieldHash;
      if (hash == null || owner == null || owner.isClosed) continue;
      if (owners.length >= 64 && !owners.containsKey(owner)) continue;
      final fields = owners.putIfAbsent(owner, () => {});
      fields[hash] = fields.containsKey(hash) ||
              model.name != '?' ||
              model.isSensitive ||
              model.ownerId != model.cleanupOwnerId
          ? -1
          : model.id;
    }
    for (final fields in owners.values) {
      fields.removeWhere((_, id) => id < 0);
    }
    owners.removeWhere((_, fields) => fields.isEmpty);
    return owners;
  }

  /// Registers this middleware on `Levit` state and DI channels and subscribes
  /// to [LevitTransport.onConnect].
  ///
  /// Idempotent; throws a [StateError] if already closed.
  void enable() {
    if (_closed) throw StateError('Monitor is closed.');
    if (_enabled) return;
    Levit.addStateMiddleware(this);
    Levit.addDependencyMiddleware(this);
    _stopObservingCleanup = LevitAutoLinkSpi.observeCleanup(_onCleanup);
    _enabled = true;
    _listenForConnect();
  }

  void _listenForConnect() {
    _connectSubscription = transport.onConnect.listen(
      (_) => _sendSnapshot(),
      onError: (Object error, StackTrace stack) => _recordFailure(error, stack),
    );
  }

  void _sendSnapshot() {
    if (_closed) return;
    // A reconnect snapshot replaces remote state. Older queued deltas would
    // corrupt that state if replayed afterwards, so account for and discard them.
    _droppedEvents += _pending.length;
    _pending.clear();
    _enqueue(
      LevitSnapshotEvent(
        sessionId: sessionId,
        state: {
          ..._stateSnapshot._serialize(reconnect: true),
          'droppedEvents': droppedEvents,
          'snapshotKind': 'reconnect',
          'historyComplete': false,
        },
      ).freeze(),
    );
  }

  /// Unregisters this middleware from `Levit` channels and cancels the
  /// `onConnect` subscription without closing [transport].
  void disable() {
    if (!_enabled) return;
    _stopObservingCleanup?.call();
    _stopObservingCleanup = null;
    _enabled = false;
    Levit.removeStateMiddleware(this);
    Levit.removeDependencyMiddleware(this);
    final subscription = _connectSubscription;
    _connectSubscription = null;
    if (subscription != null) {
      late final Future<void> cleanup;
      cleanup = Future<void>.sync(subscription.cancel)
          .catchError(
            (Object error, StackTrace stack) => _recordFailure(error, stack),
          )
          .whenComplete(() => _subscriptionCleanup.remove(cleanup));
      _subscriptionCleanup.add(cleanup);
    }
  }

  /// Serializes replacing [transport] and/or updating [includeStackTrace].
  ///
  /// Returns without closing or replacing when [transport] is `null` or
  /// identical to the current transport. Otherwise flushes and closes the
  /// previous transport, re-subscribes to `onConnect`, emits a reconnect
  /// snapshot to the new transport, and throws [LevitMonitorException] if any
  /// delivery or cleanup step failed. Throws a [StateError] if already closed.
  Future<void> updateTransport({
    LevitTransport? transport,
    bool? includeStackTrace,
  }) {
    final operation = _transition.then((_) async {
      if (_closed) throw StateError('Monitor is closed.');
      if (includeStackTrace != null) this.includeStackTrace = includeStackTrace;
      if (transport == null || identical(transport, this.transport)) return;
      try {
        await _flushQueue();
      } catch (_) {
        /* Failure is retained; still release the old transport. */
      }
      _paused = true;
      try {
        try {
          await _connectSubscription?.cancel();
        } catch (error, stack) {
          _recordFailure(error, stack);
        }
        _connectSubscription = null;
        try {
          await this.transport.close();
        } catch (error, stack) {
          _recordFailure(error, stack);
        }
        this.transport = transport;
        if (_enabled) _listenForConnect();
      } finally {
        _paused = false;
        _sendSnapshot();
      }
      await _flushQueue();
    });
    _transition = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    return operation;
  }

  static final Random _sessionRandom = Random.secure();
  static String _generateSessionId() {
    // Use a literal because JavaScript shifts truncate to 32 bits.
    const uint32Range = 0x100000000;
    final buffer = StringBuffer();
    for (var i = 0; i < 4; i++) {
      buffer.write(
        _sessionRandom.nextInt(uint32Range).toRadixString(16).padLeft(8, '0'),
      );
    }
    return buffer.toString();
  }

  void _recordFailure(Object error, StackTrace stack) {
    if (_failures.length < 32) _failures.add(AsyncError(error, stack));
  }

  LevitEventEnvelope? _addToBuffer(LevitMonitorEvent event,
      {bool captureForBatch = false}) {
    if (_closed || !_enabled) return null;
    var publish = false;
    try {
      publish = LevitMonitor.shouldProcess(event);
    } catch (error, stack) {
      // This runs inside application writes. A broken filter must not break
      // them, and must not let through what it was meant to hold back.
      _droppedEvents++;
      _recordFailure(error, stack);
      return null;
    }
    if (!publish && !captureForBatch) return null;
    try {
      final frozen = event.freeze();
      if (publish) {
        _stateSnapshot.applyEnvelope(frozen.envelope);
        _enqueue(frozen);
      }
      return frozen.envelope;
    } catch (error, stack) {
      _droppedEvents++;
      _recordFailure(error, stack);
      return null;
    }
  }

  void _enqueue(LevitFrozenMonitorEvent event) {
    if (_pending.length == maxPendingEvents) {
      _pending.removeFirst();
      _droppedEvents++;
    }
    _pending.add(event);
    _pump();
  }

  void _pump() {
    if (_pumping != null || _paused || _pending.isEmpty) return;
    final complete = Completer<void>();
    _pumping = complete.future;
    scheduleMicrotask(() async {
      try {
        while (!_paused && _pending.isNotEmpty) {
          final event = _pending.removeFirst();
          try {
            final target = transport;
            final pending = target is LevitWebSocketTransport &&
                    target.runtimeType == LevitWebSocketTransport &&
                    target.preferBinary
                ? target._send(event, _pending)
                : target.send(event);
            if (pending is Future<void>) await pending;
          } catch (error, stack) {
            _droppedEvents++;
            _recordFailure(error, stack);
          }
        }
      } finally {
        _pumping = null;
        complete.complete();
      }
    });
  }

  /// Awaits queued sends and the transport's own flush.
  ///
  /// Throws [LevitMonitorException] if any delivery, serialization, or
  /// transport failures have been recorded (up to 32 retained failures;
  /// retained failures persist across subsequent [flush] and [close] calls).
  Future<void> flush() async {
    await _transition;
    await _flushQueue();
  }

  Future<void> _flushQueue() async {
    while (!_paused && (_pumping != null || _pending.isNotEmpty)) {
      _pump();
      await _pumping;
    }
    try {
      await transport.flush();
    } catch (error, stack) {
      _recordFailure(error, stack);
    }
    if (_failures.isNotEmpty) throw LevitMonitorException(_failures);
  }

  // ---------------------------------------------------------------------------
  // Reactive Middleware Implementation
  // ---------------------------------------------------------------------------

  @override
  void onReactiveMetadata(LxReactive reactive) {
    if (reactive.isSensitive) {
      _redactPrevious[reactive] = true;
      _redactedThrough[reactive] = LevitMonitorEvent._nextSeq - 1;
      final reactiveId = reactive.id.toString();
      _stateSnapshot.scrubSensitiveReactive(reactiveId);
      if (_pending.isNotEmpty) {
        final scrubbed = ListQueue<LevitFrozenMonitorEvent>(_pending.length);
        for (final pending in _pending) {
          final nextEnvelope = _scrubEnvelopeForReactive(
            pending.envelope,
            reactiveId,
          );
          scrubbed.add(
            identical(nextEnvelope, pending.envelope)
                ? pending
                : LevitFrozenMonitorEvent._captured(
                    nextEnvelope,
                    pending.timestamp,
                  ),
          );
        }
        _pending
          ..clear()
          ..addAll(scrubbed);
      }
    }
    _addToBuffer(
      LevitReactiveMetadataEvent(sessionId: sessionId, reactive: reactive),
    );
  }

  @override
  late final LevitReactiveOnSet onSet = _onSet;

  void Function(dynamic) _onSet(
    void Function(dynamic) next,
    LxReactive reactive,
    LevitReactiveChange change,
  ) {
    void record(StackTrace? origin) {
      final event = LevitReactiveChangeEvent(
        sessionId: sessionId,
        reactive: reactive,
        change: change,
        stackTrace: origin,
      ).._redactOldValue = _redactPrevious[reactive] == true;
      if (event._redactOldValue && !reactive.isSensitive) {
        _redactPrevious[reactive] = null;
      }
      final batching = Levit.isBatching;
      final write = _addToBuffer(event, captureForBatch: batching);
      if (batching) {
        if (write == null) {
          // A failed capture must never fall back to the raw batch entry.
          (_failedBatchWrites ??= Expando<bool>())[change] = true;
        } else {
          _batchWrites[change] = write;
        }
      }
    }

    return (value) {
      final origin = includeStackTrace ? StackTrace.current : null;
      final listenerErrors = _listenerErrors;
      try {
        next(value);
      } catch (_) {
        // A failing listener means that the write happened. Without one,
        // another middleware rejected it.
        if (_listenerErrors != listenerErrors) record(origin);
        rethrow;
      }
      record(origin);
    };
  }

  @override
  late final LevitReactiveOnBatch onBatch = _onBatch;

  dynamic Function() _onBatch(
    dynamic Function() next,
    LevitReactiveBatch change,
  ) {
    return () {
      dynamic result;
      try {
        result = next();
      } catch (_) {
        _logBatch(change);
        rethrow;
      }
      if (change.isAsync && result is Future) {
        return result.whenComplete(() => _logBatch(change));
      }
      _logBatch(change);
      return result;
    };
  }

  void _logBatch(LevitReactiveBatch change) {
    final failed = _failedBatchWrites;
    if (failed != null && change.entries.any((e) => failed[e.$2] == true)) {
      // Keep the shared change intact for other middlewares.
      change = LevitReactiveBatch(
        [
          for (final entry in change.entries)
            if (failed[entry.$2] != true) entry
        ],
        batchId: change.batchId,
        isAsync: change.isAsync,
      );
    }
    final event = LevitReactiveBatchEvent(sessionId: sessionId, change: change)
      .._writes = _batchWrites
      .._redactedThrough = _redactedThrough;
    _addToBuffer(event);
  }

  @override
  late final void Function(LxReactive reactive) onInit = _onInit;

  void _onInit(LxReactive reactive) {
    if (reactive.isSensitive) _redactPrevious[reactive] = true;
    _addToBuffer(
      LevitReactiveInitEvent(sessionId: sessionId, reactive: reactive),
    );
  }

  @override
  late final LevitReactiveOnDispose onDispose = _onDispose;

  void Function() _onDispose(void Function() next, LxReactive reactive) {
    return () {
      next();
      _addToBuffer(
        LevitReactiveDisposeEvent(sessionId: sessionId, reactive: reactive),
      );
    };
  }

  @override
  late final void Function(LxReactive, List<LxReactive>) onGraphChange =
      _onGraphChange;

  void _onGraphChange(LxReactive computed, List<LxReactive> dependencies) {
    _addToBuffer(
      LevitReactiveGraphChangeEvent(
        sessionId: sessionId,
        reactive: computed,
        dependencies: dependencies,
      ),
    );
  }

  @override
  late final void Function(LxReactive reactive, LxListenerContext? context)
      startedListening = _startedListening;

  void _startedListening(LxReactive reactive, LxListenerContext? context) {
    _addToBuffer(
      LevitReactiveListenerAddedEvent(
        sessionId: sessionId,
        reactive: reactive,
        context: context,
      ),
    );
  }

  @override
  late final void Function(LxReactive reactive, LxListenerContext? context)
      stoppedListening = _stoppedListening;

  void _stoppedListening(LxReactive reactive, LxListenerContext? context) {
    _addToBuffer(
      LevitReactiveListenerRemovedEvent(
        sessionId: sessionId,
        reactive: reactive,
        context: context,
      ),
    );
  }

  @override
  late final void Function(Object error, StackTrace? stack, LxReactive? context)
      onReactiveError = _onReactiveError;

  void _onReactiveError(Object error, StackTrace? stack, LxReactive? reactive) {
    _listenerErrors++;
    _addToBuffer(
      LevitReactiveErrorEvent(
        sessionId: sessionId,
        reactive: reactive,
        error: error,
        stack: includeStackTrace ? stack : null,
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Scope Observer Implementation
  // ---------------------------------------------------------------------------

  @override
  void onScopeProgress(LevitScopeDescription description) {
    // Once a closing scope has no remaining work, its terminal disposal event
    // reports completion. Keep progress for live/closing owners with any work,
    // including unexpected terminal records that still contain owned resources.
    if ((description.isClosing || description.isDisposed) &&
        description.pendingInitializations == 0 &&
        description.ownedChildren.isEmpty &&
        description.registrations.isEmpty) {
      return;
    }
    final record = _ScopeProgressV1.encode(description);
    // Several lifecycle hooks can describe the same state (for example a
    // synchronous initializer followed by registration). Preserve every changed
    // snapshot, without serializing identical derived progress repeatedly.
    final previous = _stateSnapshot.scopes[description.id]?._wireProgress;
    if (_sameProgress(previous?._record, record)) return;
    _addToBuffer(_ScopeProgressEvent(sessionId: sessionId, scope: record));
  }

  static bool _sameProgress(Object? before, Object? after) {
    if (identical(before, after)) return true;
    if (before is List && after is List) {
      if (before.length != after.length) return false;
      for (var i = 0; i < before.length; i++) {
        if (!_sameProgress(before[i], after[i])) return false;
      }
      return true;
    }
    return before == after;
  }

  @override
  void onScopeCreate(int scopeId, String scopeName, int? parentScopeId) {
    _addToBuffer(
      LevitScopeCreateEvent(
        sessionId: sessionId,
        scopeId: scopeId,
        scopeName: scopeName,
        parentScopeId: parentScopeId,
      ),
    );
  }

  @override
  void onScopeDispose(int scopeId, String scopeName) {
    _addToBuffer(
      LevitScopeDisposeEvent(
        sessionId: sessionId,
        scopeId: scopeId,
        scopeName: scopeName,
      ),
    );
  }

  @override
  void onDependencyRegister(
    int scopeId,
    String scopeName,
    String key,
    LevitDependency info, {
    required String source,
    int? parentScopeId,
  }) {
    _addToBuffer(
      LevitDependencyRegisterEvent(
        sessionId: sessionId,
        scopeId: scopeId,
        scopeName: scopeName,
        key: key,
        info: info,
        source: source,
      ),
    );
  }

  @override
  void onDependencyResolve(
    int scopeId,
    String scopeName,
    String key,
    LevitDependency info, {
    required String source,
    int? parentScopeId,
  }) {
    _addToBuffer(
      LevitDependencyResolveEvent(
        sessionId: sessionId,
        scopeId: scopeId,
        scopeName: scopeName,
        key: key,
        info: info,
        source: source,
      ),
    );
  }

  @override
  void onDependencyDelete(
    int scopeId,
    String scopeName,
    String key,
    LevitDependency info, {
    required String source,
    int? parentScopeId,
  }) {
    _addToBuffer(
      LevitDependencyDeleteEvent(
        sessionId: sessionId,
        scopeId: scopeId,
        scopeName: scopeName,
        key: key,
        info: info,
        source: source,
      ),
    );
  }

  @override
  S Function() onDependencyCreate<S>(
    S Function() builder,
    LevitScope scope,
    String key,
    LevitDependency info,
  ) {
    return () {
      _addToBuffer(
        LevitDependencyInstanceCreateEvent(
          sessionId: sessionId,
          scopeId: scope.id,
          scopeName: scope.name,
          key: key,
          info: info,
        ),
      );
      return builder();
    };
  }

  @override
  void Function() onDependencyInit<S>(
    void Function() onInit,
    S instance,
    LevitScope scope,
    String key,
    LevitDependency info,
  ) =>
      onInit;

  @override
  void onDependencyInitResult(
    LevitScope scope,
    String key,
    LevitDependency info,
    LevitScopeDisposable? initialized, {
    required int ownedFactoryInstances,
  }) {
    _addToBuffer(initialized == null
        ? _DependencyInitFailedEvent(
            sessionId: sessionId,
            scopeId: scope.id,
            scopeName: scope.name,
            key: key,
            info: info,
            ownedInstances: ownedFactoryInstances,
          )
        : LevitDependencyInstanceReadyEvent(
            sessionId: sessionId,
            scopeId: scope.id,
            scopeName: scope.name,
            key: key,
            info: info,
            instance: initialized,
          ));
  }

  /// Stops event admission, drains queued delivery, cancels internal
  /// subscriptions, and releases transports.
  ///
  /// Idempotent: subsequent calls return the same completion [Future]. Throws
  /// [LevitMonitorException] if any recorded delivery, subscription, or close
  /// failures exist.
  Future<void> close() {
    if (_closeFuture != null) return _closeFuture!;
    disable();
    _closed = true;
    return _closeFuture = () async {
      await _transition;
      try {
        await flush();
      } catch (_) {
        /* Collected below; still attempt close. */
      }
      for (final cleanup in _subscriptionCleanup) {
        // disable records cancellation failures when adopting this Future.
        await cleanup;
      }
      try {
        await transport.close();
      } catch (error, stack) {
        _recordFailure(error, stack);
      }
      if (_failures.isNotEmpty) throw LevitMonitorException(_failures);
    }();
  }
}
