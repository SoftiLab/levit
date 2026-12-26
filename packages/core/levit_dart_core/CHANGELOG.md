## 0.5.0

See the [0.5.0 upgrade guide](https://github.com/softilab/levit/blob/main/docs/using/UPGRADING.md#upgrading-to-levit-050) for migration notes.

### Breaking

- Mirror `putFactory`, `putFactoryAsync`, `alias`, and
  `Levit.enableWorkerStats` on `Levit` and `LevitRef`.
- Rename `findAsyncStore` and `overrideAsyncStore` to `findStoreAsync` and
  `overrideStoreAsync`.
- Remove the deprecated `showWaiting` parameter on
  `LevitController.lxAsyncComputed` and `LevitRef.lxAsyncComputed`.
- Remove `.sensitive()` from `LxNamingExtension`; pass `isSensitive: true` at
  construction time.
- Rename `package:levit_dart_core/levit_testing.dart` to
  `package:levit_dart_core/testing.dart` and `LevitTestScope.close()` to
  `dispose()`.

Requires `levit_scope` and `levit_reactive` at `^0.5.0`.

## 0.4.0

The planned 0.3.1 release was skipped. Its changes are included here. See the
[0.4.0 upgrade guide](https://github.com/softilab/levit/blob/main/docs/using/UPGRADING.md#upgrading-to-levit-040)
for migration notes.

### Breaking

- **Breaking for custom implementations** of `lxAsyncComputed` on
  `LevitController` and `LevitRef`. Accept the new named parameter
  `bool? emitWaitingOnRecompute` and forward `emitWaitingOnRecompute ?? showWaiting`.
- A reactive registered directly, or returned by a registered factory, closes
  when its registration is removed, even with auto-linking disabled. Remove
  duplicate ownership.
- A `LevitAsyncStore` whose builder failed builds again on the next lookup. It
  used to return the same error until it was deleted.
- Circular lookups between async stores throw `StateError` instead of never
  completing.
- A failed asynchronous `onInit` goes to the current `Zone` when it fails. It
  joins the disposal failure only if teardown had already started.
- Stores close before the stores and services that their builders used.
- Teardown reports a step that has not finished after 30 seconds and closes the
  rest. Change the limit with `scope.drainTimeout`.

### Added

- Add `emitWaitingOnRecompute` to `lxAsyncComputed`. The default remains
  `false`. The `showWaiting` alias is deprecated for removal in 0.5.0.

### Fixed

- Wait for the rollback of a failed store build when its scope closes, and
  report cleanup failures.
- Avoid false missing-capture warnings when an async factory or `onInit` is
  pending in an unrelated context.

Requires `levit_scope` and `levit_reactive` at `^0.4.0`.

## 0.3.0

- Add `LevitAutoLinkSpi.runCapturing` and `releaseFromCapture` (SPI). Local
  capture leaves explicitly owned reactives with their owner, including on
  failed builds. Add `LevitResourceDisposerSpi.canDispose` /
  `disposeResource` (SPI) for owners outside `LevitController`.
- Require `levit_scope` and `levit_reactive` at `^0.3.0`.

## 0.2.0

- **Breaking** Controllers that override `didAttachToScope` can no longer delete
  or reset their own registration or dispose their scope from that hook. These
  calls fail with `StateError`, as they already do in `onInit`. Start teardown
  after the hook returns.
- Use `levit_scope` 0.2.0 to close failed factory controllers and release
  their owned and auto-linked resources. A failed lazy singleton lookup can
  retry through the original key or an alias.
- Reduce allocations when tracking nested controller initialization and
  notifying cleanup observers.

## 0.1.1

- **Breaking for custom implementations** Add the optional named parameter
  `bool isSensitive = false` to implementations or overrides of `lxComputed`,
  `lxAsyncComputed`, `lxStream`, and `lxFuture` on `LevitRef` or `LevitController`.
  Forward it to the reactive constructor. Existing callers need no changes.
- Forward constructor sensitivity from controller and store shorthands. Expose cleanup registration to inspectors and add opt-in duplicate ownership diagnostics.

## 0.1.0

- **Breaking:** Requires Dart 3.2+.
- **Breaking:** Remove reflective disposal method-name guessing from `own(...)`; pass explicit `dispose:` callbacks for third-party resources while keeping typed adapters for built-in reactives, subscriptions, timers, sinks, Levit disposables, and registered platform adapters (`LevitResourceDisposerSpi`).
- **Breaking:** Captured async controller and store initializers throw `StateError` if they attempt to dispose their own owner or containing scope.
- Keep reactives created by nested dependency builders and initializers attached to their own registration during disposal and failed construction.
- Enable reactive auto-linking by default across pure Dart and Flutter (call `Levit.disableAutoLinking()` to opt out).
- Add `lxComputed(...)`, `lxAsyncComputed(...)`, `lxStream(...)`, and `lxFuture(...)` ownership shorthands on `LevitController` and `LevitRef`, plus `Levit.isAutoLinkingEnabled`.
- Support asynchronous callbacks in `LevitRef.onDispose`, typed `LevitRef.findStore` / `findAsyncStore`, and `store.overrideWith(...)`.
- Add `package:levit_dart_core/levit_testing.dart` with `LevitTestScope` for isolated override testing, tracked async work, `settle()`, and awaited teardown.
- Updated internal package constraints to `^0.1.0`.

## 0.0.12

- Add `onBeforeClose` for awaited preparation before LIFO resource disposal.
- Add explicit `localOnly` store lookups while preserving inherited recipes by default.
- Updated internal runtime constraints to `^0.0.12`.

## 0.0.11

- Add reusable `LevitResourceOwner` and `LevitResourceOwnership` lifecycle
  contracts with `own`, `autoDispose`, `disposed`, and idempotent awaited
  cleanup.
- Extend auto-linking to every returned `LevitResourceOwner`, not only
  `LevitController`.
- Apply resource ownership consistently to controllers and stores.
- Expose `bindExisting` through `Levit`, `LevitRef`, and store references.
- Make `Levit.delete`, `Levit.reset`, and `Levit.runInScope` await deterministic
  scope teardown.
- Updated internal package constraints to `^0.0.11`.

## 0.0.10
- `LevitRef.scope` now throws a clear `StateError` when accessed before the store is resolved in a scope (replaces a null-check crash).
- Coordinated release version bump.
- Updated internal package constraints to `^0.0.10`.

## 0.0.9
- Clarified `permanent` on `put` / `lazyPut` / `lazyPutAsync` vs scope `dispose(force)`.
- Documented `autoDispose(LxWorker(...))` as the preferred controller reload recipe.
- Coordinated release version bump.
- Updated internal package constraints to `^0.0.9`.

## 0.0.8
- Hardened controller cleanup handling for known disposable types and centralized fallback cleanup paths.
- Improved auto-linking diagnostics for missing capture-zone state.
- Coordinated release version bump.
- Updated internal package constraints to `^0.0.8`.

## 0.0.7
- Bumped version to 0.0.7

## 0.0.6

### Breaking Changes
- **REMOVED** `LevitState`. Replaced with `LevitStore`.
  - API remains largely similar but class name and semantics have shifted to "Store".

### New Features
- **Enhanced LevitRef**:
  - Added `ref.put()`, `ref.lazyPut()`, and `ref.lazyPutAsync()` allowing full DI registration capabilities directly from within a store/controller definition.

## 0.0.5
- Production-ready documentation (Effective Dart compliance)
- Added `topics` to pubspec for improved discoverability
- Performance and stability improvements

## 0.0.4

- Optimized `Zone.current` lookups for auto-linking (fast-path when no capture is active).
- Integrated with unified `LevitReactiveMiddleware` system.
- Renamed `LevitScopeMiddleware.onInit` to `onDependencyInit`.
- Improved controller lifecycle management and async initialization.

## 0.0.3

- Linting fixes and dependencies update.

## 0.0.2

- Added example project.

## 0.0.1

- Initial release.
