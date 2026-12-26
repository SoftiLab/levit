## 0.5.0

See the [0.5.0 upgrade guide](https://github.com/softilab/levit/blob/main/docs/using/UPGRADING.md#upgrading-to-levit-050) for migration notes.

### Breaking

- Scope replacement waits for initialization and teardown by default. Set a
  finite `LScopeController.replacementTimeout` to permit overlap. The separate
  cleanup limit remains 30 seconds per step.
- Consolidate Flutter widgets into 6 core widgets (`autoWatch` stays `true` by
  default on `LView` and `LScopedView`):
  - `LAsyncScope` → `LScope.async`
  - `LAsyncRouteScope` → `LRouteScope.async`
  - `LAsyncView` / `LAsyncView.store` → `LView.async` / `LView.asyncStore`
  - `LBuilder` / `LSelectorBuilder` / `LStatusBuilder` → `LWatch.value` /
    `LWatch.select` / `LWatch.status`
  - `LStateBuilder` → `LLocalState`
- Rename `LevitScopeLifecycleController` to `LScopeController` (`dispose()` and
  `disposed`).
- Remove `put`, `lazyPut`, and `lazyPutAsync` from `LevitContext`
  (`context.levit` is lookup-only) and rename `findAsyncStore` to
  `findStoreAsync`. The synchronous predicates remain `isAsyncStoreRegistered`
  and `isAsyncStoreInstantiated`.
- Remove the deprecated `showWaiting` parameter on
  `LevitStateMixin.lxAsyncComputed`.

### Changed

- Synchronous `configure` callbacks on `LScope`, `LRouteScope`, and
  `LScopedView` accept `dynamic Function(LevitScope)?`, allowing expression
  bodies such as `configure: (s) => s.put(MyController.new)` to infer the
  concrete type without explicit type arguments.

Requires `levit_dart_core` at `^0.5.0`.

## 0.4.0

The planned 0.3.1 release was skipped. Its changes are included here. See the
[0.4.0 upgrade guide](https://github.com/softilab/levit/blob/main/docs/using/UPGRADING.md#upgrading-to-levit-040)
for migration notes.

### Breaking

- **Breaking for custom implementations** of `lxAsyncComputed` on
  `LevitController`, `LevitRef` and `LevitStateMixin`. Accept the new named parameter
  `bool? emitWaitingOnRecompute` and forward `emitWaitingOnRecompute ?? showWaiting`.
- Failed `LScope` and `LAsyncScope` setup and failed `LAsyncView` resolution are
  reported through `FlutterError.reportError`, with or without an `error:`
  builder. In widget tests that provoke one, call `tester.takeException()`.
- A replacement scope opens even if its predecessor fails to close, or has not
  closed after 5 seconds. The failure is reported. Pass
  `LevitScopeLifecycleController(replacementTimeout: null)` to wait without a
  limit.
- Closing a scope reports a step that has not finished after 30 seconds and
  closes the rest. Change the limit with `scope.drainTimeout`.
- `LWatch` can run its builder up to four times in one build when subscribing to
  a source changes its value. Keep builders free of side effects.
- `LWatch`, `LBuilder` and `LStatusBuilder` no longer rebuild when an
  `LxComputed` runs again and its result stays equal. The builder must not rely
  on that rebuild to show anything else.
- Default error widgets show a generic message instead of the exception text.
  Pass an error builder for localized or detailed messages.

### Added

- Add `emitWaitingOnRecompute` to `lxAsyncComputed`. The default remains
  `false`. The `showWaiting` alias is deprecated for removal in 0.5.0.
- Add `LevitScopeLifecycleController.replacementTimeout`.

### Fixed

- Skip the builder of `LWatch`, `LBuilder` and `LStatusBuilder` while every
  computed value it shows keeps its result. Moving the selection in a list of
  1,000 rows used to rebuild all of them, and now rebuilds two.
- Show the error of a stream or async computed value that fails as soon as
  `LWatch` subscribes to it. It used to stay on `LxWaiting`.
- Keep `LWatch` subscribed when its builder throws, so that a later valid value
  repairs the widget.
- Follow a collection entry that only a previous dependency of `LWatch`
  observed.
- Compare `LBuilder` and `LStatusBuilder` sources by identity, so that replacing
  a source with an equal one switches the subscription.
- Re-evaluate a stable `LSelectorBuilder` selector when it moves to another
  scope.

### Performance

- `LWatch` mounts faster when its builder reads several sources, up to eight.
- Reopening a screen reuses computed results whose inputs didn't change.

Requires `levit_dart_core` at `^0.4.0`.

## 0.3.0

- Add `LStateBuilder`, an inline widget that creates local reactive state once
  per mount and closes the reactives it created on unmount, without a scope or
  controller. It borrows lazy fields owned elsewhere and reports asynchronous
  disposal failures through `FlutterError.reportError`.
- Add `LevitStateMixin`, which gives an ordinary Flutter `State` `own(...)` and
  the `lx*` shorthands and releases owned resources synchronously, in reverse
  order, before `super.dispose()`.
- Document that `LBuilder` and `LStatusBuilder` borrow their source and must
  not create it inline.
- Fix `own(AnimationController)` throwing `ArgumentError`: `LevitFlutter`
  now registers a disposal adapter for `AnimationController`, which is not a
  `ChangeNotifier`.
- Fix the `LRouteScope` example, which registered its controller under
  `void`: an arrow-bodied `configure` callback needs an explicit type
  argument, as in `scope.put<DetailsController>(...)`.

- Reuse the dependency order when `LWatch` reads the same inputs repeatedly.
- Require `levit_dart_core` at `^0.3.0`.

## 0.2.0

- **Breaking** `LWatch` and views with `autoWatch` follow reactive object
  identity. Switching controllers now detaches the previous source even if
  both fields have the same label and owner ID. Move wrappers created by
  getters to a controller field such as
  `late final count = lxStream(() => repository.counts);` to preserve subscriptions.

## 0.1.1

- Require levit_dart_core ^0.1.1 for the updated controller and store helpers.

## 0.1.0

- **Breaking** Register dependencies in their owning scope and resolve with `context.levit.find<T>()`.
- **Breaking:** Requires Flutter 3.16+ (Dart 3.2+).
- **Breaking:** `LStatusBuilder.onWaiting`, `onError`, and `onIdle` receive their complete `LxStatus<T>` objects, and builders/selectors observe `LxReadable<T>`.
- **Breaking:** Removed `LAsyncScopedView`; compose `LScope` / `LAsyncScope` explicitly with `LView` / `LAsyncView`.
- Add `LevitFlutter.ensureInitialized()` (called automatically by Flutter scope and view widgets) to enable default Flutter auto-linking unless opted out and register automatic `ChangeNotifier` disposal for `own(...)` (`TextEditingController`, `FocusNode`, `ScrollController`, `AnimationController`, `ValueNotifier`, and custom `ChangeNotifier` subclasses).
- Add serialized `LScope` / `LAsyncScope` replacement with coalesced rapid updates, reentrant replacement serialization, and `LevitScopeLifecycleController` (`settled`, `error`, `retry()`, `close()`).
- Add borrowing `LevitValueListenable` and `asValueListenable()` interoperability with listener-scoped subscriptions and idempotent disposal.
- Add typed `context.levit.findStore` and `context.levit.findAsyncStore` lookups.
- Updated internal package constraints to `^0.1.0`.

## 0.0.12

- **Breaking:** remove consuming-view `.put` constructors; use scoped views or explicit registration.
- Align sync/async view updates around scope and `args`, independent of resolver identity.
- Add `localOnly` store view factories; verify nullable reads during builds.
- Updated internal runtime constraints to `^0.0.12`.

## 0.0.11

- Adopt the awaited lifecycle and resource-owner contracts from
  `levit_dart_core`.
- Updated internal package constraints to `^0.0.11`.

## 0.0.10
- Minor DartDoc wording fix in `LScopedView`.
- Coordinated release version bump.
- Updated internal package constraints to `^0.0.10`.

## 0.0.9
- Unnamed `LScope` / `LAsyncScope` / `LScopedView` / route-scope fallbacks now get unique diagnostic names, so nested unnamed scopes no longer spam duplicate-name warnings.
- Clarified `LView` / `LScopedView` `autoWatch` docs: read reactives directly in `buildView`; do not wrap the entire tree in `LWatch`.
- Expanded overlay capture docs; prefer kit `showLevit*` helpers for imperative dialogs/sheets.
- Coordinated release version bump.

## 0.0.8
- Hardened `LScope` and `LAsyncScope` parent-scope rebinding when widgets move between parents.
- Tightened scope configuration callback typing and split scope/provider internals into smaller library parts without changing the public API.
- Coordinated release version bump.
- Updated internal package constraints to `^0.0.8`.

## 0.0.7

### Breaking Changes
- Removed `LAsyncScopedView`; use explicit `LAsyncScope + LView` composition instead.

## 0.0.6

### Breaking Changes
- **RENAMED** `LWatchVar` and `LWatchStatus` widgets renamed to `LBuilder` and `LStatusBuilder`.

### New Features
- **FEAT**: Added `LScopedView`, `LAsyncScopedView`, and `LScopedAsyncView` for simplified scoped dependency management.
- **FEAT**: Added static `put`, `lazyPut`, and `lazyPutAsync` factory methods to `LScope` and `LScopedView`.
- **FEAT**: Added `LSelectorBuilder` for sub-graph dependency view binding.
- **FIX**: Improved `LView` mounting performance.

## 0.0.5
- Production-ready documentation (Effective Dart compliance)
- Added `topics` to pubspec for improved discoverability
- Performance and stability improvements

## 0.0.4

- Optimized `LWatch` with fast-path for multiple dependencies.
- Reduced `LView` mounting overhead, improving "View Churn" metrics.
- Fixed reactivity issues in `LStatusBuilder`.
- Improved `BuildContext.levit` performance.

## 0.0.3

- Linting fixes and strict analysis compliance.

## 0.0.2

- Added documentation for `LxError`, `LScopedView`, `LState`, `LStatefulView`, and `LStatusBuilder`.
- Added example application.

## 0.0.1

- Initial release.
