# Levit Quick Reference

Fast orientation for routine edits and reviews. For full detail on scopes, stores, async DI, middleware, or unfamiliar APIs, read [Architecture & Patterns](ARCHITECTURE_AND_PATTERNS.md).

**Core model:** `scope (lifetime) -> controller / store (owner) -> reactive state -> Flutter bindings`.

- **Recommended SDK for all tools:** Dart 3.10.0+ or Flutter 3.38.1+.
- **Runtime kit minimums:** Dart 3.2.0+ and Flutter 3.16.0+. See [SDK Compatibility](../using/SDK_COMPATIBILITY.md).
- **Before coding:** Identify the lifetime boundary first (app, route, feature, subtree, or test), then pick the matching scope widget or `Levit.createScope('name')`.

---

## Imports & Layering

- **Flutter apps:** `package:levit_flutter/levit_flutter.dart`
- **Pure Dart apps:** `package:levit/levit.dart` (recommended app-level kit; re-exports `levit_dart`)
- **Default kit includes:** `LevitTasksMixin`, `LevitRetryPolicy`, and task outcome/cancellation/exception types. Add sibling entry points from the same kit as needed:
  - `utilities.dart` — keyed async maps (`lxAsyncMap`, `LxAsyncMap`), managed loops (`LevitLoopMixin`, `LevitLoopEngine`, plus `LevitLoopLifecycleMixin` in Flutter), timers, and countdowns (`LevitTimeMixin`, `LevitCountdown`).
  - `tasks.dart` — standalone `LevitTaskEngine`, `LevitTaskGroup`, isolate worker types (`LevitIsolateTaskContext`), caching, `LevitTaskMiddleware`, `LevitTaskTelemetry`, and `LevitTaskTracker`.
  - `testing.dart` — default kit plus `LevitTestScope` (and `closeScopeLifecycleInTest` in Flutter). Add `utilities.dart` when testing utility helpers.
- Kits hide low-level `Lx` and `Ls` facades; use `Levit` (`Levit.currentScope`, `Levit.untracked`, `Levit.batch`, `Levit.batchAsync`, `Levit.isBatching`, `Levit.put`/`find`).
- Use core packages only when kits are insufficient; internal cross-package hooks live in `package:<pkg>/spi.dart` (never import `spi.dart` in application code).
- **Layering:** `levit_flutter -> levit_flutter_core + levit_dart -> levit_dart_core -> levit_scope + levit_reactive`. Add `levit_monitor` separately only when diagnostics are needed (browser-safe default; `levit_monitor_io.dart` for `LevitFileTransport`).
- **Canonical examples:** `field_desk`, `task_board`, `route_scopes`, `scope_playground`, `async_catalog`, `pocket_player`, `nexus_studio`. See [GoRouter deep links](../../examples/route_scopes/lib/academic_deep_link.dart) and [A → B → A cancellation](../../examples/scope_playground/lib/session_requests.dart).

---

## Bootstrap & Ownership

