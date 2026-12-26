# Levit Architecture & Patterns

Use this guide when building, refactoring, reviewing, or explaining Dart and Flutter code in this repository. For routine edits, start with [Quick Reference](QUICK_REFERENCE.md).

Levit is an **ownership-first runtime**, not only a state-management package. Its core model is:

1. A **scope** defines who can resolve what and when cleanup runs.
2. A **controller** (or **store**) owns cleanup for a unit of logic.
3. A **reactive value** defines what can trigger recomputation or rebuild.
4. **Flutter bindings** attach those rules to widget and route lifecycles.

---

## Repo Map

```text
packages/core/       levit_scope, levit_reactive, levit_dart_core,
                     levit_flutter_core, levit_monitor
packages/kits/       levit, levit_dart, levit_flutter
packages/tools/      levit_devtools, levit_lints, levit_mcp
examples/            runnable reference apps
docs/contributing/   contributor and agent guides
docs/using/          user-facing onboarding, recipes, stability, and SDK docs
skills/levit/        portable Agent Skill
```

### Canonical Examples

- [`examples/field_desk`](../../examples/field_desk) — offline-first macOS & Web app (Sembast persistence, isolate photo queue, DevTools/MCP walkthrough)
- [`examples/task_board`](../../examples/task_board) — controllers, reactive collections, cancellable save/upload workflows
- [`examples/route_scopes`](../../examples/route_scopes) — `LRouteScope`, `LRouteScope.async`, `LScope.put`
- [`examples/scope_playground`](../../examples/scope_playground) — scope boundaries, DI exploration, serialized session replacement, [late responses across visits](../../examples/scope_playground/lib/session_requests.dart)
- [`examples/async_catalog`](../../examples/async_catalog) — keyed queries (`lxAsyncMap`), pagination, optimistic updates, `LView.async`
- [`examples/pocket_player`](../../examples/pocket_player) — `LevitStateMixin` in ordinary `State`s (tickers, keep-alive, `didUpdateWidget`, `LxWorker` driving an `AnimationController`), `LLocalState` for local UI state
- [`examples/nexus_studio`](../../examples/nexus_studio) — full multi-package app (Flutter client + Dart server + shared pure-Dart domain)

---

## Package Choice & Layering

Prefer the high-level kits unless there is a specific reason to depend on a core package directly.

```text
levit_flutter    ->  levit_flutter_core + levit_dart (+ Flutter kit widgets/mixins)
levit            ->  levit_dart
levit_dart       ->  levit_dart_core (+ task/loop/time/query utilities)
levit_dart_core  ->  levit_scope + levit_reactive
```

### Imports

- **Flutter:** `package:levit_flutter/levit_flutter.dart`
- **Pure Dart:** `package:levit/levit.dart` (recommended app-level kit; re-exports `package:levit_dart/levit_dart.dart`)
- Each default kit includes `LevitTasksMixin`, `LevitRetryPolicy`, and task outcome/cancellation/exception types. Add sibling entry points from the same package as needed:
  - `utilities.dart` — keyed async maps (`lxAsyncMap`, `LxAsyncMap`), managed loops (`LevitLoopMixin`, `LevitLoopEngine`, plus `LevitLoopLifecycleMixin` in Flutter), timers, and countdowns.
  - `tasks.dart` — standalone `LevitTaskEngine`, `LevitTaskGroup`, isolate worker types (`LevitIsolateTaskContext`), caching, `LevitTaskMiddleware`, `LevitTaskTelemetry`, and `LevitTaskTracker`.
  - `testing.dart` — default kit plus isolated `LevitTestScope` (and `closeScopeLifecycleInTest` in Flutter). Import `utilities.dart` alongside `testing.dart` when testing utility helpers.
