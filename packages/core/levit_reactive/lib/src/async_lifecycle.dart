part of 'reactive_library.dart';

/// Advanced SPI contract for cooperative cancellation and drain of an async
/// reactive producer (`package:levit_reactive/spi.dart`).
///
/// Intended for lifecycle owners (such as `LevitScope` and `LevitController`)
/// rather than application code.
///
/// {@category SPI}
abstract interface class LxAsyncResource {
  /// Stops admission and requests cancellation without claiming completion.
  void requestCancel();

  /// Waits for all admitted work and its cleanup.
  Future<void> drain();
}

/// Exception signalling that a reactive execution was cooperatively cancelled.
///
/// {@category Reactive State}
final class LxCancelledException implements Exception {
  /// Creates a reactive cancellation exception.
  const LxCancelledException();

  @override
  String toString() => 'Reactive execution was cancelled.';
}

/// Cleanup failures collected after every admitted operation has settled.
///
/// {@category Reactive State}
final class LxCleanupException implements Exception {
  /// Creates an aggregate cleanup exception, flattening nested
  /// [LxCleanupException] instances and deduplicating identical errors.
  LxCleanupException(Iterable<AsyncError> failures)
      : failures = List<AsyncError>.unmodifiable(_flatten(failures));

  static Iterable<AsyncError> _flatten(Iterable<AsyncError> failures) sync* {
    final seen = Set<Object>.identity();
    Iterable<AsyncError> expand(Iterable<AsyncError> items) sync* {
      for (final item in items) {
        if (item.error is LxCleanupException) {
          yield* expand((item.error as LxCleanupException).failures);
        } else if (seen.add(item.error)) {
          yield item;
        }
      }
    }

    yield* expand(failures);
  }

  /// Unmodifiable list of distinct cleanup failures in collection order.
  final List<AsyncError> failures;

  @override
  String toString() => 'LxCleanupException(${failures.length} failures)';
}

/// Cooperative cancellation context for one reactive execution.
///
/// Cancellation does not abort a running [Future] automatically; callbacks
/// check [isCancelled], call [throwIfCancelled], or await [cancelled].
///
/// ```dart
/// final results = LxComputed.async(() async {
///   final ctx = LxExecutionContext.current;
///   final data = await api.search(query(), cancelled: ctx?.cancelled);
///   ctx?.throwIfCancelled();
///   return data;
/// });
/// ```
///
/// {@category Reactive State}
final class LxExecutionContext {
  LxExecutionContext._(this._owner) : _parent = _pruned(current);

  static final Object _zoneKey = Object();
  final Object _owner;
  LxExecutionContext? _parent;
  Completer<void>? _cancelled;
  bool _isCancelled = false;
  bool _completed = false;

  /// The context of the current worker/computed callback, if any.
  static LxExecutionContext? get current => Zone.current[_zoneKey];

  // Drops finished executions, which can no longer wait for anything, so that
  // a chain of runs does not keep all of its predecessors alive.
  static LxExecutionContext? _pruned(LxExecutionContext? context) {
    LxExecutionContext? skipFinished(LxExecutionContext? context) {
      while (context != null && context._completed) {
        context = context._parent;
      }
      return context;
    }

    final nearest = skipFinished(context);
    for (var node = nearest; node != null; node = node._parent) {
      node._parent = skipFinished(node._parent);
    }
    return nearest;
  }

  /// Whether [resource] is executing in the current asynchronous context.
  static bool _isExecuting(Object resource) {
    var context = current;
    while (context != null) {
      if (!context._completed && identical(context._owner, resource)) {
        return true;
      }
      context = context._parent;
    }
    return false;
  }

  /// Whether cooperative cancellation has been requested for this execution.
  bool get isCancelled => _isCancelled;

  /// Completes when cancellation is requested, not when work has finished.
  Future<void> get cancelled {
    final completer = _cancelled ??= Completer<void>();
    if (_isCancelled && !completer.isCompleted) completer.complete();
    return completer.future;
  }

