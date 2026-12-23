# Reactive State & Flutter Bindings (Levit 0.4.0)

## Core Reactive Primitives

Mark sources sensitive before deriving streams. Transformations copy the
flag at creation. Computed values are sensitive while they read a sensitive
source; set `isSensitive = false` on a result that is safe to show. After closing a collection, stop writing through its wrapper.
Flutter's default async error widgets hide exception details. Supply safe,
localized messages in custom builders.
- **`LxVar<T>` (`0.lx`)**: Mutable reactive cell. Read via `v.value` or `v()`; write via `v.value = next`.
- **Collections**: `LxList<T>` (`<T>[].lx`), `LxMap<K, V>` (`<K, V>{}.lx`), `LxSet<T>` (`<T>{}.lx`).
- **Narrow observation**:
  - `map.entry(key)` / `list.entry(index)` borrow a single address without rebuilding on unrelated mutations (note: list entry tracks position, not item identity).
  - `.asReadable` exposes `LxReadable<T>` (observation-only without setters or disposal) on any `LxBase<T>` reactive (`LxVar`, `LxList`, `LxMap`, `LxSet`, `LxComputed`, etc.).
- **`LxComputed<T>`**: Synchronous derived state with automatic dependency tracking. It runs again only if one of its inputs has another result, and keeps its result while unobserved, so split off cheap normalization (`lxComputed(() => search().trim())`) in front of expensive work. Read only reactive state in it, or call `refresh()`.
- **`LxComputed.async<T>`**: Async derived state producing `LxStatus<T>`. Supports `LxAsyncConcurrency.exhaustLatest` (one running + one coalesced trailing run).
- In 0.4.0, use `emitWaitingOnRecompute: true` on `lxAsyncComputed` to enter `LxWaiting` again while retaining the previous value. First activation always waits. Custom overrides must accept `bool? emitWaitingOnRecompute` and forward `emitWaitingOnRecompute ?? showWaiting` while the old name is deprecated through 0.4.x.
- **`LxStream<T>`**: Reactive stream wrapper (`LxStream.defer` + `restartDeferred` + `completionPolicy: retain` preserves and rebinds completed or reconnectable sources).
- **`LxWorker`**: Side effects on reactive changes. Prefer `LxWorker.withContext` for cooperative cancellation (`latest` cancels superseded runs and drains `finally`).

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

final snapshot = Levit.untracked(() => count.value);
final active = Levit.isBatching;
```

Use `Levit.batchAsync` when notifications must wait across awaits. Keep
loading indicators outside that batch so listeners see them immediately.
Writes in unrelated async contexts keep their usual notification order.

## Flutter Reactive Widgets

- **`LWatch(() => Widget)`** tracks reads by object identity. Keep wrappers on the owner with `late final count = lxStream(() => repo.counts);`. Names and owner IDs are for diagnostics. Keep the builder free of side effects: it can run again within one build when a source changes as `LWatch` subscribes.
- **`LView` / `LScopedView` (`autoWatch`)**: Defaults to `autoWatch: true`. For small screens, read reactives directly in `buildView` and omit outer `LWatch`. For large screens, set `autoWatch: false` and place focused `LWatch` widgets around dynamic leaves.
- **Deferred reads are not tracked.** `autoWatch` and `LWatch` track only reads made while their builder runs. A read inside a callback that runs later (`LayoutBuilder`, `Builder`, a `SliverChildBuilderDelegate` item builder) is not tracked and goes stale after a source-only change. Read the value before returning the deferred builder, or wrap that leaf in its own `LWatch`:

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

  Test it by changing only the reactive source, then pumping once.
- **`LBuilder` / `LSelectorBuilder`**: Explicit or selector-based rebuild boundaries.
- `LWatch`, `LBuilder` and `LStatusBuilder` skip their builder when an `LxComputed` runs again with an equal result. Derive what a row shows (`lxComputed(() => selectedId() == id)`) so that only affected rows rebuild. Don't rely on such a rebuild to show plain fields.
- **`LStateBuilder` / `LevitStateMixin`** support local state without a scope or controller. `LStateBuilder` runs `create` once per mount and closes local reactives on unmount. Explicitly owned lazy fields stay open. Use `dispose:` for other resources. Cleanup futures report errors through `FlutterError` without delaying unmount. Apply `LevitStateMixin` after ticker mixins to use `own(...)` and `lx*` on an ordinary `State`.
- **`LStatusBuilder<T>`**: Renders `LxStatus<T>` (`LxIdle`, `LxWaiting`, `LxSuccess`, `LxError`):

```dart
LStatusBuilder<User>(
  controller.userStatus,
  onIdle: (status) => const Text('Ready'),
  onWaiting: (status) => const CircularProgressIndicator(),
  onError: (status) => Text('Error: ${status.error}'),
  onSuccess: (user) => Text(user.name),
)
```

- Check `status.hasLastValue` to distinguish "no prior data" from a successful `null`.
- Construct custom transitions with `.fromPrevious` or `.retained`.
- **Flutter `ValueListenable` interop**: `source.asValueListenable()` — retain/own the adapter outside `build`; disposing the adapter unsubscribes without closing `source`.
- **Kit helpers (`levit_flutter`)**: `LevitAppLifecycleMixin`, `showLevitDialog`, `showLevitModalBottomSheet`. Add `package:levit_flutter/utilities.dart` for `LevitLoopLifecycleMixin`.