- Kits hide low-level `Lx` and `Ls` facades; use `Levit` (`Levit.currentScope`, `Levit.untracked`, `Levit.batch`, `Levit.batchAsync`, `Levit.isBatching`, `Levit.put`/`find`).
- Cross-package runtime hooks live in `package:<pkg>/spi.dart` (internal SPI — never import from application code).
- Lower-level imports (library authors only): `levit_flutter_core`, `levit_dart_core`, `levit_reactive`, `levit_scope`.
- Runtime telemetry: add `levit_monitor` separately (browser-safe default; `package:levit_monitor/levit_monitor_io.dart` for `LevitFileTransport`). Do not add `levit_monitor` unless diagnostics, event export, redaction, or shadow-state debugging is required.

---

## Bootstrap & Ownership

Auto-linking is **enabled by default** across Flutter and pure Dart. Reactive values (`0.lx`, `LxWorker`, etc.) created during controller construction, `onInit()`, or a `LevitStore` builder are automatically linked to their owner and closed on disposal—no manual `Levit.enableAutoLinking()` call is required.

Async capture follows the initializer's zone across awaits. A pending capture
elsewhere in the isolate is insufficient evidence of a missing capture list.
Only report that warning when the current zone has an active capture state.

For `late final` Levit fields on a controller or store, prefer the built-in `lx*` shorthands:
- `lxComputed(...)`, `lxAsyncComputed(...)`, `lxStream(...)`, `lxFuture(...)`
- `lxAsyncMap(...)` (from `utilities.dart`; auto-shares `taskEngine` on `LevitTasksMixin` controllers)
- `lxValueListenable(...)` (Flutter)

Reserve `own(...)` primarily for:
- External / non-reactive resources (`TextEditingController`, `FocusNode`, `ScrollController`, streams, timers, owned repositories, third-party clients with `dispose:`).
- Reactives created dynamically after `onInit()` (or controllers constructed directly outside a scope).
- Manual ownership mode when you explicitly opt out via `Levit.disableAutoLinking()` (re-enable with `Levit.enableAutoLinking()`).

`levit_monitor` never alters the auto-linking setting.

---

## Dependency Model

Use the `Levit` facade for application-level dependency registration and lookup.

### Registration & Resolution

- `Levit.put(() => ...)` — eagerly creates and registers (builder runs immediately).
- `Levit.lazyPut(() => ...)` — creates on first resolve.
- `Levit.lazyPutAsync(() async => ...)` — async lazy dependency; resolve with `findAsync`.
- `Levit.putFactory(() => ...)` / `Levit.putFactoryAsync(() async => ...)` — creates a fresh instance on every lookup.
- `Levit.alias<Port, Implementation>()` — local non-owning alias to an existing singleton registration.
- `Levit.find<T>()` / `Levit.findOrNull<T>()` — synchronous lookup from the active scope.
- `Levit.findAsync<T>()` / `Levit.findOrNullAsync<T>()` — asynchronous resolution.
- `Levit.isRegistered<T>()` / `Levit.isInstantiated<T>()` — registration probes.
- `await Levit.delete<T>()` / `await Levit.reset()` — remove or clear scope contents after awaited cleanup.

