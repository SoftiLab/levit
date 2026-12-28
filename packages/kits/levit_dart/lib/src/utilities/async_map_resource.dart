part of '../kit_library.dart';

/// One task execution owned by a keyed resource.
class _AsyncProducer<T> extends LxFuture<T> {
  final LevitTaskExecution<T> execution;
  final void Function(_AsyncProducer<T>) _released;
  final List<DateTime?> _stamp;
  Future<void>? _queryClose;

  factory _AsyncProducer._(
    LevitTaskExecution<T> execution,
    void Function(_AsyncProducer<T>) released,
    DateTime Function() now,
    LxStatus<T>? previous, {
    required bool isSensitive,
  }) {
    final stamp = <DateTime?>[null];
    return _AsyncProducer._internal(
      execution,
      released,
      stamp,
      execution.result.then((value) {
        stamp[0] = now();
        return value;
      }),
      previous,
      isSensitive: isSensitive,
    );
  }

  _AsyncProducer._internal(
    this.execution,
    this._released,
    this._stamp,
    Future<T> trackedResult,
    LxStatus<T>? previous, {
    required super.isSensitive,
  }) : super(trackedResult, previous: previous);

  DateTime? get succeededAt => _stamp[0];
  @override
  void requestCancel() {
    execution.cancel();
    super.requestCancel();
  }

  @override
  Future<void> dispose() {
    // Only the owning map can reach this producer. Its public wait boundaries
    // reject self-joins before starting or joining retirement.
    return _queryClose ??= () async {
      try {
        await super.dispose();
        final failure = execution._takeCleanupFailure();
        if (failure != null) throw LevitDisposalException.aggregate([failure]);
      } finally {
        _released(this);
      }
    }();
  }
}

final class _AsyncMapFrame<T> {
  final LxStatus<T>? data;
  final bool hasData;
  final bool replacing;
  final AsyncError? failure;
  const _AsyncMapFrame(
    this.data,
    this.hasData, {
    this.replacing = false,
    this.failure,
  });

  LxStatus<T> read() {
    final issue = failure;
    if (issue != null) Error.throwWithStackTrace(issue.error, issue.stackTrace);
    if (!hasData) throw StateError('Resource has no published value.');
    return data as LxStatus<T>;
  }
}

