part of '../kit_library.dart';

/// Read-only reactive observation of one retained key in an [LxAsyncMap].
///
/// Implements [LxReadable] over [LxStatus] (`LxStatus<T>`), so it can be read inside
/// `LxComputed`, `LWatch`, `LWatch.value`, or `LWatch.status`.
///
/// {@category Tasks & Concurrency}
final class LxAsyncMapEntry<T> implements LxReadable<LxStatus<T>> {
  final _AsyncMapResource<T> _resource;
  LxAsyncMapEntry._(this._resource);
  int _operations = 0;
  Future<void>? _refresh;
  Future<T>? _refreshValue;

  /// Whether this entry currently has active listeners or observers.
  bool get isActive => _resource.isActive;

  /// Whether this entry has been retired or its owning map is disposing.
  bool get isDisposed => _resource.isClosed;

  /// Whether this entry is currently replacing its underlying producer.
  bool get isReplacing => _resource.isReplacing;

  @override
  int get id => _resource.id;

  /// The current [LxStatus] for this key.
  ///
  /// Exposes replacement errors as [LxError.fromPrevious] and in-flight
  /// replacements as [LxWaiting.fromPrevious] so UI can keep displaying the
  /// previous value. Throws a [StateError] if [isDisposed] is `true`.
  @override
  LxStatus<T> get value {
    if (isDisposed) throw StateError('Entry is disposed.');
    return _resource.readStatus();
  }

  @override
  void addListener(void Function() listener) => _resource.addListener(listener);
  @override
  void removeListener(void Function() listener) =>
      _resource.removeListener(listener);

  /// A broadcast [Stream] emitting status transitions for this key.
  ///
  /// Closes immediately if [isDisposed] is already `true`.
  @override
  Stream<LxStatus<T>> get stream => Stream.multi((output) {
        if (isDisposed) {
          output.closeSync();
          return;
        }
        // Sample the status at notification time, including the drain phase. An
        // asynchronous map of the raw producer stream would lose that transition.
        void publish() {
          if (!isDisposed) output.addSync(value);
        }

        addListener(publish);
        final lifetime = _resource.stream.listen(
          (_) {},
          onError: (Object _) {},
          onDone: output.closeSync,
        );
        output.onCancel = () {
          removeListener(publish);
          return lifetime.cancel();
        };
      }, isBroadcast: true);
}