Key contracts:
- Use `tag` to disambiguate multiple registrations of the same type.
- Always register via builders (no preconstructed instance or future registration).
- Child scopes created via `createScope('name')` are owned by their parent by default (`ownedByParent: true`) and close before parent dependencies.
- Use `permanent: true` for dependencies that should survive a *non-forced* `reset()`. `scope.dispose()` always calls `reset(force: true)`, so permanents do not leak across disposed widget scopes or tests.
- Use `putFactory` / `putFactoryAsync` when each resolution should create a fresh instance. The registering scope owns disposable factory results (including async results arriving during removal); `await scope.releaseFactoryInstance(instance)` releases one early.
- If a factory's `onInit` or `didAttachToScope` throws synchronously, preserve the lookup error and roll back only the newly admitted instance. Track its cleanup on the registration so removal waits and reports failures. Keep earlier instances available for independent release.
- During factory rollback, guard drain and close against waiting for the same registration or its scope, including `waitForInitialization()`. Keep synchronous cancellation free to start deletion.
- On singleton hook failure, evict cached values for the typed key and every alias. Preserve lazy bindings for retry. Remove eager bindings and their aliases before notifying deletion observers.
- Do not replace an instantiated synchronous registration in place—`await Levit.delete<T>()` first.
- Optional lookups (`findOrNull` / `findOrNullAsync`) return `null` only for missing registrations; builder and type errors propagate.
- Construction that waits for itself fails with a `StateError` naming the path (`A -> B -> A`), for synchronous and pending asynchronous builders alike.
- Teardown gives up on each unfinished step after `scope.drainTimeout` and records a `TimeoutException`. The nearest scope that sets it decides (`null` waits without a limit); otherwise `LevitScope.defaultDrainTimeout` (30 seconds) applies. The default runs on a root-zone timer so that widget tests don't see a pending timer; an explicit limit uses the current zone and works with a fake clock.
- Report failures that nobody awaits when they happen, not at disposal: an async `onInit` that fails while its owner is in use goes to `Zone.handleUncaughtError`.
- Scope cleanup is LIFO, except that a dependency closes after everything that looked it up while being built. It is best-effort; multiple cleanup failures aggregate into `LevitDisposalException`. Self-disposal from inside initialization throws `StateError`.

### `LevitStore` and `LevitAsyncStore`

Use stores for portable, reusable state recipes instantiated per scope. Store identity is the definition object plus its optional variant `tag`. Lookups inherit an ancestor instance by default; pass `localOnly: true` for isolated local state. Install overrides before first local resolution via `scope.applyOverrides([store.overrideWith(...)])`; the receiving scope owns override resources:

```dart
final counterStore = LevitStore<LxVar<int>>((ref) {
  final count = ref.own(0.lx);
  return count;
});

// In Flutter:
LScopedView.store(counterStore, builder: (context, count) => Text('${count()}'));
context.levit.findStore(counterStore);
```

`LevitAsyncStore` resolves async setup via `LevitStore.async(...)`.

### Flutter Scope & Context APIs

Prefer Levit widgets over manual scope plumbing:
- `LScope`, `LScope.async` — subtree-owned lifetimes.
- `LScope.put` — create a scope and eagerly register one primary dependency.
- `LScopedView` — create a child scope and consume a synchronous dependency (for async flows, compose `LScope`/`LScope.async` with `LView`/`LView.async`).
- `LRouteScope`, `LRouteScope.async` — route identity as the ownership boundary.
- `LScope.capture` — re-provide the nearest scope to dialogs and overlays (prefer `showLevitDialog` / `showLevitModalBottomSheet` from `levit_flutter`).
- Omitted `name` / `scopeName` values are auto-generated and unique; set them only for stable diagnostic labels.

Consume dependencies from widget code via `context.levit` (lookup-only; never bare `Levit.find` when an `LScope` is in the tree):
- `context.levit.find<T>()`, `findOrNull`, `findAsync`, `findOrNullAsync`
- `context.levit.isRegistered`, `isInstantiated`
- `context.levit.findStore(store)` / `findStoreAsync(store)`

Use `LView` / `LView.async` when the dependency already exists in the nearest scope. Manipulate scopes directly only for route/overlay bridging, non-widget Dart integration, explicit test scopes, or framework-level work.

---

## Design Workflow

Before writing code:
1. Identify the lifetime boundary: app, route, feature, subtree, request, task, or test.
2. Create or reuse the matching Levit scope.
3. Put dependencies/controllers in the scope that owns them.
4. Keep reactive state near the controller or store that owns the mutation rules.
5. Use focused Flutter rebuild widgets around only the UI reading reactive values.
6. Register explicit cleanup (`own(...)`) for external and long-lived resources.

---

## Reactive State

Use `.lx` for reactive values. Call syntax reads only; write through `.value`:

```dart
final count = 0.lx;

count();          // read
count.value = 1;  // write
count.value;      // read
count.value++;    // write
```

