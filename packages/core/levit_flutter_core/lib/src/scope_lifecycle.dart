part of '../levit_flutter_core.dart';

/// Coordinates scope replacement and exposes completion beyond widget disposal.
///
/// A controller belongs to one [LScope] widget for that widget's lifetime.
/// Initialization is tracked before user callbacks run, including reentrant
/// replacement requests. Listener-triggered disposal still awaits resource drain.
///
/// By default a replacement waits for its predecessor to finish closing.
/// A finite [replacementTimeout] permits overlap. Initialization
/// failures, predecessors that fail to close, and predecessors that outlive the
/// limit are reported through [FlutterError.reportError].
///
/// ```dart
/// final controller = LScopeController();
/// // Pass to LScope(lifecycle: controller, ...) or LScope.async(...)
/// await controller.settled;
/// // On teardown / in tests:
/// await controller.dispose();
/// ```
///
/// {@category Flutter Widgets & Interop}
class LScopeController implements Listenable {
  /// Creates a scope lifecycle controller.
  ///
  /// Throws an [ArgumentError] if [replacementTimeout] is negative.
  LScopeController({
    this.replacementTimeout,
  }) {
    final limit = replacementTimeout;
    if (limit != null && limit.isNegative) {
      throw ArgumentError.value(
          limit, 'replacementTimeout', 'Must not be negative');
    }
  }

  /// How long a requested replacement waits for its predecessor to finish
  /// initializing and closing. The default, `null`, waits for both phases.
  /// A finite limit applies to their combined duration.
  ///
  /// When the limit passes, a [TimeoutException] is reported and the
  /// replacement starts while its predecessor keeps closing in the background.
  /// This limit does not apply to [dispose]. [LevitScope.drainTimeout] still
  /// bounds individual cleanup steps. For exclusive resources, also set the
  /// owning scope's drain timeout to `null` and ensure cleanup can finish.
  final Duration? replacementTimeout;

  final _ScopeChanges _changes = _ScopeChanges();
  final Completer<void> _closed = Completer<void>();
  final Zone _ownerZone = Zone.current;
  LevitScope? _scope;
  _ScopeRequest? _pending;
  _ScopeRequest? _lastRequest;
  bool _running = false;
  bool _closing = false;
  bool _waitingForInitialization = false;
  bool _ready = false;
  bool _changesDisposed = false;
  int _generation = 0;
  Future<void> _settled = Future<void>.value();
  Object? _error;
  StackTrace? _stackTrace;
  Object? _cleanupError;
  StackTrace? _cleanupStack;
  Completer<void>? _overdue;
  Timer? _deadline;

  /// The active [LevitScope], published only after initialization succeeds and
  /// while not closing; otherwise `null`.
  LevitScope? get scope => isReady ? _scope : null;

  /// Whether a scope is initialized and actively available via [scope].
  bool get isReady => _ready && !(_scope?.isClosing ?? true);

  /// Whether a scope replacement or initialization is currently running.
  ///
  /// Becomes `false` once terminal [dispose] begins, even while async drain is
  /// still in progress.
  bool get isLoading => _running && !_closing;

  /// The latest initialization failure, or the failure of terminal [dispose], if
  /// any.
  ///
  /// A predecessor that fails to close during a replacement is reported and
  /// does not set this value, because the new scope is usable.
  Object? get error => _error;

  /// The stack trace associated with [error], if any.
  StackTrace? get stackTrace => _stackTrace;

  /// Completes once all currently requested replacements have settled.
  /// Inspect [error] to distinguish readiness from a failed transition.
  Future<void> get settled => _settled;

  /// Completes once terminal cleanup finishes. Await [dispose] for errors.
  Future<void> get disposed => _closed.future;

  /// Registers [listener] for lifecycle state transitions.
  ///
  /// Silently no-ops after [disposed] completes (unlike Flutter's
  /// [ChangeNotifier], which throws after disposal).
  @override
  void addListener(VoidCallback listener) {
    if (_changesDisposed) return;
    _changes.addListener(listener);
  }

