part of 'reactive_library.dart';

/// Determines what an [LxStream] does when its current source completes.
///
/// {@category Reactive State}
enum LxStreamCompletionPolicy {
  /// Permanently closes the reactive when the source stream completes.
  close,

  /// Retains the latest state and permits an explicit future restart.
  retain,
}

/// A reactive wrapper for a [Stream].
///
/// [LxStream] tracks the latest state ([LxStatus]) of a source stream and
/// supports lazy subscription. The underlying stream is only listened to when
/// the [LxStream] itself has active observers or listeners.
///
/// Derived streams and futures inherit [isSensitive] at construction.
/// Later flag changes do not propagate to existing wrappers.
///
/// Key Features:
/// * **Status Tracking**: Automatically emits [LxSuccess], [LxError], or [LxWaiting].
/// * **Lazy Subscription**: Minimizes resource usage by cancelling the source subscription when unused.
/// * **Rx Operations**: Includes [map], [where], [expand], and other operators that return new [LxStream]s.
///
/// ```dart
/// final ticks = Stream.periodic(const Duration(seconds: 1), (i) => i).lx;
///
/// final label = LxComputed(() => switch (ticks.status) {
///   LxSuccess(:final value) => 'Tick $value',
///   LxWaiting() => 'Waiting...',
///   LxError(:final error) => 'Error: $error',
///   LxIdle() => 'Idle',
/// });
/// ```
///
/// {@category Reactive State}
class LxStream<T> extends _LxAsyncVal<T> with _LxAsyncLifecycle<LxStatus<T>> {
  StreamController<T>? _valueController;
  StreamSubscription<T>? _activeSubscription;
  Stream<T> Function()? _streamFactory;
  bool _hasBoundSource = false;
  int _bindEpoch = 0;
  bool _sourceCompleted = false;

  /// Behavior applied when the current source stream completes.
  final LxStreamCompletionPolicy completionPolicy;

  /// Creates an [LxStream] bound to the given [stream].
  ///
  /// - [initial]: Optional non-null seed value (starts in [LxSuccess] when
  ///   non-null, or [LxWaiting] when `null`—even for nullable `T`).
  /// - [completionPolicy]: Controls whether completing the source stream closes
  ///   this reactive ([LxStreamCompletionPolicy.close], default) or retains its
  ///   last status ([LxStreamCompletionPolicy.retain]).
  ///
  /// Note: A single-subscription [stream] cannot be listened to again after
  /// losing all subscribers. A second activation then reports the failure as an
  /// [LxError]. Prefer [LxStream.defer] for single-subscription streams.
  ///
  /// [name] and [isSensitive] apply before initialization observers run.
  /// Defaults to unnamed and visible. Labels remain visible.
  factory LxStream(
    Stream<T> stream, {
    T? initial,
    String? name,
    bool isSensitive = false,
    LxStreamCompletionPolicy completionPolicy = LxStreamCompletionPolicy.close,
  }) {
    return LxStream<T>._internal(
      _LxAsyncVal.initialStatus<T>(initial),
      () => stream,
      completionPolicy,
      name: name,
      isSensitive: isSensitive,
    );
  }

  /// Creates an [LxStream] that lazily generates its underlying stream using
  /// [factory] whenever it becomes active.
  ///
  /// Strictly required for safely recreating single-subscription operations
  /// like [map] when an [LxStream] re-activates. If [factory] throws, or its
  /// stream cannot be listened to, the failure is reported as an [LxError]
  /// instead of being thrown to the subscriber.
  ///
  /// - [initial]: Optional non-null seed value (starts in [LxSuccess] when
  ///   non-null, or [LxWaiting] when `null`).
  /// - [completionPolicy]: Behavior on source completion (defaults to
  ///   [LxStreamCompletionPolicy.close]).
  ///
  /// [name] and [isSensitive] apply before initialization observers run.
  /// Defaults to unnamed and visible. Labels remain visible.
  factory LxStream.defer(
    Stream<T> Function() factory, {
    T? initial,
    String? name,
    bool isSensitive = false,
    LxStreamCompletionPolicy completionPolicy = LxStreamCompletionPolicy.close,
  }) {
    return LxStream<T>._internal(
      _LxAsyncVal.initialStatus<T>(initial),
      factory,
      completionPolicy,
      name: name,
      isSensitive: isSensitive,
    );
  }

