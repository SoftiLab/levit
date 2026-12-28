part of '../levit_flutter_core.dart';

/// Flutter runtime integration hooks for Levit.
///
/// Widget entry points such as [LScope], [LScope.async], [LView], [LView.async],
/// and [LScopedView] call [ensureInitialized] automatically. Direct root-scope
/// registrations via `Levit.put` or `context.levit.put` without an ancestor
/// [LScope] do not invoke [ensureInitialized] automatically, so call it during
/// app startup or in non-widget Flutter tests whenever a [LevitController]
/// owns a [ChangeNotifier] outside `LevitTestScope` or a widget tree.
///
/// ```dart
/// void main() {
///   LevitFlutter.ensureInitialized();
///   runApp(const MyApp());
/// }
/// ```
///
/// {@category Flutter Widgets & Interop}
abstract final class LevitFlutter {
  static final Object _changeNotifierAdapterToken = Object();
  static final Object _animationControllerAdapterToken = Object();

  /// Ensures Flutter-specific Levit integrations are registered.
  ///
  /// Safe to call repeatedly:
  /// - Enables default Flutter auto-linking unless the application explicitly
  ///   opted out via [Levit.disableAutoLinking].
  /// - Registers a [ChangeNotifier] disposal adapter so [LevitController.own]
  ///   and [LevitRef.own] dispose `TextEditingController`, `FocusNode`,
  ///   `ScrollController`, `ValueNotifier`, and custom [ChangeNotifier]
  ///   subclasses without an explicit `dispose:` callback.
  /// - Registers an [AnimationController] disposal adapter (an
  ///   [AnimationController] is not a [ChangeNotifier]).
  static void ensureInitialized() {
    LevitAutoLinkSpi.ensureDefaultAutoLinking();
    if (!LevitResourceDisposerSpi.hasAdapter(_changeNotifierAdapterToken)) {
      LevitResourceDisposerSpi.registerAdapter(
        token: _changeNotifierAdapterToken,
        matches: (resource) => resource is ChangeNotifier,
        dispose: (resource) => (resource as ChangeNotifier).dispose(),
      );
    }
    if (!LevitResourceDisposerSpi.hasAdapter(
      _animationControllerAdapterToken,
    )) {
      LevitResourceDisposerSpi.registerAdapter(
        token: _animationControllerAdapterToken,
        matches: (resource) => resource is AnimationController,
        dispose: (resource) => (resource as AnimationController).dispose(),
      );
    }
  }
}