/// Task-backed keyed asynchronous data cache with reactive per-key entries.
///
/// An existing entry never revalidates simply because a widget or observer
/// reads it. Call [fetch] to reuse fresh results or load stale ones, and
/// [refresh] to join pending work or force a reload.
///
/// Use `lxAsyncMap` for a controller-owned field. For a standalone map,
/// await [dispose] when done. To pass a custom `LevitTaskEngine` or
/// `LevitTaskCachePolicy`, import `package:levit_dart/tasks.dart` (or
/// `package:levit/tasks.dart` / `package:levit_flutter/tasks.dart`).
///
/// ```dart
/// import 'package:levit_dart/levit_dart.dart';
/// import 'package:levit_dart/utilities.dart';
///
/// class UsersController<User> extends LevitController {
///   UsersController(this.fetchUser);
///   final Future<User> Function(String id) fetchUser;
///
///   late final users = lxAsyncMap<String, User>(
///     (id, ctx) => fetchUser(id),
///     staleTime: const Duration(minutes: 5),
///     name: 'users',
///   );
///
///   LxStatus<User> statusFor(String id) => users[id];
///   Future<User> loadUser(String id) => users.fetch(id);
/// }
/// ```
///
/// {@category Tasks & Concurrency}
final class LxAsyncMap<K, T>
    implements LevitDisposable, LevitDrainable, LevitExecutionBoundary {
  final FutureOr<T> Function(K, LevitTaskContext) _load;
  final LevitTaskEngine _engine;
  final bool _ownsEngine;
  final DateTime Function() _now;

  /// Duration a successful entry remains fresh for [isFresh] and [fetch].
  final Duration staleTime;

  /// Delay before an unobserved entry is automatically retired.
  final Duration gracePeriod;

  /// Maximum number of unobserved entries retained before evicting the oldest.
  final int maxInactiveEntries;

  /// Optional retry policy applied to each key's load execution.
  final LevitRetryPolicy? retryPolicy;

  /// Optional per-key cache policy factory (see `tasks.dart`).
  final LevitTaskCachePolicy<T>? Function(K)? cachePolicy;

  /// Optional diagnostic label prefix for generated entry resources.
  final String? name;

  /// Optional formatter used with [name] to produce readable diagnostic labels.
  final String Function(K)? debugKey;

  /// Optional task metadata attached to every load this map submits.
  ///
  /// The same metadata applies to every key, through the initial fetch,
  /// refreshes and retries. Set `sensitive: true` to have task telemetry use
  /// opaque task and owner identifiers and redact producer values, retained
  /// results and errors in reactive monitoring from creation. Diagnostic
  /// names remain visible. Keep private keys out of [debugKey] and
  /// [LevitTaskMeta.debugName].
  final LevitTaskMeta? metadata;
  final _entries = LxSpi.createOwned(
    () => LxMap<K, LxAsyncMapEntry<T>>(isSensitive: true),
  );
  final _inactive =
      LinkedHashMap<K, ({LxAsyncMapEntry<T> entry, DateTime expiresAt})>();
  Timer? _graceTimer;
  K? _graceTimerKey;
  final _retiring = <Future<void>>{};
  final _producerExecutionIds = <String>{};
  final _failures = <LevitDisposalFailure>[];
  bool _closing = false, _disposed = false;
  Future<void>? _closingFuture;

  /// Creates a task-backed keyed async map using the given loader function.
  ///
  /// * [engine]: Optional shared task engine (from `tasks.dart`). When omitted,
  ///   this map creates and owns an internal engine (`maxConcurrent: 8`) that
  ///   disposes alongside this map.
  /// * [staleTime]: Freshness window for [fetch]. Defaults to 30 seconds.
  /// * [gracePeriod]: Retention delay after an entry loses all listeners.
  ///   Defaults to 30 seconds.
  /// * [maxInactiveEntries]: Maximum cached unobserved entries (must be >= 1).
  ///   Defaults to `128`.
  /// * [retryPolicy]: Optional [LevitRetryPolicy] for failed loads.
  /// * [cachePolicy]: Optional per-key `LevitTaskCachePolicy` factory.
  /// * [name] / [debugKey]: Optional diagnostic naming hooks. Without
  ///   [debugKey], entry labels use a hash of the key rather than the key.
  /// * [metadata]: Optional [LevitTaskMeta] for every load. Defaults to
  ///   `null`, which keeps the engine's default metadata.
  /// * [now]: Optional clock override for deterministic testing.
  ///
  /// Throws a [RangeError] if [maxInactiveEntries] < 1 or an [ArgumentError]
  /// if [staleTime] or [gracePeriod] is negative.
  LxAsyncMap(
    this._load, {
    LevitTaskEngine? engine,
    this.staleTime = const Duration(seconds: 30),
    this.gracePeriod = const Duration(seconds: 30),
    this.maxInactiveEntries = 128,
    this.retryPolicy,
    this.cachePolicy,
    this.name,
    this.debugKey,
    this.metadata,
    DateTime Function()? now,
  })  : _engine = engine ?? LevitTaskEngine(maxConcurrent: 8),
        _ownsEngine = engine == null,
        _now = now ?? DateTime.now {
    if (maxInactiveEntries < 1) {
      throw RangeError.value(maxInactiveEntries, 'maxInactiveEntries');
    }
    if (gracePeriod.isNegative || staleTime.isNegative) {
      throw ArgumentError('Durations must be nonnegative.');
    }
  }

  /// Whether disposal of this map has started.
  bool get isClosing => _closing;

  /// Whether disposal of this map has completed.
  bool get isDisposed => _disposed;

  /// The number of currently retained entries (active and inactive).
  ///
  /// Reactive read: accessing [length] inside a tracking context (such as
  /// `LxComputed` or `LWatch`) subscribes to entry additions and evictions.
  int get length => _entries.length;

  /// An unmodifiable snapshot of currently retained keys.
  ///
  /// Reactive read: accessing [keys] inside a tracking context subscribes to
  /// entry additions and evictions.
  Iterable<K> get keys => List<K>.unmodifiable(_entries.keys);

  /// Whether [key] currently has a retained entry.
  ///
  /// Reactive read: accessing [containsKey] inside a tracking context
  /// subscribes to entry additions and evictions.
  bool containsKey(K key) => _entries.containsKey(key);

  /// Returns the existing entry for [key] without tracking dependencies or
  /// triggering a load, or `null` if absent.
  LxAsyncMapEntry<T>? peek(K key) => Lx.untracked(() => _entries[key]);

  /// Acquires [entry] for [key] (starting an initial load if absent) and reads
  /// its reactive [LxStatus].
  LxStatus<T> operator [](K key) => entry(key).value;

  String? _label(K key) {
    if (name == null) return null;
    try {
      return '$name[${debugKey?.call(key) ?? key.hashCode.toUnsigned(32).toRadixString(16)}]';
    } catch (_) {
      return '$name[key]';
    }
  }

  void _open() {
    if (_closing) throw StateError('Async map is closing.');
  }

  void _releaseProducer(_AsyncProducer<T> producer) {
    _producerExecutionIds.remove(producer.execution.executionId);
  }

  LxAsyncMapEntry<T> _acquire(K key, {bool pin = false}) {
    _open();
    var item = peek(key);
    if (item != null) {
      if (pin) item._operations++;
      if (!item.isActive || _inactive.containsKey(key)) {
        _touch(key, item);
      }
      return item;
    }
    late final _AsyncMapResource<T> resource;
    resource = _AsyncMapResource(
      () {
        final job = _engine.submit(
          (ctx) => _load(key, ctx),
          group: _engine.rootGroup,
          retryPolicy: retryPolicy,
          cachePolicy: cachePolicy?.call(key),
          metadata: metadata,
        );
        final producer = _AsyncProducer<T>._(
          job,
          _releaseProducer,
          _now,
          resource.lastValue,
          isSensitive: metadata?.sensitive ?? false,
        );
        _producerExecutionIds.add(job.executionId);
        return producer;
      },
      name: _label(key),
      ownerId: _entries.ownerId,
      onActivityChanged: (_) {
        if (item != null) _touch(key, item);
      },
    );
    item = LxAsyncMapEntry._(resource);
    if (pin) item._operations++;
    _entries[key] = item;
    try {
      Lx.untracked(() => resource.value);
    } catch (_) {
      /* The entry exposes initial construction failure as LxError. */
    }
    _touch(key, item);
    return item;
  }

  /// Returns the stable [LxAsyncMapEntry] for [key], creating it and
  /// starting its initial load if not yet retained.
  ///
  /// Throws a [StateError] if this map is closing or disposed.
  LxAsyncMapEntry<T> entry(K key) => _acquire(key);

  void _removeInactive(K key) {
    final removed = _inactive.remove(key);
    if (removed != null && _graceTimer != null && _graceTimerKey == key) {
      _graceTimer!.cancel();
      _graceTimer = null;
      _graceTimerKey = null;
      _armGraceTimer();
    }
  }

  void _armGraceTimer() {
    if (_closing || _graceTimer != null || _inactive.isEmpty) return;
    final head = _inactive.entries.first;
    final remaining = head.value.expiresAt.difference(_now());
    _graceTimerKey = head.key;
    _graceTimer = Timer(
      remaining.isNegative ? Duration.zero : remaining,
      _onGraceTick,
    );
  }

  void _onGraceTick() {
    _graceTimer = null;
    _graceTimerKey = null;
    if (_closing || _inactive.isEmpty) return;
    final now = _now();
    // Always retire at least the armed head; also drain any already-due peers.
    final head = _inactive.entries.first;
    _retire(head.key, head.value.entry).ignore();
    while (_inactive.isNotEmpty &&
        !_inactive.entries.first.value.expiresAt.isAfter(now)) {
      final due = _inactive.entries.first;
      _retire(due.key, due.value.entry).ignore();
    }
    _armGraceTimer();
  }

  void _touch(K key, LxAsyncMapEntry<T> item) {
    if (_closing || !identical(peek(key), item)) return;
    _removeInactive(key);
    if (!item.isActive && item._operations == 0) {
      _inactive[key] = (
        entry: item,
        expiresAt: _now().add(gracePeriod),
      );
      _armGraceTimer();
    }
    while (_inactive.length > maxInactiveEntries) {
      final oldest = _inactive.entries.first;
      _retire(oldest.key, oldest.value.entry).ignore();
    }
  }

  /// Whether [key] currently holds a successful result strictly younger than
  /// [staleTime] (`now - succeededAt < staleTime`).
  ///
  /// Non-reactive read (uses `Lx.untracked`): does not register a reactive
  /// dependency or start a load if [key] is absent.
  bool isFresh(K key) {
    final item = peek(key);
    if (item == null || item.isDisposed) return false;
    final frame = Lx.untracked(() => item._resource._state.value);
    if (frame.replacing ||
        frame.failure != null ||
        !frame.hasData ||
        frame.data is! LxSuccess<T>) {
      return false;
    }
    final stamp = item._resource.producer.succeededAt;
    return stamp != null && _now().difference(stamp) < staleTime;
  }

  /// Resolves the value for [key], reusing a fresh cached result or joining an
  /// in-flight refresh when available, and otherwise reloading it.
  ///
  /// Throws a [StateError] if called from inside a loader of this map or when
  /// this map is closing.
  Future<T> fetch(K key) async {
    assertCanDispose();
    final creating = peek(key) == null;
    final item = _acquire(key, pin: true);
    try {
      if (creating && item._resource.refreshError != null) item._resource.value;
      if (item._refreshValue case final pending?) {
        return await pending;
      }
      if (!isFresh(key)) {
        _refreshEntry(key, item);
        return await item._refreshValue!;
      }
      return await item._resource.producer.wait;
    } finally {
      item._operations--;
      _touch(key, item);
    }
  }

  /// Joins any pending refresh for [key] or replaces the completed producer
  /// and awaits its new result.
  ///
  /// Throws a [StateError] if called from inside a loader of this map or when
  /// this map is closing, and throws [LxCancelledException] if closed while
  /// refreshing.
  Future<void> refresh(K key) {
    assertCanDispose();
    final creating = peek(key) == null;
    final item = _acquire(key, pin: true);
    if (item._refresh case final pending?) {
      item._operations--;
      return pending;
    }
    return _refreshEntry(key, item, releasePin: true, first: creating);
  }

  Future<void> _refreshEntry(
    K key,
    LxAsyncMapEntry<T> item, {
    bool releasePin = false,
    bool first = false,
  }) {
    final done = Completer<void>();
    final resultDone = Completer<T>();
    item._refresh = done.future;
    item._refreshValue = resultDone.future;
    done.future.ignore();
    resultDone.future.ignore();
    unawaited(() async {
      try {
        if (first && item._resource.refreshError != null) item._resource.value;
        if (item._resource.refreshError != null ||
            !item._resource.producer.isWaiting) {
          await item._resource.refresh();
        }
        if (_closing || item.isDisposed) throw const LxCancelledException();
        final result = await item._resource.producer.wait;
        resultDone.complete(result);
        done.complete();
      } catch (e, s) {
        resultDone.completeError(e, s);
        done.completeError(e, s);
      } finally {
        item._refresh = null;
        item._refreshValue = null;
        if (releasePin) item._operations--;
        _touch(key, item);
      }
    }());
    return done.future;
  }

  /// Invalidates [key]: refreshes it immediately if actively observed, or
  /// evicts it if inactive.
  ///
  /// Returns `false` if [key] is not currently retained. Throws a [StateError]
  /// if this map is closing/disposed or if called from inside a loader task
  /// owned by this map.
  Future<bool> invalidate(K key) async {
    _open();
    final item = peek(key);
    if (item == null) return false;
    if (!item.isActive) return evict(key);
    await refresh(key);
    return true;
  }

  /// Calls [invalidate] sequentially for a snapshot of every currently
  /// retained key.
  ///
  /// Continues invalidating remaining keys if one fails, then rethrows the
  /// first captured error with its original [StackTrace].
  Future<void> invalidateAll() async {
    Object? firstError;
    StackTrace? firstStack;
    for (final key in keys) {
      try {
        await invalidate(key);
      } catch (error, stack) {
        firstError ??= error;
        firstStack ??= stack;
      }
    }
    if (firstError != null) {
      Error.throwWithStackTrace(firstError, firstStack!);
    }
  }

  /// Retires and removes an unobserved entry for [key].
  ///
  /// Returns `false` if [key] is not present. Throws a [StateError] if the
  /// entry currently has active observers (`isActive == true`).
  Future<bool> evict(K key) {
    assertCanDispose();
    _open();
    final item = peek(key);
    if (item == null) return Future.value(false);
    if (item.isActive) throw StateError('Cannot evict an observed entry.');
    return _retire(key, item).then((_) => true);
  }

  Future<void> _retire(K key, LxAsyncMapEntry<T> item) {
    _removeInactive(key);
    final closing = item._resource.close();
    final pending = item._refresh;
    // An idle entry has only its close future to await. Keep refresh errors
    // separate from cleanup failures when a refresh is still in flight.
    final operation = pending == null
        ? closing
        : Future.wait([
            closing,
            pending.then<void>((_) {}, onError: (Object _, StackTrace __) {}),
          ]).then<void>((_) {});
    late final Future<void> tracked;
    tracked = operation.then<void>(
      (_) {},
      onError: (Object e, StackTrace s) {
        if (_failures.length < 64) {
          _failures.add(
            LevitDisposalFailure(resource: item, error: e, stackTrace: s),
          );
        }
      },
    ).whenComplete(() => _retiring.remove(tracked));
    _retiring.add(tracked);
    _entries.remove(key);
    return operation;
  }

  /// Throws a [StateError] if called from inside an active loader task owned by
  /// this map.
  @override
  void assertCanDispose() {
    final running = _currentTaskZone?.execution;
    if (running != null &&
        _producerExecutionIds.contains(running.executionId)) {
      throw StateError('An async-map task cannot await its own cleanup.');
    }
  }

  /// Stops admissions and cooperatively cancels all active entry producers (and
  /// the internal task engine when owned by this map).
  @override
  void requestCancel() {
    if (_closing) return;
    _closing = true;
    _graceTimer?.cancel();
    _graceTimer = null;
    _graceTimerKey = null;
    for (final item in Lx.untracked(() => _entries.value.values.toList())) {
      item._resource.requestCancel();
    }
    if (_ownsEngine) _engine.requestCancel();
  }

  /// Waits for all active producers, refreshes, and background retirements to
  /// finish. Throws [LevitDisposalException] if cleanup fails.
  @override
  Future<void> drain() async {
    assertCanDispose();
    final errors = <LevitDisposalFailure>[];
    for (final item in Lx.untracked(() => _entries.value.values.toList())) {
      try {
        await item._resource.drain();
      } catch (e, s) {
        errors.add(
          LevitDisposalFailure(resource: item, error: e, stackTrace: s),
        );
      }
      final pending = item._refresh;
      if (pending != null) {
        await pending.then<void>((_) {}, onError: (Object _, StackTrace __) {});
      }
    }
    while (_retiring.isNotEmpty) {
      await Future.wait(_retiring.toList());
    }
    if (errors.isNotEmpty) throw LevitDisposalException.aggregate(errors);
  }

  /// Cancels, drains, and retires every entry, disposes the internal entry map,
  /// and disposes the task engine if owned by this map.
  ///
  /// Idempotent; throws [LevitDisposalException] if any cleanup step fails.
  @override
  Future<void> dispose() {
    assertCanDispose();
    if (_closingFuture case final pending?) return pending;
    final done = Completer<void>();
    _closingFuture = done.future;
    requestCancel();
    unawaited(() async {
      Future<void> attempt(
        Object target,
        Future<void> Function() action,
      ) async {
        try {
          await action();
        } catch (e, s) {
          _failures.add(
            LevitDisposalFailure(resource: target, error: e, stackTrace: s),
          );
        }
      }

      await attempt(this, drain);
      final retained =
          Lx.untracked(() => _entries.value.keys.toList(growable: false));
      for (final key in retained.reversed) {
        final item = peek(key)!;
        // Retirement records its own failures, including background eviction.
        await _retire(
          key,
          item,
        ).then<void>((_) {}, onError: (Object _, StackTrace __) {});
      }
      await attempt(_entries, _entries.dispose);
      if (_ownsEngine) await attempt(_engine, _engine.dispose);
      _disposed = true;
      if (_failures.isEmpty) {
        done.complete();
      } else {
        done.completeError(LevitDisposalException.aggregate(_failures));
      }
    }());
    return done.future;
  }
}

