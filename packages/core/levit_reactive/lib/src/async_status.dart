part of 'reactive_library.dart';

/// A sealed hierarchy representing the status of an asynchronous operation.
///
/// [LxStatus] provides a type-safe way to represent the standard states of
/// asynchronous operations: [LxIdle], [LxWaiting], [LxSuccess], and [LxError].
/// It supports "stale-while-revalidate" by optionally holding a [lastValue].
///
/// ```dart
/// final label = switch (user.status) {
///   LxIdle() => 'Not started',
///   LxWaiting(:final hasLastValue, :final lastValue) =>
///     hasLastValue ? 'Refreshing $lastValue...' : 'Loading...',
///   LxSuccess(:final value) => 'Hello, $value',
///   LxError(:final error) => 'Failed: $error',
/// };
/// ```
///
/// {@category Reactive State}
sealed class LxStatus<T> {
  /// The most recent successful value of type [T], if any.
  final T? lastValue;

  /// Internal constructor for async status types.
  const LxStatus(this.lastValue, {bool? hasLastValue})
      : hasLastValue = hasLastValue ?? lastValue != null;

  /// Whether retained data exists, including a previously successful null.
  /// Test `status is LxSuccess<T>` for the current result.
  final bool hasLastValue;

  /// Returns `true` if the status is [LxWaiting].
  bool get isLoading => this is LxWaiting<T>;

  /// Returns `true` if the status is [LxError].
  bool get hasError => this is LxError<T>;

  /// Returns the value if successful, otherwise `null`.
  T? get valueOrNull => switch (this) {
        LxSuccess<T>(:final value) => value,
        _ => null,
      };

  /// Returns the error if the status is [LxError], otherwise `null`.
  Object? get errorOrNull => switch (this) {
        LxError<T>(:final error) => error,
        _ => null,
      };

  /// Returns the stack trace if the status is [LxError], otherwise `null`.
  StackTrace? get stackTraceOrNull => switch (this) {
        LxError<T>(:final stackTrace) => stackTrace,
        _ => null,
      };

  /// Pattern-matches this status into a value of type [R].
  ///
  /// When [onIdle] is omitted, [LxIdle] falls back to [onWaiting], matching
  /// `LStatusBuilder` behavior.
  R when<R>({
    required R Function(T value) onSuccess,
    required R Function() onWaiting,
    required R Function(Object error, StackTrace? stackTrace) onError,
    R Function()? onIdle,
  }) =>
      switch (this) {
        LxSuccess<T>(:final value) => onSuccess(value),
        LxWaiting<T>() => onWaiting(),
        LxError<T>(:final error, :final stackTrace) =>
          onError(error, stackTrace),
        LxIdle<T>() => (onIdle ?? onWaiting)(),
      };

  /// Pattern-matches selected status variants, falling back to [orElse] for
  /// any unhandled state.
  R maybeWhen<R>({
    R Function(T value)? onSuccess,
    R Function()? onWaiting,
    R Function(Object error, StackTrace? stackTrace)? onError,
    R Function()? onIdle,
    required R Function() orElse,
  }) =>
      switch (this) {
        LxSuccess<T>(:final value) when onSuccess != null => onSuccess(value),
        LxWaiting<T>() when onWaiting != null => onWaiting(),
        LxError<T>(:final error, :final stackTrace) when onError != null =>
          onError(
            error,
            stackTrace,
          ),
        LxIdle<T>() when onIdle != null => onIdle(),
        _ => orElse(),
      };
}

/// Status: Idle (the operation has not been initiated).
///
/// {@category Reactive State}
final class LxIdle<T> extends LxStatus<T> {
  static final Map<Type, LxIdle<dynamic>> _cache = {};

  /// Creates an idle status.
  ///
  /// Passing `null` (or omitting [lastValue]) sets [hasLastValue] to `false`
  /// even when `T` is nullable; use [LxIdle.retained] or [LxIdle.fromPrevious]
  /// to retain a successful `null`. Uses an internal cache for `null`
  /// [lastValue] instances to minimize allocations.
  factory LxIdle([T? lastValue]) {
    if (lastValue != null) {
      return LxIdle._internal(lastValue);
    }
    return _cache.putIfAbsent(T, () => LxIdle<T>._internal(null)) as LxIdle<T>;
  }

  const LxIdle._internal(super.lastValue);

  /// Explicit retained data, including a successful null value.
  const LxIdle.retained(T lastValue) : super(lastValue, hasLastValue: true);

  /// Preserves the presence of previous data across status transitions.
  factory LxIdle.fromPrevious(LxStatus<T> previous) => previous.hasLastValue
      ? LxIdle.retained(previous.lastValue as T)
      : LxIdle<T>();

  @override
  String toString() => 'LxIdle<$T>(lastValue: $lastValue)';

  @override
  bool operator ==(Object other) =>
      other.runtimeType == runtimeType &&
      other is LxIdle<T> &&
      other.lastValue == lastValue &&
      other.hasLastValue == hasLastValue;

