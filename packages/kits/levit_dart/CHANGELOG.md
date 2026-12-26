## 0.5.0

See the [0.5.0 upgrade guide](https://github.com/softilab/levit/blob/main/docs/using/UPGRADING.md#upgrading-to-levit-050) for migration notes.

### Breaking

- Cancelled tasks retain their slots until exit by default. Set a finite
  `LevitTaskEngine.cancellationGrace` to let waiting work overlap them.
- Merge `LevitReactiveTasksMixin` into a single `LevitTasksMixin`; `tasks`,
  `isBusy`, `totalProgress`, and `hasBlockingTasks` are allocated lazily on
  first read.
- Rename `LevitAsyncMap` and `LevitAsyncMapEntry` to `LxAsyncMap` and
  `LxAsyncMapEntry`, standardizing cleanup on `dispose()` and `isDisposed`.
- Rename `LevitTaskConflictPolicy` to `LevitTaskPolicy` and `LevitTaskMetadata`
  to `LevitTaskMeta`.
- Rename `package:levit_dart/levit_testing.dart` to
  `package:levit_dart/testing.dart`.

Requires `levit_dart_core` at `^0.5.0`.

## 0.4.0

The planned 0.3.1 release was skipped. Its changes are included here. See the
[0.4.0 upgrade guide](https://github.com/softilab/levit/blob/main/docs/using/UPGRADING.md#upgrading-to-levit-040)
for migration notes.

### Breaking

- **Breaking for custom implementations** of `lxAsyncComputed` on
  `LevitController` and `LevitRef`. Accept the new named parameter
  `bool? emitWaitingOnRecompute` and forward `emitWaitingOnRecompute ?? showWaiting`.
- Submitting a task from the body of a running task on the same engine throws
  `StateError`. Coordinate work from a group body. Task callbacks, listeners and
  workers can still submit follow-up work.
- A failed `runTask(...)` or `schedule(...)` goes to the current `Zone` if nobody
  listens to its future and there is no `onError` or `onTaskError`. Cancelled,
  superseded and dropped work stays quiet.
- Queued tasks run in the zone, and so the scope, that submitted them. A
  coalesced task uses the zone of the latest submission.
- Cancelled or superseded work that does not stop gives up its slot after
  1 second if other work waits for one, and can then overlap it. Set
  `taskEngine.cancellationGrace = null` to rule that out.
- The reactive `tasks` map is sensitive, because its keys can contain private
  task identifiers.
- Errors that used to stay hidden now reach the current `Zone`: failed
  asynchronous `onInit` and `LxWorker` callbacks, and observer errors when an
  async value completes.
- Teardown closes a dependency after the registrations that used it, and
  circular lookups throw `StateError`.
- Teardown reports a step that has not finished after 30 seconds and closes the
  rest. Change the limit with `scope.drainTimeout`.
- Directly registered reactives close when their registration is removed.
- A failed `LevitAsyncStore` builds again on the next lookup.
- Values derived from sensitive sources are sensitive too.
- A computed value keeps its result while nobody observes it, and observing it
  again doesn't run it unless its inputs changed. Make everything that it reads
  reactive, or call `refresh()`.

### Added

- Add `emitWaitingOnRecompute` to `lxAsyncComputed`. The default remains
  `false`. The `showWaiting` alias is deprecated for removal in 0.5.0.
- Add `LevitScope.drainTimeout`, `LevitScope.defaultDrainTimeout` and
  `LevitTaskEngine.cancellationGrace`.

### Fixed

- Run a computed value without listeners once per change, however often other
  computed values read it.
- Stop tasks that keep scheduling their own next run from growing memory or
  overflowing the stack.
- End a task isolate when its worker returns, even if it left a timer or port
  open.
- Keep live work in sibling groups when history is evicted or `clearCompleted()`
  is called, and include it in the busy checks and progress.
- Keep the newest result when cache writes to the same key overlap.
- Prevent task tree listener errors from blocking later tasks.

Requires `levit_dart_core` at `^0.4.0`.

## 0.3.0

- Add `metadata` to `LevitAsyncMap` and both `lxAsyncMap` helpers. Every
  load, refresh and retry is submitted with it, so
  `LevitTaskMetadata(sensitive: true)` gives private reads opaque telemetry
  identifiers and redacts results, retained values and errors in reactive
  monitoring from the first event. The default is unchanged.
- Index blocking tasks and completed executions in `LevitTaskTracker` so
  progress updates can avoid scanning the full history.
- Require `levit_dart_core` at `^0.3.0`.

## 0.2.0

- Stop `LevitTimeMixin` debounce, interval and countdown callbacks as soon as
  their controller starts closing. Callbacks could previously run while other
  work drained, and starting a task from one threw `StateError`. The order of
  `LevitTimeMixin` and `LevitTasksMixin` does not matter.
- Skip task event construction when no observers are listening and avoid
  scheduling queue work when the queue is empty.
- Prune task history on completion while retaining active executions.
- Track countdowns by identity and avoid unnecessary work when closing
  timers and async map entries.
- Adopt the 0.2.0 controller and scope cleanup behavior for failed setup.

## 0.1.1

- Sanitize sensitive task identifiers before invoking telemetry emitters. The bridge uses `package:crypto` for keyed tokens that rotate on attachment.

## 0.1.0

- **Breaking:** Remove `LevitTaskEvent.runsInIsolate`. Track native work with `isolateStarted` and `isolateFinished`. All three isolate scheduling helpers now delegate to `ctx.offload`.
- Add `LevitTaskContext.offload` for native isolate steps with attempt-scoped cancellation, mapped progress, and awaited teardown.

- **Breaking** Import `package:levit_dart/utilities.dart` for keyed async maps, managed loops, timers, and countdowns.

- **Breaking** Report progress through the task context, read event labels from metadata, and keep selection in a controller-owned `LxSet`.
- **Breaking:** Requires Dart 3.2+.
- Add structured task workflows with `LevitTaskGroup` (`taskGroup.runGroup`), inherited absolute deadlines, `LevitRetryPolicy`, `taskEngine.taskTree`, conflict-policy shorthand helpers (`runLatest`, `runDrop`, `runQueued`, `runJoin`, `runCoalesceLatest`) on `LevitTasksMixin` and `LevitReactiveTasksMixin`, and a default `maxPending` cap of `256`.
- Add `LevitAsyncMap` for observed keyed loads, freshness-aware fetches, and bounded inactive eviction with observer/in-flight pinning.
- Measure `LevitCountdown` / `LevitTimeMixin.startCountdown` from monotonic elapsed time, preserve partial pauses, finish at the exact deadline, and await countdown cleanup.
- Await graceful completion of active iterations and isolate shutdown in `LevitLoopEngine.stopService`, `stopAllServices`, and `dispose`.
- Updated internal package constraints to `^0.1.0`.

## 0.0.12

- Preserve countdown and loop resources while tasks drain, regardless of mixin order.
- **Breaking:** task engine disposal awaits execution runners and cleanup after cancellation.
- Task mixins drain during `onBeforeClose`, keeping owned resources alive until work finishes.
- Updated internal runtime constraints to `^0.0.12`.

## 0.0.11

- **Breaking:** task callbacks now receive `LevitTaskContext`; isolate work uses
  the dedicated `scheduleIsolate`, `submitIsolate`, and `runIsolateTask` APIs.
- Expand `LevitTaskEngine`, `LevitTasksMixin`, and
  `LevitReactiveTasksMixin` instead of adding a parallel action abstraction.
- Add named logical task IDs with `reject` (default), `join`, `drop`, `restart`,
  `enqueue`, and `coalesceLatest` conflict policies.
- Add cooperative cancellation, validated progress, execution handles, isolate
  progress/cancellation bridging, retries, and per-execution metadata.
- Add dependency-neutral structured task events, global
  `LevitTaskMiddleware`, and opt-in `LevitTaskTracker`.
- Add reactive category/blocking selectors and execution-ID protection against
  stale completion publication.
- Make task engines controller-owned and await their lifecycle cleanup.
- Updated internal package constraints to `^0.0.11`.

## 0.0.10
- `LevitTasksMixin.tasksEngine` lazy-inits before `onInit` and throws a clear error after `onClose`.
- `LevitReactiveTasksMixin` lazily initializes `isBusy` and `totalProgress`; clear error after close.
- Coordinated release version bump.
- Updated internal package constraints to `^0.0.10`.

## 0.0.9
- Coordinated release version bump.
- Updated internal package constraints to `^0.0.9`.


## 0.0.8
- Refactored task-engine support code into smaller internal modules without changing the public API.
- Coordinated release version bump.
- Updated internal package constraints to `^0.0.8`.

## 0.0.7
- Bumped version to 0.0.7

## 0.0.6

### Breaking Changes
- **Renamed Mixins**:
    - `LevitExecutionLoopMixin` -> `LevitLoopExecutionMixin`
- **FEAT**: Added `startIsolateLoop` to `LevitLoopExecutionMixin` for running background tasks in separate isolates.

## 0.0.5
- Production-ready documentation (Effective Dart compliance)
- Added `topics` to pubspec for improved discoverability
- Task management mixins with priority queuing
- Retry logic with exponential backoff
- Isolate task execution support

## 0.0.4
- Initial release
