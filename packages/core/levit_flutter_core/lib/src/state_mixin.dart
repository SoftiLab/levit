part of '../levit_flutter_core.dart';

/// Adds Levit resource ownership to an ordinary Flutter [State].
///
/// The mixin is an addition to Flutter's [State], not a replacement: the
/// widget keeps its own lifecycle (`initState`, `didUpdateWidget`,
/// `didChangeDependencies`, `dispose`) and composes with Flutter's other
/// `State` mixins such as [SingleTickerProviderStateMixin],
/// [AutomaticKeepAliveClientMixin], and [RestorationMixin]. It only adds
/// [own] and the `lx*` shorthands, and releases everything owned when the
/// `State` is disposed.
///
/// Wrap resources created here with [own] (or an `lx*` shorthand) as
/// `late final`. Leave borrowed controller fields with their owner. Unlike a
/// [LevitController] registered in a scope, a [State] is never created inside
/// an auto-link capture zone, so a bare `late final x = 0.lx` is **not**
/// closed automatically. The `unowned_levit_resource` rule in `levit_lints`
/// flags such fields.
///
/// The mixin does not resolve dependencies or watch anything: resolve with
/// `context.levit.find` and wrap the parts that change in [LWatch].
///
/// **Disposal:** [dispose] releases owned resources synchronously in reverse
/// ownership order (LIFO) before calling `super.dispose()`. Apply the mixin
/// after ticker mixins (`with SingleTickerProviderStateMixin, LevitStateMixin`)
/// so an owned [AnimationController] is disposed before the ticker provider
/// verifies that no ticker is still active. Cleanup failures, synchronous or
/// asynchronous, are reported through [FlutterError.reportError] and never
/// prevent the remaining resources or `super.dispose()` from running.
///
/// ```dart
/// class _SpinnerState extends State<Spinner>
///     with SingleTickerProviderStateMixin, LevitStateMixin {
///   late final spin = own(
///     AnimationController(vsync: this, duration: const Duration(seconds: 1)),
///   );
///   late final hovered = own(false.lx);
///
///   @override
///   void initState() {
///     super.initState();
///     spin.repeat();
///   }
///
///   @override
///   Widget build(BuildContext context) => MouseRegion(
///         onEnter: (_) => hovered.value = true,
///         onExit: (_) => hovered.value = false,
///         child: RotationTransition(
///           turns: spin,
///           child: LWatch(() => Icon(Icons.star, size: hovered() ? 48 : 32)),
///         ),
///       );
/// }
/// ```
///
/// {@category Flutter Widgets & Interop}
mixin LevitStateMixin<W extends StatefulWidget> on State<W> {
  LinkedHashSet<Object>? _levitOwned;
  Map<Object, FutureOr<void> Function()>? _levitDisposers;
  bool _levitDisposed = false;
  String? _levitOwnerId;

  /// Diagnostic owner id assigned to owned reactives that have none yet.
  String get _ownerId => _levitOwnerId ??=
      '$runtimeType#${identityHashCode(this).toRadixString(16)}';

  /// Registers [resource] for release when this [State] is disposed and
  /// returns it.
  ///
  /// Supports the same resources as [LevitController.own]: [LxReactive],
  /// [LevitDisposable], [StreamSubscription], [Timer], [Sink], cleanup
  /// callbacks, [AnimationController]s and Flutter [ChangeNotifier]s such as
  /// [TextEditingController], [FocusNode], and [ScrollController]. An explicit
  /// [dispose] callback takes precedence over the built-in adapters.
  ///
  /// Owning the same object twice keeps its original position; the first
  /// explicit [dispose] callback registered for it wins. Passing `null`
  /// returns `null` without registering. Owned [LxReactive]s without an
  /// owner id are tagged with this state's id for monitoring.
  ///
  /// Throws a [StateError] after [dispose] has started, and an
  /// [ArgumentError] when [dispose] is `null` and no adapter can release
  /// [resource].
  T own<T>(T resource, {FutureOr<void> Function(T resource)? dispose}) {
    if (_levitDisposed) {
      throw StateError('$runtimeType cannot own resources after dispose.');
    }
    if (resource == null) return resource;
    final object = resource as Object;
    final owned = _levitOwned ??= () {
      // Registers the ChangeNotifier adapter used by Flutter resources.
      LevitFlutter.ensureInitialized();
      return LinkedHashSet<Object>.identity();
    }();
    if (dispose == null && !LevitResourceDisposerSpi.canDispose(object)) {
      throw ArgumentError(
        'Supply an explicit dispose callback for ${object.runtimeType}.',
        'resource',
      );
    }
    owned.add(object);
    if (dispose != null) {
      (_levitDisposers ??= Map.identity()).putIfAbsent(
        object,
        () => () => dispose(resource),
      );
    }
    if (object is LxReactive &&
        (LevitAutoLinkSpi.releaseFromCapture(object) ||
            object.ownerId == null)) {
      object.ownerId = _ownerId;
    }
    return resource;
  }

  /// Creates a synchronous [LxComputed] and registers it with [own].
  ///
  /// Parameters match [LevitController.lxComputed].
  ///
  /// ```dart
  /// late final label = lxComputed(() => hovered() ? 'Open' : 'Closed');
  /// ```
  LxComputed<T> lxComputed<T>(
    T Function() compute, {
    bool Function(T previous, T current)? equals,
    bool staticDeps = false,
    bool eager = false,
    String? name,
    bool isSensitive = false,
  }) =>
      own(
        LxComputed<T>(
          compute,
          equals: equals,
          staticDeps: staticDeps,
          eager: eager,
          name: name,
          isSensitive: isSensitive,
        ),
      );

  /// Creates an asynchronous [LxAsyncComputed] and registers it with [own].
  ///
  /// Parameters match [LevitController.lxAsyncComputed]. Pending work is
  /// cancelled when the reactive is closed during [dispose].
  ///
  /// First activation enters [LxWaiting]. Set [emitWaitingOnRecompute] to
  /// `true` to enter [LxWaiting] again on recomputation, retaining the last
  /// value. A non-null setting overrides the deprecated [showWaiting] alias
  /// (removed in 0.4.0). The effective default is `false`.
  LxAsyncComputed<T> lxAsyncComputed<T>(
    Future<T> Function() compute, {
    bool Function(T previous, T current)? equals,
    bool? emitWaitingOnRecompute,
    @Deprecated('Use emitWaitingOnRecompute. Removal planned for 0.4.0.')
    bool showWaiting = false,
    bool staticDeps = false,
    T? initial,
    String? name,
    bool isSensitive = false,
    LxAsyncConcurrency concurrency = LxAsyncConcurrency.latest,
  }) =>
      own(
        LxAsyncComputed<T>(
          compute,
          equals: equals,
          emitWaitingOnRecompute: emitWaitingOnRecompute ?? showWaiting,
          staticDeps: staticDeps,
          initial: initial,
          name: name,
          isSensitive: isSensitive,
          concurrency: concurrency,
        ),
      );

  /// Creates a deferred [LxStream] and registers it with [own].
  ///
  /// Parameters match [LevitController.lxStream]. The stream subscription is
  /// cancelled when the reactive is closed during [dispose].
  LxStream<T> lxStream<T>(
    Stream<T> Function() factory, {
    T? initial,
    LxStreamCompletionPolicy completionPolicy = LxStreamCompletionPolicy.close,
    String? name,
    bool isSensitive = false,
  }) =>
      own(
        LxStream<T>.defer(
          factory,
          initial: initial,
          completionPolicy: completionPolicy,
          name: name,
          isSensitive: isSensitive,
        ),
      );

  /// Creates an [LxFuture] and registers it with [own].
  ///
  /// Parameters match [LevitController.lxFuture].
  LxFuture<T> lxFuture<T>(
    Future<T> future, {
    T? initial,
    String? name,
    bool isSensitive = false,
  }) =>
      own(
        LxFuture<T>(
          future,
          initial: initial,
          name: name,
          isSensitive: isSensitive,
        ),
      );

  /// Creates a borrowing [LevitValueListenable] for [source] and registers it
  /// with [own]. Disposal unsubscribes without closing [source].
  LevitValueListenable<T> lxValueListenable<T>(LxReadable<T> source) =>
      own(source.asValueListenable());

  /// Releases owned resources in reverse ownership order, then calls
  /// `super.dispose()`.
  ///
  /// Each resource is released independently; failures are reported through
  /// [FlutterError.reportError] and do not stop the remaining cleanup.
  /// Asynchronous cleanup continues after this method returns and reports its
  /// failures the same way.
  @override
  @protected
  @mustCallSuper
  void dispose() {
    _levitDisposed = true;
    final owned = _levitOwned;
    final disposers = _levitDisposers;
    _levitOwned = null;
    _levitDisposers = null;
    try {
      if (owned != null) {
        for (final resource in owned.toList(growable: false).reversed) {
          try {
            final disposer = disposers?[resource];
            final cleanup = disposer != null
                ? disposer()
                : LevitResourceDisposerSpi.disposeResource(resource);
            if (cleanup is Future) {
              unawaited(
                cleanup.then<void>((_) {}, onError: _reportStateCleanupError),
              );
            }
          } catch (error, stackTrace) {
            _reportStateCleanupError(error, stackTrace);
          }
        }
      }
    } finally {
      super.dispose();
    }
  }
}

void _reportStateCleanupError(Object error, StackTrace stackTrace) {
  _reportWidgetCleanupError(
    error,
    stackTrace,
    'while releasing a State-owned Levit resource',
  );
}

void _reportWidgetCleanupError(
  Object error,
  StackTrace stackTrace,
  String context,
) {
  FlutterError.reportError(
    FlutterErrorDetails(
      exception: error,
      stack: stackTrace,
      library: 'levit_flutter_core',
      context: ErrorDescription(context),
    ),
  );
}
