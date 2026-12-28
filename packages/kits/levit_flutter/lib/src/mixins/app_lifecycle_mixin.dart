part of '../lifecycle_mixins.dart';

/// A mixin that connects a [LevitController] to the Flutter application lifecycle.
///
/// Automatically registers a [WidgetsBindingObserver] during [onInit] and
/// detaches it on [requestCancel] and [onClose]. Subclasses overriding
/// [onInit], [requestCancel], or [onClose] must delegate to `super`.
///
/// ```dart
/// class SyncController extends LevitController with LevitAppLifecycleMixin {
///   @override
///   void onAppResumed() {
///     refreshFeed();
///   }
/// }
/// ```
///
/// {@category Flutter Widgets & Interop}
mixin LevitAppLifecycleMixin on LevitController {
  _LifecycleObserver? _appObserver;

  @override
  void onInit() {
    super.onInit();
    _appObserver ??= _LifecycleObserver(this, _handleAppState);
  }

  void _detachAppObserver() {
    _appObserver?.detach();
    _appObserver = null;
  }

  @override
  void requestCancel() {
    _detachAppObserver();
    super.requestCancel();
  }

  @override
  FutureOr<void> onClose() =>
      _closeAfterDetaching(_detachAppObserver, super.onClose);

  /// Called when the application is visible and responding to user input
  /// ([AppLifecycleState.resumed]).
  void onAppResumed() {}

  /// Called when the application is not visible to the user and running in the
  /// background ([AppLifecycleState.paused]).
  void onAppPaused() {}

  /// Called when the application is inactive and not receiving user input
  /// ([AppLifecycleState.inactive]).
  void onAppInactive() {}

  /// Called when the Flutter engine is detached from any host views
  /// ([AppLifecycleState.detached]).
  void onAppDetached() {}

  /// Called when all views of the application are hidden
  /// ([AppLifecycleState.hidden]).
  void onAppHidden() {}

  void _handleAppState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        onAppResumed();
      case AppLifecycleState.paused:
        onAppPaused();
      case AppLifecycleState.inactive:
        onAppInactive();
      case AppLifecycleState.detached:
        onAppDetached();
      case AppLifecycleState.hidden:
        onAppHidden();
    }
  }
}