- **Auto-linking is enabled by default** in both Flutter and pure Dart: reactive values created in a controller constructor, `onInit()`, or a `LevitStore` builder are owned and closed automatically. Call `Levit.disableAutoLinking()` only when opting into fully manual ownership (`Levit.enableAutoLinking()` re-enables it; check `Levit.isAutoLinkingEnabled`).
- In Flutter, mounting `LScope` or `LScope.async` automatically registers the Flutter `ChangeNotifier` disposal adapter (call `LevitFlutter.ensureInitialized()` or use `levit_flutter/testing.dart`'s `LevitTestScope` in non-widget Flutter tests).
- `levit_monitor` never alters the auto-linking setting.
- Use `lx*` shorthands (`lxComputed`, `lxAsyncComputed`, `lxStream`, `lxFuture`, `lxAsyncMap`, `lxValueListenable`) for `late final` Levit fields.
- Reserve `own(...)` for external disposables (Flutter `ChangeNotifier`s like `TextEditingController`, `FocusNode`, `ScrollController` dispose automatically via `own(...)`; pass `dispose:` for third-party objects) and reactives allocated dynamically after `onInit()`.

---

## Dependency Injection

- Register session-specific builders in the session scope. Ambient lookups inside builders and setup hooks use the registration owner across awaits.
- Register with builders only: `Levit.put(() => ...)`, `lazyPut`, `lazyPutAsync`, `putFactory`, `putFactoryAsync`.
- `Levit.alias<Port, Implementation>()` — non-owning local singleton alias.
- `Levit.find<T>()` in pure Dart; `context.levit.find<T>()` in Flutter widgets (lookup-only).
- Optional lookups (`findOrNull` / `findOrNullAsync`) return `null` only on absence; builder and type errors propagate.
- `tag` disambiguates same-type registrations; `putFactory` / `putFactoryAsync` create a fresh instance per lookup (registering scope owns disposable factory results; `await scope.releaseFactoryInstance(instance)` releases early).
- Synchronous factory hook failures start rollback immediately. From outside drain and close, await the registering scope's `waitForInitialization()` for settlement and await removal to observe cleanup errors.
- After a singleton hook fails, lazy registrations keep their aliases and rebuild on retry. A failed `put` removes the binding and its aliases.
- `permanent: true` survives non-forced `reset()` only; `scope.dispose()` always force-clears all owned registrations.
- `createScope('name')` owns child scopes by default (`ownedByParent: true`).
- `LevitStore` / `LevitAsyncStore` — portable per-scope recipes (optional `name:` for diagnostics); resolve via `scope.findStore`, `ref.findStore`, or `context.levit.findStore`; inherit from ancestors by default (`localOnly: true` forces local state); override via `scope.applyOverrides([...])`.
- Always `await` `Levit.delete`, `Levit.reset`, `scope.dispose`, and `Levit.runInScope`. Delete and await an instantiated registration before replacing it.
- **Flutter scope widgets:** `LScope`, `LScope.async`, `LScope.put`, `LScopedView`, `LRouteScope`, `LRouteScope.async`, `LScope.capture`, `showLevitDialog` / `showLevitModalBottomSheet`. Omitted `name`/`scopeName` values are auto-unique. Do not manually create or dispose scopes in ordinary widget code.

---

## Reactive State & Controllers

- `0.lx` — reactive value; `call()` reads only; write via `count.value`.
- Use `val.lxVar(name: 'label', isSensitive: true)` to set metadata before synchronous observers run. Use `.lxVarNullable(...)` for nullable state. Owned shorthands accept the same options. Names remain visible.
- `LxList` / `LxMap` / `LxSet` or `<T>[].lx` — collections (borrow contents).
- `LxComputed(() => ...)` / `LxComputed.async(() async => ...)` — prefer `late final x = lxComputed(...)` / `lxAsyncComputed(...)` on controllers and stores; `await computed.wait` for the next settled async value or error.
- First activation enters `LxWaiting`. Use `emitWaitingOnRecompute: true` to enter it on subsequent runs with the last value retained.
- `LxAsyncConcurrency.exhaustLatest` — one running execution plus one coalesced trailing run.
- `LxStream` with `completionPolicy: LxStreamCompletionPolicy.retain` preserves and rebinds a completed source (prefer `late final s = lxStream(() => ...)`).
- `LxMap.entry` / `LxList.entry` — borrowed single-address observation; `LxAsyncMap` (`lxAsyncMap` from `utilities.dart`) — keyed task-backed queries.
- `LxReadable<T>` / `state.asReadable` — observation-only interface.
- `LxStatus<T>` + `LWatch.status` / `status.when(...)` / `status.maybeWhen(...)` — async UI states (check `status.hasLastValue` for nullable `T`).
- `LxWorker` / `LxWorker.withContext` — side effects in `onInit()` (auto-linked; never declare `late final w = LxWorker(...)`).
- `Levit.batch` / `Levit.batchAsync` — context-local notification coalescing.
- Reactive `dispose()` returns `Future<void>` and aggregates errors into `LxCleanupException`.
- Extend `LevitController` for feature/screen logic or resource-owning services; implement `LevitDisposable` for simple one-method `dispose()` services. Always call `super.onInit()` and `await` (or return) `super.onBeforeClose()` and `super.onClose()`.

```dart
@override
void onInit() {
  super.onInit();
  LxWorker(contextVar, (_) async => await reload());
}
```

---

## Flutter Widgets

- `LWatch` tracks sources by identity. Keep wrappers in stable owner fields such as `late final count = lxStream(() => repo.counts);`.
- `LWatch` / `LWatch.value` / `LWatch.status` rebuild for an `LxComputed` only when its result changes (`==` or `equals:`). A returned object that is identical but mutable counts as changed.
- A computed value keeps its result while nobody observes it. Read only reactive state in it, or call `refresh()`.
- `LView` / `LScopedView` have `autoWatch: true` by default — read reactives directly in `buildView`/`builder`; do not wrap the entire return tree in `LWatch`.
- `LWatch.value` / `LWatch.select` / `LWatch.status` — observe explicit `LxReadable<T>`.
- Use `LLocalState` for inline local state or `LevitStateMixin` after ticker mixins on an ordinary `State`. Own new fields with `late final x = own(0.lx)`. Leave borrowed fields such as `widget.controller.count` with their original owner.
- `LView` / `LView.async` — consume an existing dependency (no `.put`; pass `args:` to re-resolve when inputs change).
- `LScopedView.put` or subclass + `onConfigureScope` — create a child scope and own a controller.
- `LScopeController` — serialized replacement by default (a finite `replacementTimeout` permits overlap), `retry()`, awaited `dispose()`. Setup and cleanup failures go to `FlutterError.reportError`.
- `lxValueListenable(source)` / `source.asValueListenable()` — borrowing adapter; own outside `build`.
- Kit extras (`levit_flutter`): `showLevitDialog`, `showLevitModalBottomSheet`, `LevitAppLifecycleMixin`, plus `LevitLoopLifecycleMixin` from `utilities.dart`.

---

## Testing, Tasks & Tooling

- Coordinate leaves from a group body. The body of a running leaf cannot submit another task to its own engine; task callbacks, listeners and workers can.
- Handle or listen to every `runTask` / `schedule` failure. Unobserved failures reach the current `Zone`; `submit(...)` leaves them to `outcome`, `result` or `onError`.
- **Tests:** Use `LevitTestScope(overrides: [...])` from `testing.dart` (`addTearDown(harness.dispose)`, `harness.track(...)`, `await harness.settle()`). For widget unmount teardown, attach `LScopeController` to `LScope` and await `lifecycle.dispose()` (or `closeScopeLifecycleInTest` when owned broadcast `StreamSubscription`s cancel inside `FakeAsync`). Short pure-Dart scopes: `await Levit.runInScope(...)`; long-lived: `Levit.createScope('name')` + `await scope.dispose()`.
- **Tasks (`levit_dart`):** `LevitTasksMixin` owns `taskEngine` and its supervisor `taskGroup` and drains in `onBeforeClose`. Cancelled runners retain slots until exit unless you set a finite `taskEngine.cancellationGrace`. Use `taskGroup.runGroup` for `cancelOnError` workflows, `LevitRetryPolicy(shouldRetry: ..., maxRetries: ...)` for retries, and `LevitTaskPolicy` (`reject`, `join`, `drop`, `restart`, `enqueue`, `coalesceLatest` or `runLatest` / `runLatestOrNull` / `runDrop` / `runQueued` / `runJoin` / `runCoalesceLatest`). Use `ctx.offload(worker, input)` (or `scheduleIsolate` / `submitIsolate` / `runIsolateTask`) for native isolate work. Keep selected IDs in an `LxSet` (`assignOne` for single selection).
- **Middleware:** `Levit.addDependencyMiddleware` / `Levit.addStateMiddleware` / `LevitTaskMiddleware.add` with one stable `token` per concern. Bridge task transitions with `LevitTaskTelemetry.attach(emit: LevitMonitor.emitCustomEvent)` (from `tasks.dart`).
- **Optional tools (`packages/tools/`):**
  - `levit_devtools` (Dart 3.4+) — read-only Flutter DevTools extension (`LevitDevTools.attach()`).
  - `levit_lints` (Dart 3.10+) — native analyzer plugin (12 lifecycle/scoping/registration/overlay/builder rules).
  - `levit_mcp` (Dart 3.7+) — app-read-only live runtime MCP server with inspector-local watches and baselines (`levit_mcp`).
  - For lifecycle checks, capture before the action and compare after teardown in DevTools **Diagnostics** or with `capture_baseline` and `compare_snapshot` in the same MCP session. Release your baseline with `clear_baseline`.
  - `skills/levit/` — portable Agent Skill.

---

## Anti-Patterns

- Putting feature state in the root/global scope.
- Calling `Levit.find` in Flutter widgets instead of `context.levit.find`.
- Wrapping an entire `LView`/`LScopedView` body in `LWatch` when `autoWatch: true`.
- Declaring `late final w = LxWorker(...)` (create workers in `onInit()`).
- Putting business logic in widgets or manual scope plumbing in ordinary UI.
- Importing low-level core packages or `spi.dart` in application code.
- Showing imperative dialogs/sheets without `showLevitDialog` / `showLevitModalBottomSheet` / `LScope.capture`.

---

## Validation & Further Reading

```bash
melos run format
melos run spelling
melos run ci:dev --no-select
melos run analyze --no-select
melos run doc:check
melos run test --no-select
melos run test:flutter --no-select
melos run ci --no-select
```

- Full architecture & patterns: [Architecture & Patterns](ARCHITECTURE_AND_PATTERNS.md)
- Setup, CI, test naming & release workflow: [Development & Testing](DEVELOPMENT_AND_TESTING.md)
- DartDoc, README, and change-propagation rules: [Documentation Standards](DOCUMENTATION_STANDARDS.md)
- User-facing guides: [Onboarding](../using/ONBOARDING.md) · [AI Workflow](../using/AI_WORKFLOW.md) · [Adopting](../using/ADOPTING.md) · [Upgrading](../using/UPGRADING.md) · [Advanced Recipes](../using/ADVANCED.md)