  /// Throws [LxCancelledException] if [isCancelled] is `true`.
  void throwIfCancelled() {
    if (_isCancelled) throw const LxCancelledException();
  }

  void _cancel() {
    if (_isCancelled) return;
    _isCancelled = true;
    _cancelled?.complete();
  }

  void _complete() {
    _completed = true;
  }

  R _run<R>(R Function() action) => _ZoneFrame.run({_zoneKey: this}, action);
}

/// Tracks completion separately from cancellation; shared by async sources.
mixin _LxAsyncLifecycle<T> on LxBase<T> implements LxAsyncResource {
  Set<Future<void>>? _pendingWork;
  Set<LxExecutionContext>? _executionContexts;
  List<AsyncError>? _cleanupFailures;
  bool _workCancelled = false;
  Future<void>? _asyncCloseFuture;

  LxExecutionContext _newExecution({bool cancelPrevious = false}) {
    final contexts = _executionContexts;
    if (cancelPrevious && contexts != null) {
      for (final context in contexts) {
        context._cancel();
      }
    }
    final context = LxExecutionContext._(this);
    if (_workCancelled) context._cancel();
    (_executionContexts ??= {}).add(context);
    return context;
  }

  /// Tracks an execution until it settles. Its own outcome is already handled,
  /// so an error here comes from code that observed the result.
  void _trackExecution(Future<void> future, [LxExecutionContext? context]) =>
      _trackWork(
        future.then<void>((_) {}, onError: _reportObserverError),
        context,
      );

  /// Reports an error that no caller is left to receive.
  ///
  /// It surfaces now instead of waiting for [dispose]. Once cleanup has started,
  /// it is part of the cleanup failure.
  void _reportObserverError(Object error, StackTrace stackTrace) {
    if (_workCancelled) {
      (_cleanupFailures ??= []).add(AsyncError(error, stackTrace));
    } else {
      Zone.current.handleUncaughtError(error, stackTrace);
    }
  }

  void _trackWork(Future<void> future, [LxExecutionContext? context]) {
    final pending = _pendingWork ??= {};
    late final Future<void> tracked;
    void finish() {
      pending.remove(tracked);
      if (context != null) {
        context._complete();
        _executionContexts?.remove(context);
      }
    }

    tracked = future.then<void>(
      (_) => finish(),
      onError: (Object error, StackTrace stack) {
        (_cleanupFailures ??= []).add(AsyncError(error, stack));
        finish();
      },
    );
    pending.add(tracked);
  }

  @override
  void requestCancel() {
    _workCancelled = true;
    final contexts = _executionContexts;
    if (contexts != null) {
      for (final context in contexts) {
        context._cancel();
      }
    }
  }

  @override
  Future<void> drain() async {
    if (LxExecutionContext._isExecuting(this)) {
      throw StateError(
        'An execution cannot await disposal of its own producer.',
      );
    }
    final pending = _pendingWork;
    if (pending != null) {
      while (pending.isNotEmpty) {
        await Future.wait(pending.toList());
      }
    }
    final failures = _cleanupFailures;
    if (failures != null && failures.isNotEmpty) {
      throw LxCleanupException(failures);
    }
  }

  @override
  Future<void> dispose() {
    if (LxExecutionContext._isExecuting(this)) {
      throw StateError(
        'An execution cannot dispose its own producer; request cancellation instead.',
      );
    }
    if (_asyncCloseFuture != null) return _asyncCloseFuture!;
    requestCancel();
    final baseClose = super.dispose();
    final failures = <AsyncError>[];
    return _asyncCloseFuture = Future.wait([
      for (final operation in [baseClose, drain()])
        operation.catchError((Object error, StackTrace stack) {
          failures.add(AsyncError(error, stack));
        }),
    ]).then((_) {
      if (failures.isNotEmpty) throw LxCleanupException(failures);
    });
  }
}