  /// Creates an [LxStream] without an active source stream.
  ///
  /// Starts in [LxIdle] when [initial] is `null`, or in [LxSuccess] holding
  /// [initial] when a non-null initial value is supplied. [completionPolicy]
  /// controls behavior when a later bound stream completes (defaults to
  /// [LxStreamCompletionPolicy.close]).
  ///
  /// [name] and [isSensitive] apply before initialization observers run.
  /// Defaults to unnamed and visible. Labels remain visible.
  factory LxStream.idle({
    T? initial,
    String? name,
    bool isSensitive = false,
    LxStreamCompletionPolicy completionPolicy = LxStreamCompletionPolicy.close,
  }) {
    return LxStream<T>._internal(
      _LxAsyncVal.initialStatus<T>(initial, idle: true),
      null,
      completionPolicy,
      name: name,
      isSensitive: isSensitive,
    );
  }

  LxStream._internal(
    LxStatus<T> initialStatus,
    Stream<T> Function()? factory,
    this.completionPolicy, {
    super.name,
    super.isSensitive,
  }) : super(initialStatus, onListen: () {}, onCancel: () {}) {
    if (factory != null) {
      _assignFactory(factory);
    }
  }

  @override
  void _protectedOnActive() {
    super._protectedOnActive();
    _checkPendingBind();
  }

  @override
  void _protectedOnInactive() {
    super._protectedOnInactive();
    _cleanup();
    // A later activation is a new demand cycle and may recreate a deferred
    // source. Completion never loops while the current demand remains active.
    _sourceCompleted = false;
  }

  void _assignFactory(Stream<T> Function() factory) {
    _streamFactory = factory;
    _hasBoundSource = true;
  }

  void _checkPendingBind() {
    if (!_workCancelled &&
        !isDisposed &&
        _streamFactory != null &&
        _activeSubscription == null &&
        !_sourceCompleted) {
      try {
        _bind(_streamFactory!());
      } catch (error, stackTrace) {
        // Binding runs inside listener registration, often during a build.
        // The current demand has no source left; a new one tries again.
        _sourceCompleted = true;
        final values = _valueController;
        _publishSourceError(error, stackTrace);
        if (values != null && !values.hasListener) {
          // [valueStream] binds just before it attaches its subscriber.
          scheduleMicrotask(() {
            if (values.hasListener) values.addError(error, stackTrace);
          });
        }
      }
    }
  }

  void _publishSourceError(Object error, StackTrace stackTrace) {
    final epoch = _bindEpoch;
    _setValueInternal(LxError<T>.fromPrevious(error, stackTrace, _value));
    if (_bindEpoch == epoch &&
        !isDisposed &&
        !_workCancelled &&
        (_valueController?.hasListener ?? false)) {
      _valueController!.addError(error, stackTrace);
    }
  }

  void _bind(Stream<T> stream) {
    final epoch = ++_bindEpoch;
    _sourceCompleted = false;

    // _checkPendingBind only admits a bind after the old subscription has
    // been detached by _cleanup (which tracks its asynchronous cancellation).
    _activeSubscription = stream.listen(
      (data) {
        if (_bindEpoch != epoch || isDisposed || _workCancelled) return;
        _setValueInternal(LxSuccess<T>(data));
        if (_bindEpoch == epoch && !isDisposed && !_workCancelled) {
          _valueController?.add(data);
        }
      },
      onError: (Object error, StackTrace stackTrace) {
        if (_bindEpoch != epoch || isDisposed || _workCancelled) return;
        _publishSourceError(error, stackTrace);
      },
      onDone: () {
        if (_bindEpoch != epoch || isDisposed || _workCancelled) return;
        _activeSubscription = null;
        if (completionPolicy == LxStreamCompletionPolicy.close) {
          unawaited(
            close().catchError((Object error, StackTrace stack) {
              Zone.current.handleUncaughtError(error, stack);
            }),
          );
          return;
        }

        _sourceCompleted = true;
        if (_value is LxWaiting<T>) {
          _setValueInternal(LxIdle<T>.fromPrevious(_value));
        }
      },
    );
  }

