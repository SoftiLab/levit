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

// Allocated only for synchronous reentry. Do not retain the scope in a
// completed future. A disposer can capture this future but cannot await it.
final class _ReentrantDisposal implements Future<void> {
  _ReentrantDisposal(this._completion);
  final Future<void> _completion;

  Future<void> get _join {
    final current = LevitScope._currentInitialization;
    if (current != null &&
        current.active &&
        identical(current.scope._disposeFuture, this)) {
      return Future<void>.error(
          StateError('A resource cannot await its own scope disposal.'));
    }
    return _completion;
  }

  @override
  Stream<void> asStream() => _join.asStream();

  @override
  Future<void> catchError(Function onError, {bool Function(Object)? test}) =>
      _join.catchError(onError, test: test);

  @override
  Future<R> then<R>(FutureOr<R> Function(void value) onValue,
          {Function? onError}) =>
      _join.then(onValue, onError: onError);

  @override
  Future<void> timeout(Duration timeLimit,
          {FutureOr<void> Function()? onTimeout}) =>
      _join.timeout(timeLimit, onTimeout: onTimeout);

  @override
  Future<void> whenComplete(FutureOr<void> Function() action) =>
      _join.whenComplete(action);
}