  /// Unregisters [listener].
  ///
  /// Silently no-ops after [disposed] completes.
  @override
  void removeListener(VoidCallback listener) {
    if (_changesDisposed) return;
    _changes.removeListener(listener);
  }

  /// Serializes scope replacement under [parent] with [name] and [initialize],
  /// coalescing rapid requests to the latest configuration.
  ///
  /// Throws a [StateError] if [dispose] has already started. The previous scope
  /// closes first, within [replacementTimeout]. If it fails to close, the error
  /// is reported and the replacement still opens.
  Future<void> replace({
    required LevitScope parent,
    required String name,
    required FutureOr<void> Function(LevitScope scope) initialize,
  }) {
    if (_closing) throw StateError('Scope lifecycle is closing.');
    _pending = _lastRequest = _ScopeRequest(parent, name, initialize);
    _generation++;
    _ready = false;
    _scope?.requestCancel();
    _error = null;
    _stackTrace = null;
    _startDeadline();
    _start();
    return settled;
  }

  /// Opens a new scope from the latest configuration, for example after its
  /// initialization failed.
  ///
  /// Throws a [StateError] if closing or if [replace] has never been called.
  Future<void> retry() {
    if (_closing) throw StateError('Scope lifecycle is closing.');
    final request = _lastRequest;
    if (request == null) throw StateError('No scope configuration to retry.');
    return replace(
      parent: request.parent,
      name: request.name,
      initialize: request.initialize,
    );
  }

  void _start() {
    if (_running) return;
    _running = true;
    final completion = Completer<void>();
    _settled = completion.future;
    unawaited(_runPump(completion));
  }

  Future<void> _runPump(Completer<void> completion) async {
    try {
      await _pump();
      while (_pending != null || (_closing && _scope != null)) {
        await _pump();
      }
    } catch (error, stack) {
      // Initialization errors are handled by _pump, and a predecessor that
      // fails to close is only reported. This is the terminal cleanup.
      _cleanupError = _error = error;
      _cleanupStack = _stackTrace = stack;
    } finally {
      _running = false;
      try {
        _changes.publish();
      } finally {
        completion.complete();
        // A listener may start terminal cleanup from this idle notification.
        // That new pump owns completion; it must drain before closed resolves.
        if (_closing && !_running && _scope == null && !_closed.isCompleted) {
          _closed.complete();
          _changesDisposed = true;
          _changes.dispose();
        }
      }
    }
  }

  // Closes the current scope. Only terminal cleanup surfaces its failure here:
  // a replacement must not depend on how its predecessor ended.
  Future<void> _release({bool overdue = false}) async {
    final previous = _scope;
    _scope = null;
    if (previous == null) return;
    var waiting = true;
    final disposal = Future<void>.sync(previous.dispose).catchError(
      (Object error, StackTrace stack) {
        if (waiting && _closing) Error.throwWithStackTrace(error, stack);
        _reportScopeCleanupError(error, stack);
      },
    );
    if (!overdue) overdue = !await _finished(disposal, replacing: !_closing);
    waiting = false;
    if (!overdue) return;
    _reportScopeError(
      TimeoutException(
        '${previous.name} is still closing. Its replacement opened without '
        'waiting for it',
        replacementTimeout,
      ),
      StackTrace.current,
      'while replacing a widget-owned Levit scope',
    );
  }

  // Waits for [work], and returns false if a replacement that needs it to finish
  // has waited for longer than the limit, or if terminal close interrupted an
  // initialization so that disposal can enforce `drainTimeout`.
  Future<bool> _finished(
    Future<void> work, {
    required bool replacing,
    bool interruptOnClose = false,
  }) async {
    if (replacementTimeout == null && !interruptOnClose) {
      await work;
      return true;
    }
    // Initialization and disposal of one predecessor share a single timer.
    final overdue = _overdue ??= Completer<void>();
    _waitingForInitialization = interruptOnClose;
    if (replacing) _startDeadline();
    try {
      var finished = false;
      await Future.any<void>([
        work.then((_) => finished = true),
        overdue.future,
      ]);
      return finished;
    } finally {
      _waitingForInitialization = false;
      if (!interruptOnClose || _deadline == null || overdue.isCompleted) {
        _stopDeadline();
        _overdue = null;
      }
    }
  }

