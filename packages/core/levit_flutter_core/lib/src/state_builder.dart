part of '../levit_flutter_core.dart';

/// A widget that creates and owns local reactive state for its subtree:
/// Flutter's [StatefulBuilder], but reactive.
///
/// [create] runs once, on the first build, and its result is kept for the
/// lifetime of this element: parent rebuilds and new [create] closures do not
/// recreate it. Give the widget a different [Key] to start over with fresh
/// state. [builder] receives that state and is watched like [LWatch]: any
/// reactive read during [builder] rebuilds it when it changes. Both callbacks
/// bridge the nearest [LScope], so [create] can resolve dependencies with
/// `Levit.find`.
///
/// **Ownership:** this widget closes the reactives [create] allocates,
/// including those in records or plain objects. This works without an
/// [LScope]. Existing reactives and fields explicitly owned by a controller,
/// store or [LevitStateMixin] are borrowed, even on their first lazy read.
/// Non-reactive resources (a [TextEditingController], a [FocusNode]) are not
/// tracked: release them in [dispose].
///
/// **Unmount order:** [dispose] starts first, then the captured reactives
/// start closing in reverse creation order. Flutter does not wait for
/// asynchronous cleanup. Sync and async failures are reported through
/// [FlutterError.reportError] and do not stop the remaining cleanup.
///
/// **Auto-linking disabled:** after [Levit.disableAutoLinking] nothing is
/// captured, so ownership is fully manual: close what [create] made in
/// [dispose].
///
/// If [create] throws, the reactives it already created are closed, the
/// error surfaces as a build error, and the next build calls [create] again.
///
/// **When to use which builder:**
/// - [LStateBuilder]: ephemeral UI state that belongs to this subtree only
///   (hover, expanded, a local draft).
/// - [LBuilder] / [LWatch]: observe reactives that something else owns.
/// - [LSelectorBuilder]: a local derived value over state owned elsewhere.
/// - [LevitStateMixin]: a full [StatefulWidget] that also needs vsync,
///   keep-alive, restoration, or lifecycle hooks.
/// - A controller in a scope: state shared across widgets or that holds
///   business logic.
///
/// ```dart
/// LStateBuilder(
///   create: () => (hovered: false.lx, taps: 0.lx),
///   builder: (context, s) => MouseRegion(
///     onEnter: (_) => s.hovered.value = true,
///     onExit: (_) => s.hovered.value = false,
///     child: GestureDetector(
///       onTap: () => s.taps.value++,
///       child: Text('${s.hovered() ? 'Hovered' : 'Idle'} (${s.taps()})'),
///     ),
///   ),
/// );
/// ```
///
/// {@category Flutter Widgets & Interop}
class LStateBuilder<S> extends Widget {
  /// Creates the local state. Called once per mounted element, on its first
  /// build, inside an auto-link capture zone.
  final S Function() create;

  /// Builds the subtree from the local state. Reactive reads are tracked.
  final Widget Function(BuildContext context, S state) builder;

  /// Optional cleanup invoked on unmount before captured reactives close.
  /// A returned future is observed for errors without delaying unmount.
  final FutureOr<void> Function(S state)? dispose;

  /// Creates a widget that owns the state returned by [create].
  const LStateBuilder({
    super.key,
    required this.create,
    required this.builder,
    this.dispose,
  });

  @override
  Element createElement() => _LStateBuilderElement<S>(this);
}

class _LStateBuilderElement<S> extends ComponentElement
    with _LReactiveElementMixin<LStateBuilder<S>> {
  _LStateBuilderElement(super.widget);

  bool _hasState = false;
  late S _state;
  List<LxReactive> _captured = const [];

  void _ensureState() {
    if (_hasState) return;
    LevitFlutter.ensureInitialized();
    final create = (widget as LStateBuilder<S>).create;
    final ownerId = 'LStateBuilder#$_monitorViewId';
    (S, List<LxReactive>) run() =>
        LevitAutoLinkSpi.runCapturing(create, ownerId: ownerId);

    final scope = _resolveNearestScope();
    final (S, List<LxReactive>) created;
    if (scope == null || identical(scope, Ls.currentScope)) {
      created = run();
    } else {
      final previous = LsSpi.enterSyncScope(scope);
      try {
        created = run();
      } finally {
        LsSpi.exitSyncScope(previous);
      }
    }
    _state = created.$1;
    _captured = created.$2;
    _hasState = true;
  }

  @override
  void update(LStateBuilder<S> newWidget) {
    super.update(newWidget);
    rebuild(force: true);
  }

  @override
  Widget build() {
    _ensureState();
    final builder = (widget as LStateBuilder<S>).builder;
    final state = _state;
    return LWatch(() => builder(this, state));
  }

  @override
  void unmount() {
    if (_hasState) {
      final state = _state;
      final captured = _captured;
      _hasState = false;
      _captured = const [];
      final dispose = (widget as LStateBuilder<S>).dispose;
      if (dispose != null) _runCleanup(() => dispose(state));
      for (final reactive in captured.reversed) {
        _runCleanup(reactive.close);
      }
    }
    super.unmount();
  }

  static void _runCleanup(FutureOr<void> Function() cleanup) {
    try {
      final result = cleanup();
      if (result is Future) {
        unawaited(
            result.then<void>((_) {}, onError: _reportBuilderCleanupError));
      }
    } catch (error, stackTrace) {
      _reportBuilderCleanupError(error, stackTrace);
    }
  }
}

void _reportBuilderCleanupError(Object error, StackTrace stackTrace) {
  _reportWidgetCleanupError(
    error,
    stackTrace,
    'while releasing LStateBuilder-owned state',
  );
}