- Use `.named('label')` for diagnostics and monitoring; construct sensitive reactives with `LxVar(secret, isSensitive: true)`.
- Collections: `LxList<T>()`, `LxMap<K, V>()`, `LxSet<T>()` (or `<T>[].lx`, `<K, V>{}.lx`, `<T>{}.lx`). Collections borrow their elements; observe a single address with `LxMap.entry(key)` or `LxList.entry(index)`.
- Derived state: `LxComputed(() => count() * 2)` and `LxComputed.async(() async => await fetchCount())` (prefer `lxComputed` / `lxAsyncComputed` on controllers and stores). A computed value runs again only if one of its inputs has another result, with or without listeners, and also when it is observed again. It can't notice changes of non-reactive state. Untracked reads while graph-change middleware is attached compute again.
- `LxStatus<T>` (`LxIdle`, `LxWaiting`, `LxSuccess`, `LxError`) models async state; render with `LWatch.status` or `.when(...)` / `.maybeWhen(...)` (check `status.hasLastValue` for nullable `T`).
- `LxAsyncComputed` and `LxWorker` support `LxAsyncConcurrency.latest` (default) and `LxAsyncConcurrency.exhaustLatest` (one running + one coalesced trailing run).
- Async computed values enter `LxWaiting` on first activation. Use `emitWaitingOnRecompute: true` to repeat that transition while retaining the last value.
- `LxStream` defaults to `LxStreamCompletionPolicy.close`; use `retain` to preserve status and rebind via `restartDeferred`.
- Side effects: prefer `LxWorker` in `onInit()` (auto-linked by default) over raw `.stream.listen` glue. Never declare `late final w = LxWorker(...)`.
- Batching: use `Levit.batch` or `Levit.batchAsync` for context-local notification coalescing (`batchAsync` does not provide value isolation or transaction rollback).
  A pending async batch in another zone must preserve the usual delivery
  order and count for writes made inside listeners.
- Fork zones for repeatable work, such as runs, batches and tasks, with
  `LxSpi.forkZone` instead of `runZoned`. Work can trigger its own next run from
  inside the previous one, and nested zones then leak and overflow the stack.
  Do not store a finished execution where a zone value or a future created in
  that zone can reach it.
- Disposal: reactive `dispose()` returns `Future<void>`, drains admitted work and subscriptions, and aggregates cleanup failures in `LxCleanupException`. Expose `LxReadable<T>` via `state.asReadable` to observation-only consumers.

---

## Controllers

Use `LevitController` for feature/screen logic and services that own resources; keep widget code thin.

```dart
class CounterController extends LevitController {
  // Auto-linked by default in constructors and onInit():
  final count = 0.lx.named('count');

  // Flutter ChangeNotifier subclasses dispose automatically via own(...) once
  // any Levit Flutter widget mounts (or LevitFlutter.ensureInitialized() /
  // LevitTestScope in non-widget tests):
  late final addController = own(TextEditingController());

  // Pass a typed dispose callback for other third-party / non-reactive resources:
  late final client = own(ApiClient(), dispose: (value) => value.close());

  void increment() => count.value++;
}
```

Use `lx*` shorthands (`lxComputed`, `lxAsyncComputed`, `lxStream`, `lxFuture`, `lxAsyncMap`, `lxValueListenable`) for `late final` Levit fields. Wrap external resources (timers, subscriptions, Flutter controllers, third-party clients) and reactives created dynamically after `onInit()`—or when auto-linking is explicitly disabled—in `own(...)`.

---

## Flutter Patterns

### App Root & Screen-Owned Controllers

```dart
runApp(
  LScope.put(
    () => AppController(),
    child: const MyApp(),
  ),
);
```

```dart
return LScopedView<CounterController>.put(
  () => CounterController(),
  builder: (context, controller) => Text('Count: ${controller.count()}'),
);
```

