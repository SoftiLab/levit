## 0.3.1

- Add `emitWaitingOnRecompute` to `lxAsyncComputed`. The default remains
  `false`. The `showWaiting` alias is deprecated for removal in 0.4.0.
- **Breaking for custom implementations** of `lxAsyncComputed` on
  `LevitController` and `LevitRef`. Accept the new named parameter
  `bool? emitWaitingOnRecompute` and forward `emitWaitingOnRecompute ?? showWaiting`.
- Require `levit_dart_core` at `^0.3.1` for the `batchAsync` notification
  and auto-linking diagnostic fixes.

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