  /// Returns the current [LxStatus] of the stream.
  LxStatus<T> get status => value;

  /// Returns a broadcast stream of raw values, unwrapped from [LxStatus].
  ///
  /// - Reading this getter does **not** bind the upstream source; binding
  ///   occurs lazily when `.listen(...)` is called on the returned stream and
  ///   keeps this [LxStream] active while subscribed.
  /// - Late subscribers do not receive `initial` or previously emitted values.
  /// - The returned broadcast stream remains open across [restart] and
  ///   [restartDeferred] rebindings.
  /// - Source stream errors are forwarded as error events on [valueStream]
  ///   only while it has active subscribers.
  ///
  /// Throws a [StateError] if no source stream is currently bound (e.g., an
  /// unbound [LxStream.idle]) or after [close] / [requestCancel].
  Stream<T> get valueStream {
    if (!_hasBoundSource) {
      throw StateError('No source stream bound or stream has been closed.');
    }
    _valueController ??= StreamController<T>.broadcast(
      onListen: _checkActive,
      onCancel: _checkActive,
    );
    return _LazyValueStream<T>(_valueController!.stream, _checkPendingBind);
  }

  @override
  bool get hasListener =>
      super.hasListener || (_valueController?.hasListener ?? false);

  /// Re-executes the stream operation with a new [stream].
  ///
  /// This binds to a static stream instance. See [restartDeferred] for
  /// single-subscription streams. Throws a [StateError] if this stream is
  /// closing or already closed.
  void restart(Stream<T> stream) {
    restartDeferred(() => stream);
  }

  /// Re-executes the stream operation and registers a new [factory] for future
  /// re-activations.
  ///
  /// Throws a [StateError] if this stream is closing or already closed.
  void restartDeferred(Stream<T> Function() factory) {
    if (_workCancelled || isDisposed) throw StateError('Stream is closing.');
    _cleanup();
    _sourceCompleted = false;
    _assignFactory(factory);
    _setValueInternal(LxWaiting<T>.fromPrevious(_value));

    // If already active, immediately start bound stream.
    if (hasListener) {
      _checkPendingBind();
    }
  }

  void _cleanup() {
    _bindEpoch++;
    final cancellation = _activeSubscription?.cancel();
    if (cancellation != null) _trackWork(cancellation);
    _activeSubscription = null;
  }

  @override
  void requestCancel() {
    if (_workCancelled) return;
    super.requestCancel();
    _cleanup();
    _sourceCompleted = true;
    _streamFactory = null;
    _hasBoundSource = false;
    final closing = _valueController?.close();
    if (closing != null) _trackWork(closing);
    _valueController = null;
  }

  @override
  String toString() => isSensitive ? 'LxStream(***)' : 'LxStream($_value)';

  /// Transforms each data event with [convert] into a new caller-owned
  /// deferred [LxStream] (defaulting to [LxStreamCompletionPolicy.close]).
  LxStream<R> map<R>(R Function(T event) convert) {
    return LxStream<R>.defer(() => valueStream.map(convert),
        isSensitive: isSensitive);
  }

  /// Asynchronously transforms each data event into a new caller-owned
  /// deferred [LxStream] (defaulting to [LxStreamCompletionPolicy.close]).
  LxStream<E> asyncMap<E>(FutureOr<E> Function(T event) convert) {
    return LxStream<E>.defer(() => valueStream.asyncMap(convert),
        isSensitive: isSensitive);
  }

  /// Expands each event into an iterable of events as a new caller-owned
  /// deferred [LxStream] (defaulting to [LxStreamCompletionPolicy.close]).
  LxStream<R> expand<R>(Iterable<R> Function(T element) convert) {
    return LxStream<R>.defer(() => valueStream.expand(convert),
        isSensitive: isSensitive);
  }

  /// Filters events based on [test] into a new caller-owned deferred
  /// [LxStream] (defaulting to [LxStreamCompletionPolicy.close]).
  LxStream<T> where(bool Function(T event) test) {
    return LxStream<T>.defer(() => valueStream.where(test),
        isSensitive: isSensitive);
  }

