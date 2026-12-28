# levit_reactive

[![Pub Version](https://img.shields.io/pub/v/levit_reactive)](https://pub.dev/packages/levit_reactive)
[![Platforms](https://img.shields.io/badge/platforms-dart-blue)](https://pub.dev/packages/levit_reactive)
[![License: MIT](https://img.shields.io/badge/license-MIT-purple.svg)](https://opensource.org/licenses/MIT)
[![codecov](https://codecov.io/gh/softilab/levit/graph/badge.svg?token=O8WLU54V7O&flags=levit_reactive)](https://codecov.io/gh/softilab/levit)

`levit_reactive` is Levit's zero-dependency, pure-Dart fine-grained reactive runtime.

Building an application? Start with [`levit`](https://pub.dev/packages/levit) (pure Dart) or [`levit_flutter`](https://pub.dev/packages/levit_flutter) (Flutter) unless you want the reactive layer standalone.

---

## Quick Start

```yaml
dependencies:
  levit_reactive: ^0.5.0
```

```dart
import 'package:levit_reactive/levit_reactive.dart';

Future<void> main() async {
  final count = 0.lx;
  final doubled = LxComputed(() => count() * 2);

  final worker = LxWorker(doubled, (value) {
    print('doubled=$value');
  });

  count.value = 1;
  count.value = 2;

  await worker.dispose();
  await doubled.dispose();
  await count.dispose();
}
```

Read reactives with `count()` (or `count.value`) and write with `count.value = next`. Expose `state.asReadable` (`LxReadable<T>`) when consumers should observe without mutating or closing the source.

---

## Computed Values & Batching

- **Glitch-free topological propagation:** Derived graphs propagate in depth order so diamond dependencies evaluate consistently without duplicate emissions.
- **Dynamic tracking & memoization:** `LxComputed` tracks dependencies dynamically, preserves its cached result across inactive/active transitions, and recomputes only when an input's result actually changes. Call `refresh()` if an external non-reactive input changed. Opt into `staticDeps: true` only when every evaluation reads the exact same inputs.
- **Error recovery:** If a computed fails, changing an input read before the failure triggers recovery; widgets and downstream computeds observe the error on read, while plain listeners/streams also receive it on write.
- **Context-local batching:** `Lx.batch` coalesces synchronous notifications; `Lx.batchAsync` defers notifications within the current async context without blocking unrelated async contexts or rolling back writes on error. Check `Lx.isBatching` for the current context.

---

## Async State, Streams & Workers

### Async derived values (`LxComputed.async` / `LxAsyncComputed`)

Async computeds produce an `LxStatus<T>` (`LxIdle`, `LxWaiting`, `LxSuccess`, `LxError`) and support `LxAsyncConcurrency.latest` (default) or `LxAsyncConcurrency.exhaustLatest` (one active run plus one coalesced trailing run):

```dart
final results = LxComputed.async(
  () => search(query()),
  concurrency: LxAsyncConcurrency.exhaustLatest,
  emitWaitingOnRecompute: true,
);
```

First activation always enters `LxWaiting`. Pass `emitWaitingOnRecompute: true` to enter `LxWaiting` again on subsequent runs with the previous value retained in `lastValue`; omit it to keep the previous status visible until the next result arrives. Check `status.hasLastValue` (rather than `lastValue != null`) when `T` is nullable.

### Reconnectable streams (`LxStream`)

`LxStream` defaults to `LxStreamCompletionPolicy.close`. Choose `retain` to keep the latest status after source completion and rebind later with `restartDeferred`:

```dart
final updates = LxStream<int>.idle(
  completionPolicy: LxStreamCompletionPolicy.retain,
);

updates.restartDeferred(() => repository.watchUpdates());
```

### Side-effect workers (`LxWorker`)

Use `LxWorker.withContext` when a side effect can cooperate with cancellation (`latest` cancels superseded runs and drains `finally`):

```dart
final worker = LxWorker.withContext(query, (value, context) async {
  final hits = await api.search(value, cancelled: context.cancelled);
  context.throwIfCancelled();
  results.value = hits;
});
```

---

## Fine-Grained Collections

`LxList`, `LxMap`, and `LxSet` provide per-entry observation without rebuilding unrelated readers:

- Read `favorites[id]`, `selected.contains(id)`, `map.entry(key)`, or `list.entry(index)` to subscribe to a single address (`entry.exists` distinguishes missing keys from a present `null`).
- `LxMap.assign` preserves the destination map's key equality, including identity keys.
- Full traversals (`iterator`, `forEach`, `map`, `where`) subscribe to the whole collection.
- Collections borrow their elements (removing an item does not close it). After `dispose()`, void mutations no-op, boolean/map removals return `false`/`null`, and operations that must return a removed/updated value throw `StateError`.

---

## Privacy, Disposal & Middleware

- **Construction-time metadata & sensitivity propagation:** Create scalars with `.lxVar(name: 'label', isSensitive: true)` or `.lxVarNullable(...)` (and pass `name:` / `isSensitive:` to collection, stream, future, and computed constructors) so metadata is set before synchronous initialization observers run. Derived `LxComputed` values automatically inherit sensitivity from sensitive sources (set `isSensitive = false` explicitly if a derived projection like `isSignedIn` is safe to show), and derived streams inherit sensitivity at creation.
- **Awaited closure & listener errors:** `await rx.dispose()` stops notifications and admission immediately, drains pending async work and subscriptions, and aggregates cleanup failures in `LxCleanupException`. Synchronous listener errors rethrow the first error to the writer after remaining listeners run (async completion listener errors go to the current `Zone`) unless an `onReactiveError` middleware handles them.
- **Token-based middleware:** Register `LevitReactiveMiddleware` with one stable token per concern (`Lx.addMiddleware(monitor, token: #state_monitor)` / `Lx.removeMiddlewareByToken(#state_monitor)`). Worker statistics default off (`Lx.enableWorkerStats`).