  @override
  int get hashCode => Object.hash(runtimeType, lastValue, hasLastValue);
}

/// Status: Waiting (the operation is active).
///
/// {@category Reactive State}
final class LxWaiting<T> extends LxStatus<T> {
  static final Map<Type, LxWaiting<dynamic>> _cache = {};

  /// Creates a waiting status.
  ///
  /// Passing `null` (or omitting [lastValue]) sets [hasLastValue] to `false`
  /// even when `T` is nullable; use [LxWaiting.retained] or
  /// [LxWaiting.fromPrevious] to retain a successful `null`. Uses an internal
  /// cache for `null` [lastValue] instances to minimize allocations.
  factory LxWaiting([T? lastValue]) {
    if (lastValue != null) {
      return LxWaiting._internal(lastValue);
    }
    return _cache.putIfAbsent(T, () => LxWaiting<T>._internal(null))
        as LxWaiting<T>;
  }

  const LxWaiting._internal(super.lastValue);

  /// Explicit retained data, including a successful null value.
  const LxWaiting.retained(T lastValue) : super(lastValue, hasLastValue: true);

  /// Preserves the presence of previous data across status transitions.
  factory LxWaiting.fromPrevious(LxStatus<T> previous) => previous.hasLastValue
      ? LxWaiting.retained(previous.lastValue as T)
      : LxWaiting<T>();

  @override
  String toString() => 'LxWaiting<$T>(lastValue: $lastValue)';

  @override
  bool operator ==(Object other) =>
      other.runtimeType == runtimeType &&
      other is LxWaiting<T> &&
      other.lastValue == lastValue &&
      other.hasLastValue == hasLastValue;

  @override
  int get hashCode => Object.hash(runtimeType, lastValue, hasLastValue);
}

/// Status: Success (the operation completed with a result).
///
/// {@category Reactive State}
final class LxSuccess<T> extends LxStatus<T> {
  /// The resulting value of the operation.
  final T value;

  /// Creates a success status wrapper around [value].
  const LxSuccess(this.value) : super(value, hasLastValue: true);

  @override
  String toString() => 'LxSuccess<$T>($value)';

  @override
  bool operator ==(Object other) =>
      other.runtimeType == runtimeType &&
      other is LxSuccess<T> &&
      other.value == value;

  @override
  int get hashCode => Object.hash(runtimeType, value);
}

/// Status: Error (the operation failed).
///
/// Equality (`==`) and [hashCode] compare [runtimeType], [error], [lastValue],
/// and [hasLastValue], intentionally excluding [stackTrace]. Re-emitting the
/// same [error] object with a different [stackTrace] compares equal unless a
/// custom `equals` predicate is provided.
///
/// {@category Reactive State}
final class LxError<T> extends LxStatus<T> {
  /// The error object thrown during the operation.
  final Object error;

  /// The stack trace associated with the error.
  final StackTrace? stackTrace;

  /// Creates an error status optionally carrying [lastValue].
  ///
  /// Passing `null` for [lastValue] sets [hasLastValue] to `false` even when
  /// `T` is nullable; use [LxError.retained] or [LxError.fromPrevious] to
  /// retain a successful `null`.
  const LxError(this.error, [this.stackTrace, T? lastValue]) : super(lastValue);

  /// Creates an error status explicitly retaining [lastValue] (even when
  /// [lastValue] is `null` for a nullable type `T`).
  const LxError.retained(this.error, T lastValue, [this.stackTrace])
      : super(lastValue, hasLastValue: true);

  /// Creates an error status carrying over [LxStatus.lastValue] from [previous]
  /// if [previous] retained a value.
  factory LxError.fromPrevious(
    Object error,
    StackTrace? stack,
    LxStatus<T> previous,
  ) =>
      previous.hasLastValue
          ? LxError.retained(error, previous.lastValue as T, stack)
          : LxError(error, stack);

  @override
  String toString() => 'LxError<$T>($error, lastValue: $lastValue)';

  @override
  bool operator ==(Object other) =>
      other.runtimeType == runtimeType &&
      other is LxError<T> &&
      other.error == error &&
      other.lastValue == lastValue &&
      other.hasLastValue == hasLastValue;

  @override
  int get hashCode => Object.hash(runtimeType, error, lastValue, hasLastValue);
}

/// Ergonomic extensions for interacting with reactive async status sources.
///
/// {@category Reactive State}
extension LxStatusReactiveExtensions<T> on LxReadable<LxStatus<T>> {
  /// Returns the current value if the status is [LxSuccess], otherwise `null`.
  T? get valueOrNull => value.valueOrNull;

  /// Returns the current error if the status is [LxError], otherwise `null`.
  Object? get errorOrNull => value.errorOrNull;

  /// Returns the stack trace if the status is [LxError], otherwise `null`.
  StackTrace? get stackTraceOrNull => value.stackTraceOrNull;

  /// Returns `true` if the status is [LxIdle].
  bool get isIdle => value is LxIdle<T>;