  /// Skips duplicate events into a new caller-owned deferred [LxStream]
  /// (defaulting to [LxStreamCompletionPolicy.close]).
  LxStream<T> distinct([bool Function(T previous, T next)? equals]) {
    return LxStream<T>.defer(() => valueStream.distinct(equals),
        isSensitive: isSensitive);
  }

  /// Reduces the stream to a single caller-owned [LxFuture] using [combine].
  ///
  /// Throws a [StateError] if no source stream is bound or this stream is
  /// closed.
  LxFuture<T> reduce(T Function(T previous, T element) combine) {
    return LxFuture<T>.from(() => valueStream.reduce(combine),
        isSensitive: isSensitive);
  }

  /// Folds the stream into a single caller-owned [LxFuture] result.
  ///
  /// Throws a [StateError] if no source stream is bound or this stream is
  /// closed.
  LxFuture<R> fold<R>(
    R initialValue,
    R Function(R previous, T element) combine,
  ) {
    return LxFuture<R>.from(() => valueStream.fold(initialValue, combine),
        isSensitive: isSensitive);
  }
}

/// A reactive wrapper for a [Future].
///
/// [LxFuture] tracks the execution state ([LxStatus]) of an asynchronous operation.
/// It provides a synchronous access point for the [Future]'s current status
/// ([LxIdle], [LxWaiting], [LxSuccess], or [LxError]).
///
/// ```dart
/// final user = fetchUser().lx;
///
/// final summary = LxComputed(() => switch (user.status) {
///   LxWaiting() => 'Loading...',
///   LxError(:final error) => 'Error: $error',
///   LxSuccess(:final value) => 'Hello, ${value.name}',
///   LxIdle() => 'Idle',
/// });
/// ```
///
/// {@category Reactive State}
class LxFuture<T> extends _LxAsyncVal<T> with _LxAsyncLifecycle<LxStatus<T>> {
  /// Executes [future] immediately and tracks its status.
  ///
  /// - [initial]: Optional non-null seed value. When provided (and [previous]
  ///   is `null`), the initial status stays [LxSuccess] holding [initial] while
  ///   [future] runs rather than transitioning to [LxWaiting].
  /// - [previous]: Optional prior [LxStatus] whose retained value is carried
  ///   into the initial [LxWaiting] state (takes precedence over [initial]).
  ///
  /// [name] and [isSensitive] apply before initialization observers run.
  /// Defaults to unnamed and visible. Labels remain visible.
  LxFuture(Future<T> future,
      {T? initial, LxStatus<T>? previous, super.name, super.isSensitive})
      : super(
          previous == null
              ? _LxAsyncVal.initialStatus<T>(initial)
              : LxWaiting<T>.fromPrevious(previous),
          onListen: null,
          onCancel: null,
        ) {
    _run(future);
  }

  /// Convenience factory that invokes [futureCallback] immediately and tracks
  /// the returned [Future].
  ///
  /// Note that [futureCallback] runs eagerly on construction, not lazily on
  /// subscription.
  ///
  /// [name] and [isSensitive] apply before initialization observers run.
  /// Defaults to unnamed and visible. Labels remain visible.
  factory LxFuture.from(Future<T> Function() futureCallback,
      {T? initial, String? name, bool isSensitive = false}) {
    return LxFuture<T>(futureCallback(),
        initial: initial, name: name, isSensitive: isSensitive);
  }

  /// Creates an [LxFuture] without starting an asynchronous operation.
  ///
  /// Starts in [LxIdle] when [initial] is `null`, or in [LxSuccess] holding
  /// [initial] when a non-null initial value is supplied.
  ///
  /// [name] and [isSensitive] apply before initialization observers run.
  /// Defaults to unnamed and visible. Labels remain visible.
  LxFuture.idle({T? initial, super.name, super.isSensitive})
      : super(
          _LxAsyncVal.initialStatus<T>(initial, idle: true),
          onListen: null,
          onCancel: null,
        );

  Future<T>? _activeFuture;
  int _runEpoch = 0;

