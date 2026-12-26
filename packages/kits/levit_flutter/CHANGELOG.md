## 0.5.0

See the [0.5.0 upgrade guide](https://github.com/softilab/levit/blob/main/docs/using/UPGRADING.md#upgrading-to-levit-050) for migration notes.

### Breaking

- Scope replacement waits for initialization and teardown by default. Set a
  finite `LScopeController.replacementTimeout` to permit overlap. The separate
  cleanup limit remains 30 seconds per step.
- Cancelled tasks retain their slots until exit by default. Set a finite
  `LevitTaskEngine.cancellationGrace` to let waiting work overlap them.
- Re-export the `0.5.0` Flutter widget consolidation (`LScope.async`,
  `LRouteScope.async`, `LView.async`, `LWatch.value` / `select` / `status`,
  `LLocalState`, `LScopeController`), lookup-only `context.levit`, single lazy
  `LevitTasksMixin`, `LxAsyncMap`, `LevitTaskPolicy`, `LevitTaskMeta`, and
  `dispose()`.
- Rename `package:levit_flutter/levit_testing.dart` to
  `package:levit_flutter/testing.dart` and update `closeScopeLifecycleInTest`
  to take `LScopeController`.

Requires `levit_dart` and `levit_flutter_core` at `^0.5.0`.

## 0.4.0

The planned 0.3.1 release was skipped. Its changes are included here. See the
[0.4.0 upgrade guide](https://github.com/softilab/levit/blob/main/docs/using/UPGRADING.md#upgrading-to-levit-040)
for migration notes.

### Breaking

- **Breaking for custom implementations** of `lxAsyncComputed` on
  `LevitController`, `LevitRef` and `LevitStateMixin`. Accept the new named parameter
  `bool? emitWaitingOnRecompute` and forward `emitWaitingOnRecompute ?? showWaiting`.
- Failed `LScope` and `LAsyncScope` setup and failed `LAsyncView` resolution are
  reported through `FlutterError.reportError`. In widget tests that provoke one,
  call `tester.takeException()`.
- A replacement scope opens even if its predecessor fails to close, or has not
  closed after 5 seconds.
- `LWatch` can run its builder up to four times in one build. Keep builders free
  of side effects.
- `LWatch`, `LBuilder` and `LStatusBuilder` no longer rebuild when an
  `LxComputed` runs again and its result stays equal.
- Default error widgets show a generic message instead of the exception text.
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
- Add `LevitScope.drainTimeout`, `LevitScope.defaultDrainTimeout`,
  `LevitTaskEngine.cancellationGrace` and
  `LevitScopeLifecycleController.replacementTimeout`.

### Fixed

- Run a computed value without listeners once per change, however often other
  computed values read it.
- Show errors from sources that fail as soon as `LWatch` subscribes, and let
  `LWatch` recover after its builder throws.
- Stop workers, async computed values and tasks that keep triggering their own
  next run from growing memory or overflowing the stack.
- Return current computed values when they are read inside a batch.
- Preserve nested listener notifications during unrelated async batches and
  avoid false auto-linking warnings during async initialization.

Requires `levit_dart` and `levit_flutter_core` at `^0.4.0`.

## 0.3.0

- Re-export `LStateBuilder` and `LevitStateMixin` for widget-local reactive
  state without a scope or controller, with a runnable
  `example/lib/local_state.dart`.
- `own(AnimationController)` now works without a `dispose:` callback.
- Add `awaitRemoval` to `showLevitDialog` and `showLevitModalBottomSheet`.
  When `true`, the future completes after the overlay has left the tree
  instead of at pop time. The default is unchanged.
- Require `levit_dart` and `levit_flutter_core` at `^0.3.0`.

## 0.2.0

- **Breaking** `LWatch` and automatically watched views track sources by identity. Keep stream wrappers in a `late final` field initialized with `lxStream` to preserve their subscriptions across builds.
- Keep existing lifecycle observers attached during repeated initialization.
- Release owned controller resources after failed factory setup and retry
  failed lazy singletons through their aliases.
- Add a tested catalog example coordinating initial load, search and refresh.
- Stop `LevitTimeMixin` timer and countdown callbacks as soon as their
  controller starts closing.

## 0.1.1

- Require levit_dart and levit_flutter_core ^0.1.1 for the coordinated runtime update.

## 0.1.0

- **Breaking** Import `package:levit_flutter/utilities.dart` for keyed async maps, managed loops, timers, and countdowns, including `LevitLoopLifecycleMixin`.

- **Breaking** Register services in their owning scope and resolve with `context.levit.find<T>()`. The kit also inherits the reactive and task API removals.
- **Breaking:** Requires Flutter 3.16+ (Dart 3.2+).
- **Breaking:** Removed `LKeepAlive`; hoist state into an ancestor `LScope` / `LevitStore` or use Flutter's `AutomaticKeepAliveClientMixin` directly when off-screen retention is needed.
- Enable reactive auto-linking by default and re-export the `0.1.0` Flutter bindings and Dart kit APIs, including `LevitFlutter.ensureInitialized()` with automatic `ChangeNotifier` disposal, serialized scope replacement (`LevitScopeLifecycleController`), `LxReadable<T>` builders, `LxStatus.when`/`maybeWhen`, controller/store `lx*` shorthands (`lxComputed`, `lxAsyncComputed`, `lxStream`, `lxFuture`, `lxAsyncMap`, `lxValueListenable`), complete `LxStatus` callbacks on `LStatusBuilder`, `LevitTaskGroup`, task conflict-policy shorthand helpers, and `LevitAsyncMap`.
- Export borrowing `LevitValueListenable` / `asValueListenable()` interoperability and add a scoped countdown interop example (`example/lib/countdown_interop.dart`).
- Expose `package:levit_flutter/levit_testing.dart` (`LevitTestScope`, automatically invoking `LevitFlutter.ensureInitialized()`) for isolated testing.
- Updated internal package constraints to `^0.1.0`.

## 0.0.12

- Expose the 0.0.12 runtime contracts; migrate examples and add executable Flutter onboarding coverage.
- Updated internal runtime constraints to `^0.0.12`.

## 0.0.11

- Re-export the 0.0.11 lifecycle, reactive, and task APIs.
- Await controller-owned cleanup from Flutter lifecycle mixins.
- Updated internal package constraints to `^0.0.11`.

## 0.0.10
- `LevitAppLifecycleMixin` and `LevitLoopExecutionLifecycleMixin`: `onClose()` is safe when called without `onInit()`.
- Coordinated release version bump.
- Updated internal package constraints to `^0.0.10`.

## 0.0.9
- Added `showLevitDialog` and `showLevitModalBottomSheet` (capture page scope by default).
- Updated README / LLM guidance for `autoWatch`, overlays, and dual lifetime styles.
- Coordinated release version bump.
- Updated internal package constraints to `^0.0.9`.


## 0.0.8
- Coordinated release version bump.
- Updated internal package constraints to `^0.0.8`.
- Strengthened `LevitAppLifecycleMixin` observer coverage.

## 0.0.7
- Bumped version to 0.0.7

## 0.0.6

### Breaking Changes
- **Renamed Mixins**:
  - `LevitExecutionLoopMixin` -> `LevitLoopExecutionMixin`
  - `LevitLifecycleLoopMixin` -> `LevitLoopExecutionLifecycleMixin`

### Fixes
- **FIX**: Resolved lifecycle observer issues in `LevitLoopLifecycleMixin`.
- **FEAT**: Added comprehensive example project structure.

## 0.0.5
- Production-ready documentation (Effective Dart compliance)
- Added `topics` to pubspec for improved discoverability
- Flutter utility widgets and mixins
- App lifecycle observer mixin

## 0.0.4
- Initial release