  /// Returns `true` if the status is [LxWaiting].
  bool get isWaiting => value is LxWaiting<T>;

  /// Returns `true` if the status is [LxSuccess].
  bool get isSuccess => value is LxSuccess<T>;

  /// Returns `true` if the status is [LxError].
  bool get isError => value is LxError<T>;

  /// Alias for [isWaiting].
  bool get isLoading => isWaiting;

  /// Returns the [LxStatus.lastValue] (the most recent successful value).
  T? get lastValue => value.lastValue;

  /// Whether [lastValue] holds a retained previous successful value (useful
  /// when `T` is nullable).
  bool get hasLastValue => value.hasLastValue;

  /// Force-retrieves the current value if the status is [LxSuccess].
  ///
  /// Throws the stored error object if status is [LxError] (without replaying
  /// [LxError.stackTrace]; use [wait] when preserving the original stack trace
  /// matters), or throws a [StateError] if the status is [LxIdle] or
  /// [LxWaiting].
  T get requireValue {
    final s = value;
    if (s is LxSuccess<T>) return s.value;
    if (s is LxError<T>) throw s.error;
    final sensitive = this is LxReactive && (this as LxReactive).isSensitive;
    final statusLabel = sensitive ? '${s.runtimeType}(***)' : '$s';
    throw StateError('Async operation has no value yet (status: $statusLabel)');
  }

  /// Returns a [Future] that completes when the operation reaches a terminal state.
  ///
  /// If the current state is [LxSuccess] or [LxError], the [Future] completes
  /// immediately (preserving [LxError.stackTrace]). Otherwise, it waits for the
  /// next transition to [LxSuccess] or [LxError] (preserving
  /// [LxError.stackTrace]), throwing a [StateError] if the stream closes first.
  ///
  /// **Note on static dispatch:** [LxAsyncComputed.wait] and [LxFuture.wait]
  /// declare instance `wait` getters that shadow this extension when called on
  /// their concrete types. Calling `.wait` through an `LxReadable<LxStatus<T>>`
  /// view (for example `.asReadable.wait`) invokes this extension instead—which
  /// does not activate an inactive [LxAsyncComputed], waits on [LxIdle] rather
  /// than throwing, and throws [StateError] (not [LxCancelledException]) if
  /// closed while waiting.
  Future<T> get wait async {
    final s = value;
    if (s is LxSuccess<T>) return Future.value(s.value);
    if (s is LxError<T>) return Future.error(s.error, s.stackTrace);

    final terminalStatus = await stream.firstWhere(
      (status) => status is LxSuccess<T> || status is LxError<T>,
      orElse: () =>
          throw StateError('Async operation stream closed unexpectedly.'),
    );

    if (terminalStatus is LxSuccess<T>) return terminalStatus.value;
    final err = terminalStatus as LxError<T>;
    final trace = err.stackTrace;
    if (trace != null) Error.throwWithStackTrace(err.error, trace);
    throw err.error;
  }

  /// Pattern-matches the current [value] into a result of type [R].
  ///
  /// Reading [value] registers a reactive dependency when called inside
  /// `LWatch` or [LxComputed]. When [onIdle] is omitted, [LxIdle] falls back
  /// to [onWaiting].
  R when<R>({
    required R Function(T value) onSuccess,
    required R Function() onWaiting,
    required R Function(Object error, StackTrace? stackTrace) onError,
    R Function()? onIdle,
  }) =>
      value.when<R>(
        onSuccess: onSuccess,
        onWaiting: onWaiting,
        onError: onError,
        onIdle: onIdle,
      );

  /// Pattern-matches selected variants of the current [value], falling back to
  /// [orElse] for any unhandled state.
  ///
  /// Reading [value] registers a reactive dependency when called inside
  /// `LWatch` or [LxComputed].
  R maybeWhen<R>({
    R Function(T value)? onSuccess,
    R Function()? onWaiting,
    R Function(Object error, StackTrace? stackTrace)? onError,
    R Function()? onIdle,
    required R Function() orElse,
  }) =>
      value.maybeWhen<R>(
        onSuccess: onSuccess,
        onWaiting: onWaiting,
        onError: onError,
        onIdle: onIdle,
        orElse: orElse,
      );

  /// Creates an [LxWorker] dispatching callbacks by [LxStatus] variant.
  ///
  /// The caller owns the returned [LxWorker] and must `own(...)` or call
  /// [LxWorker.close] when no longer needed.
  LxWorker<LxStatus<T>> listen(
    void Function(T value) onSuccess, {
    void Function()? onIdle,
    void Function()? onWaiting,
    void Function(Object error)? onError,
    void Function(Object error, StackTrace stackTrace)? onProcessingError,
  }) {
    return LxWorker.watchStatus<T>(
      this,
      onIdle: onIdle,
      onWaiting: onWaiting,
      onSuccess: onSuccess,
      onError: onError,
      onProcessingError: onProcessingError,
    );
  }
}
