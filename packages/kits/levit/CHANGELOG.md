## 0.5.0

See the [0.5.0 upgrade guide](https://github.com/softilab/levit/blob/main/docs/using/UPGRADING.md#upgrading-to-levit-050) for migration notes.

### Breaking

- Cancelled tasks retain their slots until exit by default. Set a finite
  `LevitTaskEngine.cancellationGrace` to let waiting work overlap them.
- Re-export the `0.5.0` API polish from `levit_dart` (single lazy
  `LevitTasksMixin`, `LxAsyncMap`, `LevitTaskPolicy`, `LevitTaskMeta`,
  `putFactory` / `putFactoryAsync`, `alias`, `findStoreAsync`, `dispose()`).
- Rename `package:levit/levit_testing.dart` to `package:levit/testing.dart`.

Requires `levit_dart` at `^0.5.0`.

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
- Stop workers, async computed values and tasks that keep triggering their own
  next run from growing memory or overflowing the stack.
- Return current computed values when they are read inside a batch.
- Preserve nested listener notifications during unrelated async batches and
  avoid false auto-linking warnings during async initialization.

Requires `levit_dart` at `^0.4.0`.

## 0.3.0

- Add the `metadata` option to `LevitAsyncMap` and `lxAsyncMap` for private reads.
- Require `levit_dart` at `^0.3.0`.

## 0.2.0

- Update the Dart kit to `levit_dart` 0.2.0. Failed factory results now
  release their resources, and lazy singleton retries resolve a fresh
  instance through the original key or an alias.
- Stop `LevitTimeMixin` timer and countdown callbacks as soon as their
  controller starts closing.

## 0.1.1

- Require levit_dart ^0.1.1 for the updated reactive helpers and task telemetry.

## 0.1.0

- **Breaking** Import `package:levit/utilities.dart` for keyed async maps, managed loops, timers, and countdowns.

- **Breaking** Migrate task progress to `ctx.reportProgress`, selection to `LxSet`, boolean watchers to `watchValue`, and status checks to `isSuccess` or `hasLastValue`.
- **Breaking:** Requires Dart 3.2+.
- Enable reactive auto-linking by default and re-export the `0.1.0` ownership, async disposal, `LxReadable`, `LxStatus.when`/`maybeWhen`, controller/store `lx*` shorthands (`lxComputed`, `lxAsyncComputed`, `lxStream`, `lxFuture`, `lxAsyncMap`), structured task group and conflict-policy shorthand helpers (`runLatest`, `runDrop`, `runQueued`, `runJoin`, `runCoalesceLatest`), `LevitAsyncMap`, and monotonic countdown APIs from `levit_dart`, `levit_dart_core`, `levit_scope`, and `levit_reactive`.
- Expose `package:levit/levit_testing.dart` (`LevitTestScope`) for isolated testing.
- Updated internal package constraints to `^0.1.0`.

## 0.0.12

- Expose the 0.0.12 runtime contracts; add executable Dart/controller/store onboarding coverage.
- Updated internal runtime constraints to `^0.0.12`.

## 0.0.11

- Re-export the new lifecycle ownership, keyed reactive-family, stream
  completion, async concurrency, and named task APIs.
- Updated internal package constraints to `^0.0.11`.

## 0.0.10
- Coordinated release version bump.
- Updated internal package constraints to `^0.0.10`.

## 0.0.9
- Coordinated release version bump.
- Updated internal package constraints to `^0.0.9`.

## 0.0.8
- Coordinated release version bump.
- Updated internal package constraints to `^0.0.8`.

## 0.0.7
- Bumped version to 0.0.7

## 0.0.6

- **BREAKING**: Updated transitive dependencies to include breaking changes from `levit_core`.
- **BREAKING**: `LevitState` is now `LevitStore`.

## 0.0.5
- Production-ready documentation (Effective Dart compliance)
- Added `topics` to pubspec for improved discoverability
- Performance and stability improvements

## 0.0.4

- Initial release of the unified Levit kit.
- Bundles `levit_dart`, `levit_scope`, and `levit_reactive`.