- With `autoWatch: true` (default on `LView` / `LScopedView`), read reactives directly in `buildView`/`builder`; do not wrap the entire return in `LWatch`. Set `autoWatch: false` and wrap narrower subtrees in `LWatch` on larger screens.
- Reconcile `LWatch` reads by object identity, including across factory instances with matching labels. Keep stream wrappers on the owner with `late final` and `lxStream`. Diagnostic metadata must never redirect a read.
- Do not rely on `markNeedsBuild` while a widget subscribes in its own build, because Flutter ignores it. `LWatch` runs its builder again instead.
- Both **page-scoped** (`LScopedView` per route/sheet) and **root-permanent** (`permanent: true` on the root scope, consumed with `LView`) lifetime styles are supported.
- See the [cold-start GoRouter example](../../examples/route_scopes/lib/academic_deep_link.dart) for an app-owned refresh adapter and destination-scoped lookup.
- **GoRouter:** Shell route + shell `LScopedView`/`LView` + nested page scopes is supported; `LRouteScope`/`LRouteScope.async` bind lifetime to route identity (see [`examples/route_scopes`](../../examples/route_scopes)).
- **Overlays:** Use `showLevitDialog` / `showLevitModalBottomSheet` (or `LScope.capture`) so dialogs/sheets keep access to page-local scopes.
- **Scope replacement & testing:** Consuming `LView`/`LView.async` have no `.put` constructor and resolve on mount, scope change, or explicit `args` change. Scope replacement on `LScope`/`LScope.async` is serialized and coalesces rapid argument changes. It waits for the previous scope by default and reports cleanup failures. A finite `replacementTimeout` bounds the combined wait for initialization and teardown. The separate `scope.drainTimeout` limits each cleanup step. Attach a stable `LScopeController` to inspect state, call `retry()`, and await terminal cleanup with `dispose()` (or `closeScopeLifecycleInTest` in `testWidgets` when owned broadcast `StreamSubscription`s close inside `FakeAsync`).

### Widget Guide

| Widget | Use when |
| :--- | :--- |
| `LWatch` | Implicit reactive rebuild around a focused subtree (`autoWatch: false` or standalone). Skips the builder while the computed values it reads keep their results |
| `LWatch.value` | Observe one explicit `LxReadable<T>` |
| `LWatch.select` | Small local derived values in hot UI paths |
| `LWatch.status` | `LxStatus<T>` waiting/error/success rendering |
| `LLocalState` | Local state for one subtree. Unmount closes local allocations and leaves explicitly owned fields with their owners, including lazy fields. |
| `LView` / `LView.async` | Consume an existing sync/async dependency from the nearest scope |
| `LScopedView` | Create a child scope and own a synchronous dependency (`.put`, `.store`, or subclass + `onConfigureScope`) |
| `LScope` / `LScope.async` | Subtree-owned sync/async lifetimes |
| `LRouteScope` / `LRouteScope.async` | Route-identity ownership boundaries and route visibility |
| `LScope.capture` | Carry nearest scope into imperative overlays (prefer `showLevitDialog` / `showLevitModalBottomSheet`) |

- **Widget ownership** follows allocation. In a `LevitStateMixin` state, `unowned_levit_resource` checks new resources such as `0.lx` and treats direct field reads such as `widget.controller.count` as borrowed. Observe cleanup futures for errors without blocking unmount.
- **Flutter interop:** `lxValueListenable(source)` / `source.asValueListenable()` creates a borrowing `ValueListenable<T>` adapter from any `LxReadable<T>`. Own it outside `build`; disposing the adapter only unsubscribes and never closes the source.
- **Flutter kit extras (`levit_flutter`):** `showLevitDialog`, `showLevitModalBottomSheet`, `LevitAppLifecycleMixin`, and `LevitLoopLifecycleMixin` (`utilities.dart`). For mount/unmount hooks, vsync, keep-alive or restoration, use an ordinary `StatefulWidget` and add `LevitStateMixin` (after ticker mixins) for `own(...)` / `lx*` ownership released in `dispose`. Levit adds to Flutter's `State`; it does not replace it.

---

## Pure Dart Patterns

Prefer `Levit.runInScope` for tests and short-lived workflows:

```dart
final result = await Levit.runInScope(() {
  Levit.put(() => ApiClient());
  return Levit.find<ApiClient>().ping();
});
```