/// Owned [LxAsyncMap] shorthand for [LevitController].
///
/// {@category Tasks & Concurrency}
extension LevitControllerAsyncMapExtension on LevitController {
  /// Creates an [LxAsyncMap] and registers it with [own].
  ///
  /// When [engine] is omitted on a controller mixing in [LevitTasksMixin], the
  /// controller's `taskEngine` is used automatically so in-flight loads drain
  /// alongside controller tasks in `onBeforeClose`. Pass [metadata] to mark
  /// every load, for example `const LevitTaskMeta(sensitive: true)` for private
  /// reads.
  LxAsyncMap<K, T> lxAsyncMap<K, T>(
    FutureOr<T> Function(K key, LevitTaskContext context) load, {
    LevitTaskEngine? engine,
    Duration staleTime = const Duration(seconds: 30),
    Duration gracePeriod = const Duration(seconds: 30),
    int maxInactiveEntries = 128,
    LevitRetryPolicy? retryPolicy,
    LevitTaskCachePolicy<T>? Function(K key)? cachePolicy,
    String? name,
    String Function(K key)? debugKey,
    LevitTaskMeta? metadata,
    DateTime Function()? now,
  }) {
    final resolvedEngine = engine ??
        switch (this) {
          LevitTasksMixin(:final taskEngine) => taskEngine,
          _ => null,
        };
    return own(
      LxAsyncMap<K, T>(
        load,
        engine: resolvedEngine,
        staleTime: staleTime,
        gracePeriod: gracePeriod,
        maxInactiveEntries: maxInactiveEntries,
        retryPolicy: retryPolicy,
        cachePolicy: cachePolicy,
        name: name,
        debugKey: debugKey,
        metadata: metadata,
        now: now,
      ),
    );
  }
}

/// Owned [LxAsyncMap] shorthand for [LevitRef].
///
/// {@category Tasks & Concurrency}
extension LevitRefAsyncMapExtension on LevitRef {
  /// Creates an [LxAsyncMap] and registers it with [own].
  LxAsyncMap<K, T> lxAsyncMap<K, T>(
    FutureOr<T> Function(K key, LevitTaskContext context) load, {
    LevitTaskEngine? engine,
    Duration staleTime = const Duration(seconds: 30),
    Duration gracePeriod = const Duration(seconds: 30),
    int maxInactiveEntries = 128,
    LevitRetryPolicy? retryPolicy,
    LevitTaskCachePolicy<T>? Function(K key)? cachePolicy,
    String? name,
    String Function(K key)? debugKey,
    LevitTaskMeta? metadata,
    DateTime Function()? now,
  }) =>
      own(
        LxAsyncMap<K, T>(
          load,
          engine: engine,
          staleTime: staleTime,
          gracePeriod: gracePeriod,
          maxInactiveEntries: maxInactiveEntries,
          retryPolicy: retryPolicy,
          cachePolicy: cachePolicy,
          name: name,
          debugKey: debugKey,
          metadata: metadata,
          now: now,
        ),
      );
}
