/// Dart query, loop, and timer utilities plus Flutter lifecycle-aware loops.
///
/// Re-exports `package:levit_dart/utilities.dart` ([LevitAsyncMap],
/// [LevitLoopEngine], [LevitLoopMixin], [LevitTimeMixin], [LevitCountdown])
/// together with [LevitLoopLifecycleMixin], which pauses and resumes managed
/// loops automatically when the Flutter app transitions between foreground and
/// background.
///
/// ```dart
/// import 'package:levit_flutter/levit_flutter.dart';
/// import 'package:levit_flutter/utilities.dart';
///
/// class TickerController extends LevitController
///     with LevitLoopMixin, LevitLoopLifecycleMixin {
///   @override
///   void onInit() {
///     super.onInit();
///     loopEngine.startLoop('tick', () async {}, delay: const Duration(seconds: 1));
///   }
/// }
/// ```
///
/// @docImport 'package:levit_dart/utilities.dart';
/// @docImport 'src/lifecycle_mixins.dart';
library;

export 'package:levit_dart/utilities.dart';
export 'src/lifecycle_mixins.dart' show LevitLoopLifecycleMixin;