For long-lived ownership, create and dispose scopes explicitly:

```dart
final scope = Levit.createScope('app');

scope.run(() {
  Levit.put(() => ApiClient());
  Levit.put(() => 0.lx, tag: 'count');
});

await scope.dispose();
```

Extend `LevitController` for services owning resources via `own()`, and implement `LevitDisposable` when a plain service only needs a `dispose()` method. Cleanup is awaited, LIFO, and idempotent. Lifecycle overrides must call `super.onInit()` and await/return `super.onBeforeClose()` and `super.onClose()`.

---

## Task, Query, Loop & Timer Utilities (`levit_dart`)

Keep controller task behavior independent of observation. `LevitTaskEngine`
owns scheduling, cancellation and completion. `_TaskHistory` records execution
transitions, overlapping runners, eviction and cleanup. `_TaskProjections`
creates controller-owned observables on demand. Only user-facing reads should
subscribe a computation to task state. Test changes both with and without
observers, including a first read during a running task.

Use `levit_dart` utilities (re-exported by `levit` and `levit_flutter`) for controller-owned async work:
- **Controller tasks** — `LevitTasksMixin` schedules work with `runTask`, `runLatest`, `runLatestOrNull`, `runDrop`, `runQueued`, `runJoin`, and `runCoalesceLatest`. Use `cancelTask` or `cancelAllTasks` to request cancellation. The controller owns `tasks`, `isBusy`, `totalProgress`, and `hasBlockingTasks` and creates each on first read.
- **Structured workflows & shutdown:** The mixin exposes a supervisor-root `taskGroup` and drains in `onBeforeClose` before other owned resources close. `taskGroup.runGroup` defaults to `cancelOnError` and inherits the earliest absolute deadline; only leaf tasks occupy worker slots (default `8` slots, `maxPending: 256`). Cancelled leaves retain their slots until exit by default. A finite `cancellationGrace` lets waiting work overlap them. Drain still accounts for all runners.
- **Retries & conflict policies:** `LevitRetryPolicy(shouldRetry: ..., maxRetries: ...)` provides bounded exponential backoff + jitter (cancellation and deadline errors are never retried). Conflict policies: `reject` (default), `join`, `drop`, `restart`, `enqueue`, `coalesceLatest`.
- **Isolates:** Use `ctx.offload(worker, input)` inside a running native task (reuses slot and cancellation, supports `progressStart`/`progressEnd`), or `scheduleIsolate` / `submitIsolate` / `runIsolateTask` for single-step isolate jobs. Import `tasks.dart` for `LevitIsolateTaskContext`.
- **Keyed queries (`utilities.dart`):** Use `lxAsyncMap<K, T>` / `LxAsyncMap<K, T>`; pass `map.entry(key)` to `LWatch.status` and await `fetch(key)` / `refresh(key)`.
- **Timers & loops (`utilities.dart`):** `LevitTimeMixin` provides debounce, throttle, intervals, and elapsed-time `LevitCountdown`s. It stops them in `requestCancel`, before any work drains, so pending callbacks never reach a closing controller and mixin order does not matter. `LevitLoopMixin` / `LevitLoopEngine` manage periodic loops—always await `stopService`, `stopAllServices`, and `dispose`, and keep manual pause (`pauseService`) separate from lifecycle bulk pause (`pauseAllServices`).
- **Selection state:** Keep selected IDs in a controller-owned `LxSet`; use `assignOne` for single selection.
- For [debounced search and refresh](../../packages/kits/levit_flutter/example/lib/catalog_sync.dart), invalidate the previous request before the delay. Share one task ID and guard publication with a revision and `!isClosed`.

---

## Middleware & Optional Tooling

Levit exposes DI (`Levit.addDependencyMiddleware`), reactive (`Levit.addStateMiddleware`), and task (`LevitTaskMiddleware.add`) middleware channels. Register one stable `token` per concern so re-registration replaces in place and teardown removes cleanly.