  void _startDeadline() {
    final overdue = _overdue;
    final limit = replacementTimeout;
    if (limit == null || overdue == null || _closing || _deadline != null) {
      return;
    }
    _deadline = Timer(limit, overdue.complete);
  }

  void _stopDeadline() {
    _deadline?.cancel();
    _deadline = null;
  }

  Future<void> _pump() async {
    while (true) {
      if (_scope != null) await _release();
      if (_closing || _pending == null) return;
      final request = _pending!;
      _pending = null;
      final generation = _generation;
      LevitScope? created;
      try {
        created = request.parent.createScope(request.name);
        _scope = created;
        // Record admission before invoking user code: it may synchronously
        // request replacement or close before returning its future.
        final initializingScope = created;
        final initialization = created.runInitialization<void>(
          () => request.initialize(initializingScope),
        );
        if (initialization is Future) {
          final finished = await _finished(
            initialization,
            replacing: generation != _generation,
            interruptOnClose: true,
          );
          if (!finished) {
            // On terminal close, let the top of the loop run _release()
            // outside this initialization try/catch so cleanup failures surface.
            if (_closing) continue;
            await _release(overdue: true);
            continue;
          }
        }
        if (generation == _generation && !_closing && !created.isClosing) {
          _ready = true;
          _changes.publish();
          return;
        }
      } catch (error, stack) {
        if (generation == _generation && !_closing) {
          _error = error;
          _stackTrace = stack;
          _reportScopeError(
            error,
            stack,
            'while initializing a widget-owned Levit scope',
          );
          await _release();
          return;
        }
      }
      // A stale initializer can only retire its own captured generation.
    }
  }

  /// Initiates terminal cleanup and waits for initialization and resource drain.
  ///
  /// Idempotent: subsequent calls await [disposed] and rethrow the failure of the
  /// last scope's cleanup with its original [StackTrace]. Predecessors that
  /// outlived [replacementTimeout] are not awaited. Returns a future that fails
  /// with [StateError] via [LevitScope.assertCanDispose] if invoked from inside
  /// work currently draining on the active scope.
  Future<void> dispose() async {
    _scope?.assertCanDispose();
    _beginClose();
    await _awaitClose();
  }

  Future<void> _closeFromUnmount() {
    var inScopeBoundary = false;
    try {
      _scope?.assertCanDispose();
    } on StateError {
      inScopeBoundary = true;
    }
    _beginClose(deferToOwnerZone: inScopeBoundary);
    return _awaitClose();
  }

  void _beginClose({bool deferToOwnerZone = false}) {
    if (!_closing) {
      _closing = true;
      _ready = false;
      _pending = null;
      _generation++;
      _stopDeadline();
      _scope?.requestCancel();
      if (_waitingForInitialization &&
          _overdue != null &&
          !_overdue!.isCompleted) {
        _overdue!.complete();
      }
      if (deferToOwnerZone) {
        // Older fake_async queues the callback without preserving its zone.
        // A flush during initialization must still start cleanup in the owner.
        _ownerZone.scheduleMicrotask(_ownerZone.bindCallback(_start));
      } else {
        _start();
      }
    }
  }

  Future<void> _awaitClose() async {
    await disposed;
    if (_cleanupError != null) {
      Error.throwWithStackTrace(_cleanupError!, _cleanupStack!);
    }
  }
}

class _ScopeRequest {
  const _ScopeRequest(this.parent, this.name, this.initialize);
  final LevitScope parent;
  final String name;
  final FutureOr<dynamic> Function(LevitScope scope) initialize;
}

void _reportScopeCleanupError(Object error, StackTrace stack) =>
    _reportScopeError(error, stack, 'while closing a widget-owned Levit scope');

void _reportScopeError(Object error, StackTrace? stack, String context) {
  FlutterError.reportError(
    FlutterErrorDetails(
      exception: error,
      stack: stack,
      library: 'levit_flutter_core',
      context: ErrorDescription(context),
    ),
  );
}

class _ScopeChanges extends ChangeNotifier {
  void publish() => notifyListeners();
}
