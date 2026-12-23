## 0.3.1

- Add `emitWaitingOnRecompute` to `lxAsyncComputed`. The default remains
  `false`. The `showWaiting` alias is deprecated for removal in 0.4.0.
- **Breaking for custom implementations** of `lxAsyncComputed` on
  `LevitController`, `LevitRef` and `LevitStateMixin`. Accept the new named parameter
  `bool? emitWaitingOnRecompute` and forward `emitWaitingOnRecompute ?? showWaiting`.
- Preserve nested listener notifications during unrelated async batches and
  avoid false auto-linking warnings during async initialization.
- Require `levit_dart` and `levit_flutter_core` at `^0.3.1`.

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