Because `levit_monitor` does not depend on `levit_dart`, bridge task transitions at app bootstrap using `LevitTaskTelemetry.attach(emit: LevitMonitor.emitCustomEvent)` (from your kit's `tasks.dart` barrel).

Keep inspector behavior in the monitor SPI. `LevitDependencyInitObserver`
reports the outcome of both synchronous setup hooks. `LevitSnapshotDiagnostics`
counts scope and registration work, including rollback. MCP and the VM Service
use `LevitStateSnapshot.timelinePage` for whole batches, compact scope records
and forward paging. Replay the [shared inspector events](../../test/fixtures/inspector_events.dart)
in both consumers when changing these contracts.

Keep comparison logic in the internal monitor SPI. Capture a
`LevitSnapshotBaseline` on demand and compare only observations from the
same producer session. Project scalar lifecycle metadata explicitly. Never
retain models, previews, payloads or events in a baseline. Keep scope progress
slots separate from DI event keys and distinguish cleanup registration from
attribution. A finding describes the endpoints only. Keep it outside live
health checks. Replay `editorGrowth` in both consumers and test the matching
MCP follow-up and DevTools navigation when adding a finding.

MCP investigations pin `sessionId` across calls. Keep `structuredContent`
and JSON text equivalent. `diagnose_runtime.nextQueries` must point to
read-only tools in that session. Scope timeline evidence with exclusive
`sinceSeq` and inclusive `untilSeq`. Match graph instances by `reactiveId`.
For task discovery and `inspect_task_execution`, combine
`snapshot.taskHistory.events` with `activeIsolates` and deduplicate by
sequence. Group by execution ID within a session. General history can roll
over while the task transitions are still available.

The [MCP workflow tests](../../packages/tools/levit_mcp/test/src/investigation_workflows_test.dart)
execute the JSON call examples in the [Levit investigation guide](../../skills/levit/references/monitoring_and_mcp.md)
against the registered server. Keep the examples and their fixture in sync.

Optional tooling in `packages/tools/`:
- **`levit_devtools`** (Dart 3.4+): Read-only Flutter DevTools extension host and `LevitVmServiceTransport` over `dart:developer` (UI source in `packages/tools/levit_devtools/levit_devtools_extension`).
- **`levit_lints`** (Dart 3.10+): Native Dart analyzer plugin with 12 rules (`await_levit_lifecycle`, `avoid_global_levit_in_widgets`, `discarded_levit_future`, `must_call_super_levit_lifecycle`, `unowned_levit_resource`, `avoid_late_lx_worker`, `avoid_plain_lx_status_fields`, `avoid_preconstructed_levit_put`, `avoid_void_levit_put`, `avoid_redundant_outer_lwatch`, `avoid_unscoped_overlay`, `avoid_inline_reactive_in_builder`).
- **`levit_mcp`** (Dart 3.7+): App-read-only stdio MCP server with inspector-local conditional watches and lifecycle baselines, accepting authenticated loopback `LevitWebSocketTransport` telemetry.
- **`skills/levit/`**: Portable Agent Skill for external repositories using Levit.

---

## Runtime Boundary & Related Guides

The core runtime stays storage-agnostic: persistence interfaces, codecs, storage adapters, and persistent task caches stay outside core runtime dependencies (see [`examples/field_desk`](../../examples/field_desk) for an offline-first Sembast pattern).

- [Quick Reference](QUICK_REFERENCE.md)
- [Development & Testing](DEVELOPMENT_AND_TESTING.md) (setup, CI checks, semantic test naming, release checklist)
- [Documentation Standards](DOCUMENTATION_STANDARDS.md) (DartDoc rules, change-propagation matrix, `check_docs.dart`)
- User docs: [Getting Started](../using/ONBOARDING.md) · [AI Workflow](../using/AI_WORKFLOW.md) · [Adopting Incrementally](../using/ADOPTING.md) · [Upgrading](../using/UPGRADING.md) · [Advanced Recipes](../using/ADVANCED.md) · [API Stability](../using/STABILITY.md) · [SDK Compatibility](../using/SDK_COMPATIBILITY.md)
