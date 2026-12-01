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
  /// Note: If the stream is a single-subscription stream, it cannot be safely re-listened to
  /// after losing all subscribers. Prefer using [LxStream.defer] for single-subscription streams.
  factory LxStream(
    Stream<T> stream, {
    T? initial,
    LxStreamCompletionPolicy completionPolicy = LxStreamCompletionPolicy.close,
  }) {
    return LxStream<T>._internal(
      _LxAsyncVal.initialStatus<T>(initial),
      () => stream,
      completionPolicy,
    );
  }

  /// Creates an [LxStream] that lazily generates its underlying stream using [factory]
  /// whenever it becomes active. This is strictly required for safely recreating
  /// single-subscription operations like `.map` when an [LxStream] re-activates.
  factory LxStream.defer(
    Stream<T> Function() factory, {
    T? initial,
    LxStreamCompletionPolicy completionPolicy = LxStreamCompletionPolicy.close,
  }) {
    return LxStream<T>._internal(
      _LxAsyncVal.initialStatus<T>(initial),
      factory,
      completionPolicy,
    );
  }

  /// Creates an [LxStream] without an active source stream.
  ///
  /// Starts in [LxIdle] when [initial] is `null`, or in [LxSuccess] holding
  /// [initial] when a non-null initial value is supplied.
  factory LxStream.idle({
    T? initial,
    LxStreamCompletionPolicy completionPolicy = LxStreamCompletionPolicy.close,
  }) {
    return LxStream<T>._internal(
      _LxAsyncVal.initialStatus<T>(initial, idle: true),
      null,
      completionPolicy,
    );
  }

  LxStream._internal(
    LxStatus<T> initialStatus,
    Stream<T> Function()? factory,
    this.completionPolicy,
  ) : super(initialStatus, onListen: () {}, onCancel: () {}) {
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
      _bind(_streamFactory!());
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
        _setValueInternal(LxError<T>.fromPrevious(error, stackTrace, _value));
        if (_bindEpoch == epoch &&
            !isDisposed &&
            !_workCancelled &&
            (_valueController?.hasListener ?? false)) {
          _valueController!.addError(error, stackTrace);
        }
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

  /// Returns the raw stream of values, unwrapped from [LxStatus].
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
  /// This binds to a static stream instance. See [restartDeferred] for single-subscription streams.
  void restart(Stream<T> stream) {
    restartDeferred(() => stream);
  }

  /// Re-executes the stream operation and registers a new [factory] for future re-activations.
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

  /// Transforms each data event with [convert].
  LxStream<R> map<R>(R Function(T event) convert) {
    return LxStream<R>.defer(() => valueStream.map(convert));
  }

  /// Asynchronously transforms each data event.
  LxStream<E> asyncMap<E>(FutureOr<E> Function(T event) convert) {
    return LxStream<E>.defer(() => valueStream.asyncMap(convert));
  }

  /// Expands each event into an iterable of events.
  LxStream<R> expand<R>(Iterable<R> Function(T element) convert) {
    return LxStream<R>.defer(() => valueStream.expand(convert));
  }

  /// Filters events based on [test].
  LxStream<T> where(bool Function(T event) test) {
    return LxStream<T>.defer(() => valueStream.where(test));
  }

  /// Skips duplicate events.
  LxStream<T> distinct([bool Function(T previous, T next)? equals]) {
    return LxStream<T>.defer(() => valueStream.distinct(equals));
  }

  /// Reduces the stream to a single value using [combine].
  LxFuture<T> reduce(T Function(T previous, T element) combine) {
    return LxFuture<T>.from(() => valueStream.reduce(combine));
  }

  /// Folds the stream into a single [LxFuture] result.
  LxFuture<R> fold<R>(
    R initialValue,
    R Function(R previous, T element) combine,
  ) {
    return LxFuture<R>.from(() => valueStream.fold(initialValue, combine));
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
  LxFuture(Future<T> future, {T? initial, LxStatus<T>? previous})
      : super(
          previous == null
              ? _LxAsyncVal.initialStatus<T>(initial)
              : LxWaiting<T>.fromPrevious(previous),
          onListen: null,
          onCancel: null,
        ) {
    _run(future);
  }

  /// Convenience factory to create an [LxFuture] from a closure.
  factory LxFuture.from(Future<T> Function() futureCallback, {T? initial}) {
    return LxFuture<T>(futureCallback(), initial: initial);
  }

  /// Creates an [LxFuture] without starting an asynchronous operation.
  ///
  /// Starts in [LxIdle] when [initial] is `null`, or in [LxSuccess] holding
  /// [initial] when a non-null initial value is supplied.
  LxFuture.idle({T? initial})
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

    _trackWork(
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

  /// Returns a Future that completes when the operation succeeds or fails.
  ///
  /// Throws [StateError] if the future is currently [LxIdle].
  Future<T> get wait {
    if (_activeFuture != null) return _activeFuture!;
    final s = status;
    if (s is LxSuccess<T>) return Future.value(s.value);
    if (s is LxError<T>) return Future.error(s.error, s.stackTrace);
    throw StateError('LxFuture is idle. Call restart() to begin execution.');
  }

  /// Re-executes the operation with a new [future].
  void restart(Future<T> future) => _run(future, isRefresh: true);

  @override
  String toString() => isSensitive ? 'LxFuture(***)' : 'LxFuture($_value)';

  /// Returns an [LxStream] representation of this future.
  LxStream<T> get asLxStream => LxStream<T>(wait.asStream());
}

/// Internal base class for async reactive values.
abstract class _LxAsyncVal<T> extends LxBase<LxStatus<T>> {
  _LxAsyncVal(
    LxStatus<T> initialValue, {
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
    return LxStream<R>.defer(() => transformer(stream));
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
