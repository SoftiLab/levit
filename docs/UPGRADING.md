# Upgrading from 0.0.x to 0.1.0

This page is for apps that used a published `0.0.x` release. If you are coming
from Riverpod, Bloc, or GetX, read the [migration guide](MIGRATING.md) instead.
Each package's `CHANGELOG.md` lists every change in the release.

Add one import wherever an app or test uses `LevitAsyncMap`, `LevitAsyncMapEntry`,
`LevitLoopEngine`, `LevitLoopService`, `LevitLoopMixin`, `LevitTimeMixin`, or
`LevitCountdown`. Choose `package:levit/utilities.dart`,
`package:levit_dart/utilities.dart`, or `package:levit_flutter/utilities.dart`
to match the existing kit. The Flutter utilities also include
`LevitLoopLifecycleMixin`. The default Flutter kit still provides
`LevitAppLifecycleMixin`. Task mixins and `LevitRetryPolicy` remain in every
default kit. Standalone engines, groups, telemetry, and task history use
`tasks.dart`. Tests can combine `levit_testing.dart` with `utilities.dart`.

| Previous API | Migration |
| --- | --- |
| `engine.updateProgress(id, value)`, `controller.updateTaskProgress(id, value)` | Call `ctx.reportProgress(value)` inside the task. Pass `ctx.reportProgress` as the callback when starting external work. It belongs to one execution even when later tasks reuse the ID. |
| `hasValue` | Use `source.isSuccess` or `status is LxSuccess<T>` for current success. Use `hasLastValue` to display retained data, including a previous successful null. |
| `LevitSelectionMixin<T>` | Give the controller an `LxSet<T>` of selected values. Use `add`, `remove`, and `addAll` for multiple selection. Use `assignOne` for single selection. To preserve bulk selection order, use `if (ids.isNotEmpty) selected.assignOne(ids.last);`. |
| `LxWorker.watchTrue`, `LxWorker.watchFalse` | Use `LxWorker.watchValue(source, true, callback)` or pass `false`. Supply the same `onProcessingError` handler. A matching `refresh()` fires the callback again. |
| `LevitTaskEvent.runsInIsolate` (formerly `runInIsolate`) and its constructor argument | Track `isolateStarted` and `isolateFinished` by `executionId`, `attempt`, and `isolateStep`. A single task can enter and leave native isolates several times. `runIsolateTask`, `scheduleIsolate`, and `submitIsolate` remain available as one-step `ctx.offload` shorthands. |
| `LevitTaskEvent.debugName` | Read `event.metadata.debugName`. Construct events with `metadata: LevitTaskMetadata(debugName: ...)`. Scheduling methods still accept `debugName:`. |
| `context.levit.putOrFind<T>()` | Register with `scope.put<T>(builder)` in the owning scope’s configuration. Descendants use `context.levit.find<T>()`. Put a separate registration in a child scope when it owns a distinct instance. |
