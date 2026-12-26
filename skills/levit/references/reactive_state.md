# Reactive State & Flutter Bindings

## Core Reactive Primitives

- **`LxVar<T>` (`0.lx`)**: Mutable reactive cell. Read via `v()` (or `v.value`); write via `v.value = next`. Use `v.lxVar(name: 'label', isSensitive: true)` / `.lxVarNullable(...)` to set metadata before synchronous observers run.
- **Collections**: `LxList<T>` (`<T>[].lx`), `LxMap<K, V>` (`<K, V>{}.lx`), `LxSet<T>` (`<T>{}.lx`). Collections borrow their elements; after `dispose()`, stop mutating through the wrapper.
- **Fine-grained observation**:
  - `map[key]`, `map.entry(key)`, `list.entry(index)`, and `set.contains(id)` observe a single address without rebuilding on unrelated mutations (note: list entry tracks position, not item identity).
  - `.asReadable` exposes an observation-only `LxReadable<T>` without setters or `dispose()`.
- **`LxComputed<T>`**: Synchronous derived state with dynamic dependency tracking. Recomputes only when an input's result actually changes, and keeps its cached result while unobserved — split cheap normalization (`lxComputed(() => search().trim())`) in front of expensive work. Read only reactive state inside it, or call `refresh()`.
- **`LxAsyncComputed<T>` (`lxAsyncComputed` / `LxComputed.async`)**: Async derived state producing `LxStatus<T>`. Supports `LxAsyncConcurrency.latest` (default) and `LxAsyncConcurrency.exhaustLatest`. First activation always enters `LxWaiting`; pass `emitWaitingOnRecompute: true` to repeat `LxWaiting` with `lastValue` retained on subsequent runs.
- **`LxStream<T>`**: Lazy stream wrapper (`lxStream(() => ...)` / `LxStream.defer`). Use `completionPolicy: LxStreamCompletionPolicy.retain` + `restartDeferred` for reconnectable streams.
- **`LxWorker`**: Side effects on reactive changes in `onInit()`. Prefer `LxWorker.withContext` for cooperative cancellation (`latest` cancels superseded runs and drains `finally`).
- **Sensitivity propagation**: Mark sources sensitive at construction before deriving streams. `LxComputed` / `LxAsyncComputed` automatically inherit sensitivity while reading a sensitive source (set `isSensitive = false` on derived values that are safe to show).

## Batching & Untracked Reads (`Levit` Facade)

In kits (`levit` / `levit_flutter`), `Lx` and `Ls` are hidden — always use `Levit`:

```dart
Levit.batch(() {
  firstName.value = 'Ada';
  lastName.value = 'Lovelace';
});

status.value = 'loading';
final result = await fetchData();
Levit.batch(() {
  data.value = result;
  status.value = 'ready';
});

final snapshot = Levit.untracked(() => count());
final active = Levit.isBatching;
```

Use `Levit.batchAsync` only when notifications must wait across awaits (keep loading indicators outside the batch so listeners see them immediately).

## Flutter Reactive Widgets

- **`LWatch(() => Widget)`** tracks sources by object identity (names and owner IDs are diagnostic only). Keep wrappers in stable owner fields (`late final count = lxStream(() => repo.counts);`). Keep builders side-effect-free: `LWatch` may re-run within one build if subscribing starts a source that changes immediately.
- **Unchanged computed skip:** `LWatch`, `LWatch.value`, and `LWatch.status` skip rebuilding when an `LxComputed` re-evaluates to an equal result. Derive row projections (`lxComputed(() => selectedId() == id)`) so only affected rows rebuild.
- **`LView` / `LScopedView` (`autoWatch`)**: Defaults to `autoWatch: true`. For compact screens, read reactives directly in `buildView` and omit an outer `LWatch`. For large screens, set `autoWatch: false` and place focused `LWatch` widgets around dynamic leaves.
- **Deferred reads are not tracked:** `LWatch` / `autoWatch` only track reads executed synchronously while their builder runs. Reads inside deferred callbacks (`LayoutBuilder`, `Builder`, `SliverChildBuilderDelegate`) must either happen before the callback or inside a leaf `LWatch`:

```dart
LayoutBuilder(
  builder: (context, constraints) => Row(
    children: [
      LWatch(() => Text('${controller.count()}')), // Tracked at the leaf.
      if (constraints.maxWidth > 600) const Sidebar(),
    ],
  ),
)
```

- **`LWatch.value` / `LWatch.select`**: Explicit single-source or local-selector rebuild boundaries.
- **`LLocalState` / `LevitStateMixin`**: Ephemeral widget-only state without a scope or controller. `LLocalState` runs `create` once per mount and closes local reactives on unmount (leaving borrowed/owned controller fields untouched; use `dispose:` for non-reactive resources). Apply `LevitStateMixin` after ticker mixins on an ordinary `State` and wrap newly allocated fields explicitly (`late final x = own(0.lx)`).
- **`LWatch.status<T>`**: Renders `LxStatus<T>` (`LxIdle`, `LxWaiting`, `LxSuccess`, `LxError`; default error widgets hide raw exception text, so supply localized builders):

```dart
LWatch.status<User>(
  controller.userStatus,
  onIdle: (status) => const Text('Ready'),
  onWaiting: (status) => const CircularProgressIndicator(),
  onError: (status) => Text('Error: ${status.error}'),
  onSuccess: (user) => Text(user.name),
)
```

  Check `status.hasLastValue` (not `lastValue != null`) when `T` is nullable. Construct custom transitions with `.fromPrevious` or `.retained`.
- **Flutter `ValueListenable` interop**: Create `lxValueListenable(source)` once on the owner (never inside `build`); disposing the adapter unsubscribes without closing `source`.
- **Kit helpers (`levit_flutter`)**: `LevitAppLifecycleMixin`, `showLevitDialog`, `showLevitModalBottomSheet` (plus `LevitLoopLifecycleMixin` from `utilities.dart`).
