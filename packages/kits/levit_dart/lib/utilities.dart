/// Task-backed keyed queries, managed loops, timers, and reactive countdowns.
///
/// Import alongside `package:levit_dart/levit_dart.dart` when a controller or
/// store uses:
/// * Keyed async caches: [LevitAsyncMap], [LevitAsyncMapEntry], and
///   `lxAsyncMap` ([LevitControllerAsyncMapExtension],
///   [LevitRefAsyncMapExtension]).
/// * Managed periodic loops: [LevitLoopEngine], [LevitLoopService], and
///   [LevitLoopMixin].
/// * Timers and elapsed-time countdowns: [LevitTimeMixin] and [LevitCountdown].
///
/// ```dart
/// import 'package:levit_dart/levit_dart.dart';
/// import 'package:levit_dart/utilities.dart';
///
/// class PollerController extends LevitController with LevitLoopMixin {
///   @override
///   void onInit() {
///     super.onInit();
///     loopEngine.startLoop('poll', () async {}, delay: const Duration(seconds: 5));
///   }
/// }
/// ```
///
/// @docImport 'src/kit_library.dart';
library;

export 'src/kit_library.dart'
    show
        LevitAsyncMap,
        LevitAsyncMapEntry,
        LevitControllerAsyncMapExtension,
        LevitCountdown,
        LevitLoopEngine,
        LevitLoopMixin,
        LevitLoopService,
        LevitRefAsyncMapExtension,
        LevitTimeMixin;
