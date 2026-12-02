/// Pure Dart utility kit for Levit controllers and runtime workflows.
///
/// Adds [LevitTasksMixin] and [LevitReactiveTasksMixin] to the Dart core
/// runtime for scheduling tasks, reporting progress, and applying retry and
/// conflict policies. The everyday facade is [Levit].
///
/// ### Additional entry points
/// * `package:levit_dart/utilities.dart`: Keyed async queries, loops, and timers.
/// * `package:levit_dart/tasks.dart`: Standalone `LevitTaskEngine`, structured
///   `LevitTaskGroup`, isolate tasks, caching, middleware, tracker, and sealed
///   `LevitTaskResult` unions.
/// * `package:levit_dart/levit_testing.dart`: Isolated `LevitTestScope` and
///   typed store overrides for tests.
///
/// @docImport 'package:levit_dart_core/levit_dart_core.dart';
/// @docImport 'src/kit_library.dart';
library;

export 'package:levit_dart_core/levit_dart_core.dart' hide Ls, Lx;
export 'src/kit_library.dart'
    show
        LevitReactiveTasksMixin,
        LevitRetryPolicy,
        LevitTaskCancellationKind,
        LevitTaskCancellationReason,
        LevitTaskCancelledException,
        LevitTaskConflictException,
        LevitTaskConflictPolicy,
        LevitTaskContext,
        LevitTaskDetails,
        LevitTaskDroppedException,
        LevitTaskMetadata,
        LevitTaskOutcome,
        LevitTaskPhase,
        LevitTaskPriority,
        LevitTaskQueueFullException,
        LevitTaskSupersededException,
        LevitTasksMixin;
