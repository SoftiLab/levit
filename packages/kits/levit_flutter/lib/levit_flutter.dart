/// Recommended single-import kit for Flutter applications using Levit.
///
/// Composes `levit_flutter_core`, `levit_dart`, and Flutter-specific kit
/// utilities into one import surface while hiding low-level `Ls` and `Lx`
/// facades in favor of [Levit] and `context.levit`.
///
/// ### Flutter kit additions
/// * [showLevitDialog] / [showLevitModalBottomSheet]: Imperative overlays that
///   capture the nearest widget scope via [LScope.capture].
/// * [LevitAppLifecycleMixin]: Bridges Flutter [AppLifecycleState] callbacks to
///   [LevitController].
///
/// ### Additional entry points
/// * `package:levit_flutter/utilities.dart`: Dart queries, timers, loops, and
///   their Flutter app lifecycle integration.
/// * `package:levit_flutter/tasks.dart`: Standalone `LevitTaskEngine`,
///   `LevitTaskGroup`, caching, middleware, tracking, and `LevitTaskResult`.
/// * `package:levit_flutter/levit_testing.dart`: Isolated `LevitTestScope` and
///   typed overrides for widget and unit tests.
///
/// ```dart
/// import 'package:flutter/widgets.dart';
/// import 'package:levit_flutter/levit_flutter.dart';
///
/// void main() {
///   Levit.enableAutoLinking();
///   runApp(
///     LScopedView<CounterController>.put(
///       () => CounterController(),
///       builder: (context, controller) => Text('${controller.count()}'),
///     ),
///   );
/// }
/// ```
///
/// @docImport 'package:levit_dart/levit_dart.dart';
/// @docImport 'package:levit_flutter_core/levit_flutter_core.dart';
/// @docImport 'package:flutter/widgets.dart';
/// @docImport 'src/lifecycle_mixins.dart';
/// @docImport 'src/overlays.dart';
library;

export 'package:levit_dart/levit_dart.dart';
export 'package:levit_flutter_core/levit_flutter_core.dart' hide Ls, Lx;
export 'src/lifecycle_mixins.dart' show LevitAppLifecycleMixin;
export 'src/overlays.dart';
