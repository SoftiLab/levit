part of '../lifecycle_mixins.dart';

/// A mixin that synchronizes [LevitLoopEngine] services with the Flutter
/// application lifecycle.
///
/// Automatically calls [LevitLoopEngine.pauseAllServices] when the app enters
/// [AppLifecycleState.paused], [AppLifecycleState.inactive],
/// [AppLifecycleState.hidden], or [AppLifecycleState.detached], and calls
/// [LevitLoopEngine.resumeAllServices] when the app returns to
/// [AppLifecycleState.resumed].
///
/// Services marked `permanent: true` remain running unless
/// [pausePermanentServicesOnBackground] is overridden to `true`. Services
/// individually paused via [LevitLoopEngine.pauseService] are not resumed
/// automatically. Subclasses overriding [onInit], [requestCancel], or
/// [onClose] must delegate to `super`.
///
/// Requires [LevitLoopMixin].
///
/// ```dart
/// import 'package:levit_flutter/levit_flutter.dart';
/// import 'package:levit_flutter/utilities.dart';
///
/// class TelemetryController extends LevitController
///     with LevitLoopMixin, LevitLoopLifecycleMixin {
///   @override
///   void onInit() {
///     super.onInit();
///     loopEngine.startLoop(
///       'metrics',
///       () async => await flushMetrics(),
///       delay: const Duration(seconds: 30),
///     );
///   }
/// }
/// ```
///
/// {@category Flutter Widgets & Interop}
mixin LevitLoopLifecycleMixin on LevitController, LevitLoopMixin {
  _LifecycleObserver? _loopObserver;

  @override
  void onInit() {
    super.onInit();
    _loopObserver ??= _LifecycleObserver(this, _handleLoopState);
  }

  void _detachLoopObserver() {
    _loopObserver?.detach();
    _loopObserver = null;
  }

  @override
  void requestCancel() {
    _detachLoopObserver();
    super.requestCancel();
  }

  @override
  FutureOr<void> onClose() =>
      _closeAfterDetaching(_detachLoopObserver, super.onClose);

  /// Whether to also pause and resume services marked `permanent: true` when
  /// the app leaves and returns to the foreground.
  ///
  /// Passed as `force` to both [LevitLoopEngine.pauseAllServices] and
  /// [LevitLoopEngine.resumeAllServices]. Defaults to `false` (permanent
  /// services continue running).
  bool get pausePermanentServicesOnBackground => false;

  void _handleLoopState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        loopEngine.resumeAllServices(
          force: pausePermanentServicesOnBackground,
        );
      case AppLifecycleState.paused:
      case AppLifecycleState.inactive:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        loopEngine.pauseAllServices(
          force: pausePermanentServicesOnBackground,
        );
    }
  }
}