  void _run(Future<T> future, {bool isRefresh = false}) {
    if (_workCancelled || isDisposed) throw StateError('Future is closing.');
    _activeFuture = future;
    final epoch = ++_runEpoch;
    final previous = _value;

    if (isRefresh || _value is! LxSuccess<T>) {
      _setValueInternal(LxWaiting<T>.fromPrevious(previous));
    }

    _trackExecution(
      future.then<void>(
        (val) {
          if (_runEpoch == epoch && !isDisposed && !_workCancelled) {
            _setValueInternal(LxSuccess<T>(val));
          }
        },
        onError: (Object error, StackTrace stackTrace) {
          if (_runEpoch == epoch && !isDisposed && !_workCancelled) {
            _setValueInternal(
              LxError<T>.fromPrevious(error, stackTrace, previous),
            );
          }
        },
      ),
    );
  }

  /// Returns the current [LxStatus] of the operation.
  LxStatus<T> get status => value;

  /// Returns a [Future] that completes when the operation succeeds or fails.
  ///
  /// Preserves the original [StackTrace] on failure. Throws a [StateError] if
  /// the future is currently [LxIdle].
  ///
  /// **Note on static dispatch:** Calling `.wait` through an
  /// `LxReadable<LxStatus<T>>` view (e.g. `.asReadable.wait`) invokes
  /// [LxStatusReactiveExtensions.wait] instead, which waits on [LxIdle] rather
  /// than throwing immediately.
  Future<T> get wait {
    if (_activeFuture != null) return _activeFuture!;
    final s = status;
    if (s is LxSuccess<T>) return Future.value(s.value);
    if (s is LxError<T>) return Future.error(s.error, s.stackTrace);
    throw StateError('LxFuture is idle. Call restart() to begin execution.');
  }

  /// Re-executes the operation with a new [future], transitioning to
  /// [LxWaiting] while preserving any prior retained value.
  ///
  /// Throws a [StateError] if this future is closing or already closed.
  void restart(Future<T> future) => _run(future, isRefresh: true);

  @override
  String toString() => isSensitive ? 'LxFuture(***)' : 'LxFuture($_value)';

  /// Returns a new caller-owned [LxStream] representation of this future.
  ///
  /// Throws a [StateError] if this future is currently [LxIdle].
  LxStream<T> get asLxStream =>
      LxStream<T>(wait.asStream(), isSensitive: isSensitive);
}

/// Internal base class for async reactive values.
abstract class _LxAsyncVal<T> extends LxBase<LxStatus<T>> {
  _LxAsyncVal(
    LxStatus<T> initialValue, {
    super.name,
    super.isSensitive,
    required void Function()? onListen,
    required void Function()? onCancel,
  }) : super(initialValue, onListen: onListen, onCancel: onCancel);

  static LxStatus<T> initialStatus<T>(T? initial, {bool idle = false}) {
    if (initial != null) return LxSuccess<T>(initial);
    return idle ? LxIdle<T>() : LxWaiting<T>();
  }

  /// Transforms the status sequence into a new [LxStream].
  LxStream<R> transform<R>(
    Stream<R> Function(Stream<LxStatus<T>> stream) transformer,
  ) {
    return LxStream<R>.defer(() => transformer(stream),
        isSensitive: isSensitive);
  }
}

/// Extensions for converting [Stream]s to [LxStream]s.
///
/// {@category Reactive State}
extension LxStreamExtension<T> on Stream<T> {
  /// Converts this [Stream] into a reactive [LxStream].
  LxStream<T> get lx => LxStream<T>(this);
}

/// Extensions for converting [Future]s to [LxFuture]s.
///
/// {@category Reactive State}
extension LxFutureExtension<T> on Future<T> {
  /// Converts this [Future] into a reactive [LxFuture].
  LxFuture<T> get lx => LxFuture<T>(this);
}

final class _LazyValueStream<T> extends Stream<T> {
  _LazyValueStream(this._inner, this._onBeforeListen);

  final Stream<T> _inner;
  final void Function() _onBeforeListen;

  @override
  bool get isBroadcast => _inner.isBroadcast;

  @override
  StreamSubscription<T> listen(
    void Function(T event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    _onBeforeListen();
    return _inner.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }
}