final class _AsyncMapResource<T>
    implements LxReadable<LxStatus<T>>, LxAsyncResource {
  final _AsyncProducer<T> Function() _create;
  final String? name;
  final LxVar<_AsyncMapFrame<T>> _state;
  _AsyncProducer<T>? _current;
  void Function()? _listener;
  bool _started = false;
  bool _closing = false;
  Future<void>? _replacement;
  Future<void>? _cleanup;
  Future<void>? _closingFuture;
  final List<AsyncError> _failures = [];

  _AsyncMapResource(
    this._create, {
    this.name,
    String? ownerId,
    void Function(bool active)? onActivityChanged,
  }) : _state = LxSpi.createOwned(
          () => LxVar(
            _AsyncMapFrame<T>(null, false),
            name: name,
            isSensitive: true,
            onListen: onActivityChanged == null
                ? null
                : () => onActivityChanged(true),
            onCancel: onActivityChanged == null
                ? null
                : () => onActivityChanged(false),
          ),
        ) {
    if (ownerId != null) _state.ownerId = ownerId;
  }

  @override
  int get id => _state.id;

  bool get isClosed => _closing;
  bool get isActive => _state.hasListener;
  bool get isReplacing => _state.value.replacing;
  LxStatus<T>? get lastValue => _state.value.data;
  Object? get refreshError => _state.value.failure?.error;

  void _ensureOpen() {
    if (_closing) throw StateError('Resource is closing.');
  }

  void _start() {
    _ensureOpen();
    if (_started) return;
    _started = true;
    _attach();
  }

  void _attach() {
    try {
      final next = Lx.untracked(() => LxSpi.createOwned(_create));
      next.name ??= name;
      next.ownerId ??= _state.ownerId;
      _current = next;
      void publish() {
        if (_closing || !identical(_current, next)) return;
        final data = Lx.untracked(() => next.value);
        _state.value = _AsyncMapFrame(data, true);
      }

      _listener = publish;
      next.addListener(publish);
      final initial = Lx.untracked(() => next.value);
      _state.value = _AsyncMapFrame(initial, true);
    } catch (error, stack) {
      _publishFailure(error, stack);
      rethrow;
    }
  }

  void _publishFailure(Object error, StackTrace stack) {
    if (!_closing) {
      final previous = Lx.untracked(() => _state.value);
      _state.value = _AsyncMapFrame(
        previous.data,
        previous.hasData,
        failure: AsyncError(error, stack),
      );
    }
  }

  @override
  LxStatus<T> get value {
    try {
      _start();
    } catch (_) {
      // Subscribe to the state notifier even when startup fails.
      // ignore: unnecessary_statements
      _state.value;
      rethrow;
    }
    return _state.value.read();
  }

  LxStatus<T> readStatus() {
    final frame = _state.value;
    final prior = frame.data ?? LxIdle<T>();
    final issue = frame.failure;
    if (issue != null) {
      return LxError<T>.fromPrevious(issue.error, issue.stackTrace, prior);
    }
    if (frame.replacing) return LxWaiting<T>.fromPrevious(prior);
    return frame.read();
  }

  _AsyncProducer<T> get producer {
    _start();
    return _current!;
  }

  @override
  void addListener(void Function() listener) {
    _ensureOpen();
    try {
      _start();
    } finally {
      _state.addListener(listener);
    }
  }

  @override
  void removeListener(void Function() listener) =>
      _state.removeListener(listener);

  @override
  Stream<LxStatus<T>> get stream => _state.stream.map((frame) => frame.read());

  _AsyncProducer<T>? _detach() {
    final previous = _current;
    final listener = _listener;
    _current = null;
    _listener = null;
    if (previous != null && listener != null) {
      previous.removeListener(listener);
    }
    return previous;
  }

  Future<void> _release(
    _AsyncProducer<T> previous, {
    bool cancel = true,
  }) async {
    final errors = <AsyncError>[];
    if (cancel) previous.requestCancel();
    try {
      await previous.dispose();
    } catch (e, s) {
      errors.add(AsyncError(e, s));
    }
    if (errors.isNotEmpty) throw LxCleanupException(errors);
  }

  Future<void> refresh() {
    _ensureOpen();
    if (_replacement case final pending?) return pending;
    final c = Completer<void>();
    _replacement = c.future;
    c.future.ignore();
    final old = _detach();
    final previous = Lx.untracked(() => _state.value);
    _started = true;
    unawaited(() async {
      try {
        if (old != null) {
          final barrier = Completer<void>();
          _cleanup = barrier.future;
          barrier.future.ignore();
          try {
            _state.value = _AsyncMapFrame(
              previous.data,
              previous.hasData,
              replacing: true,
            );
          } finally {
            barrier.complete(_release(old));
          }
        }
        if (_cleanup case final pending?) {
          try {
            await pending;
          } finally {
            _cleanup = null;
          }
        }
        if (_closing) throw const LxCancelledException();
        _attach();
        if (_closing) throw const LxCancelledException();
        c.complete();
      } catch (e, s) {
        _publishFailure(e, s);
        c.completeError(e, s);
      } finally {
        _replacement = null;
      }
    }());
    return c.future;
  }

  @override
  void requestCancel() {
    if (_closing) return;
    _closing = true;
    _current?.requestCancel();
  }

  @override
  Future<void> drain() async {
    final errors = <AsyncError>[];
    for (final operation in [_replacement, _cleanup]) {
      if (operation != null) {
        try {
          await operation;
        } on LxCancelledException {
          // Cancellation is expected once the resource is closing.
        } catch (e, s) {
          errors.add(AsyncError(e, s));
        }
      }
    }
    final current = _current;
    if (current != null) {
      await current.drain();
    }
    if (errors.isNotEmpty) throw LxCleanupException(errors);
  }

  Future<void> close() {
    if (_closingFuture case final pending?) return pending;
    final c = Completer<void>();
    _closingFuture = c.future;
    requestCancel();
    unawaited(() async {
      try {
        await drain();
      } catch (e, s) {
        _failures.add(AsyncError(e, s));
      }
      final current = _detach();
      if (current != null) {
        try {
          await _release(current, cancel: false);
        } catch (e, s) {
          _failures.add(AsyncError(e, s));
        }
      }
      try {
        await _state.dispose();
      } catch (e, s) {
        _failures.add(AsyncError(e, s));
      }
      if (_failures.isEmpty) {
        c.complete();
      } else {
        c.completeError(LxCleanupException(_failures));
      }
    }());
    return c.future;
  }
}
