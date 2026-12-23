# levit_reactive

[![Pub Version](https://img.shields.io/pub/v/levit_reactive)](https://pub.dev/packages/levit_reactive)
[![Platforms](https://img.shields.io/badge/platforms-dart-blue)](https://pub.dev/packages/levit_reactive)
[![License: MIT](https://img.shields.io/badge/license-MIT-purple.svg)](https://opensource.org/licenses/MIT)
[![codecov](https://codecov.io/gh/softilab/levit/graph/badge.svg?token=O8WLU54V7O&flags=levit_reactive)](https://codecov.io/gh/softilab/levit)

## Purpose & Scope

`levit_reactive` is Levit's pure Dart reactive runtime.

Building an application? Start with [`levit`](https://pub.dev/packages/levit)
(pure Dart) or [`levit_flutter`](https://pub.dev/packages/levit_flutter)
(Flutter) unless you specifically want the reactive layer standalone.

This package owns:

- Mutable and read-only reactive values (`.lx`, `LxVar`, `LxReadable<T>`).
- Derived state (`LxComputed`, `LxComputed.async`) and `LxStatus<T>`.
- Side-effect workers (`LxWorker`, `LxWorker.withContext`).
- Borrowing collection entries (`LxMap.entry`, `LxList.entry`).
- Context-local batching (`Lx.batch`, `Lx.batchAsync`) and reactive middleware.

Dependency injection lives in `levit_scope`; Flutter bindings live in
`levit_flutter_core` and `levit_flutter`.

## Getting Started

```yaml
dependencies:
  levit_reactive: ^0.4.0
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

  await worker.close();
  await doubled.close();
  await count.close();
}
```

## Reads, Batching & Computed Dependencies

Calling `refresh()` also invalidates consumers of an inactive computed.
After a dynamic eager computation fails, changing an input read in the
failed branch can trigger recovery. The next successful run drops unused
dependencies. Computed values and widgets that read a failing eager value, such
as one from `select(...)`, get its error when they read it. If a plain listener
or a stream subscriber observes it, the write throws the error as well.
- **Read vs. write:** `count()` and `count.value` read; assign with
  `count.value = next` (including for nullable values).
- **Dynamic tracking by default:** `LxComputed` tracks dependencies dynamically
  and reuses subscriptions when read order stays stable, including repeated
  passes over the same inputs. Opt into
  `staticDeps: true` only when every evaluation reads the exact same reactive
  inputs; inactive/closed computations release subscriptions and reconnect when
  observation resumes.
- **Reuse of results:** A computed value runs again only if one of its inputs has
  another result, with or without listeners. Observing it again after a while
  reuses its result too. It can't notice changes of plain fields or of
  `DateTime.now()`: make them reactive, or call `refresh()`.
- **Context-local batching:** `Lx.batch` coalesces synchronous notifications;
  `Lx.batchAsync` defers notifications within the current async context without
  rolling back writes on error. A pending batch in another context preserves
  normal listener order, including writes made inside a listener. Check
  `Lx.isBatching` for the current context.
- **Read-only exposure:** Expose `state.asReadable` (`LxReadable<T>`) to
  observation-only consumers so they cannot mutate, refresh, or close the source.

## Async Concurrency & Workers

Async computed values and `LxWorker` accept `LxAsyncConcurrency`:

- `latest` (default): invalidations may overlap and only the latest result is
  published.
- `exhaustLatest`: runs one execution at a time and coalesces intermediate
  changes into one trailing run. If every observer leaves and a new one arrives,
  the new run does not wait for the abandoned one.

```dart
final results = LxComputed.async(
  () => search(query()),
  concurrency: LxAsyncConcurrency.exhaustLatest,
  emitWaitingOnRecompute: true,
);
```

Changing several inputs in one batch starts one run. Errors from asynchronous
`LxWorker` callbacks reach the current `Zone`, with or without statistics.

`LxAsyncComputed`, `LxComputed.async` and `LxComputed.deferred` enter
`LxWaiting` on first activation, even with an initial value. By default later
runs keep the previous status. Set `emitWaitingOnRecompute: true` to enter
`LxWaiting` again with the previous value retained. A non-null setting takes
precedence over `showWaiting`, deprecated for removal in 0.5.0.

Use `LxWorker.withContext` when a side effect can cooperate with cancellation:

```dart
final worker = LxWorker.withContext(query, (value, context) async {
  final hits = await api.search(value, cancelled: context.cancelled);
  context.throwIfCancelled();
  results.value = hits;
});
```

A boolean `LxWorker.watchValue(source, true, callback)` runs for each matching
notification, including `refresh()`.

## Re-Bindable Streams & Retained Statuses

`LxStreamCompletionPolicy.close` is the default. Choose `retain` when a
completed stream should preserve its last status and be explicitly rebound:

```dart
final updates = LxStream<int>.idle(
  completionPolicy: LxStreamCompletionPolicy.retain,
);

updates.restartDeferred(() => repository.watchUpdates());
```

Use `source.isSuccess` or `status is LxSuccess<T>` for the current result.
`LxStatus.hasLastValue` distinguishes absent data from a successful `null`,
letting UI render retained data including `null`. Use
`LxWaiting<T>.fromPrevious(status)`, `LxError<T>.fromPrevious(error, stack, status)`,
or `.retained(value)` to preserve nullable prior data (future, stream, and
async computed transitions do this automatically).

## Collection Entries

After close, collection mutations leave borrowed storage untouched. Void
mutations are ignored, boolean mutations return false and map removal
returns null. List removals that must return an element, `update` and
`putIfAbsent` throw `StateError`. Raw references to the backing data remain
under the caller's control.
Use `selected.contains(id)` inside a reactive computation to observe one set
member. Adding or removing a different ID leaves that computation idle.
Iterating an `LxSet` observes the whole set. Cached lazy iterables and cast
views follow replacements of the backing set, and writes through a cast view
notify the original set's observers.

Read `favorites[id]` or pass `favorites.entry(id)` to observe a single key
(`entry.exists` distinguishes a missing key from a present `null`). A list entry
follows a position through insertions/removals; use a keyed map when identity
must survive reordering. Collections borrow their contents—removing an item
does not close it. For keyed task-backed queries with automatic caching and
eviction, import `LevitAsyncMap` from your kit’s `utilities.dart`.

## Asynchronous Lifetimes & Diagnostics

- **Awaited closure:** Reactive `close()` returns `Future<void>`. Closing stops
  notification and admission immediately, drains admitted work and
  subscriptions, and aggregates cleanup failures into `LxCleanupException`.
  Disposal middleware cannot block cleanup.
- **Cancellation vs. drain:** `LxAsyncResource.requestCancel()` (imported from
  `package:levit_reactive/spi.dart`) signals cancellation; `drain()` awaits
  completion.
- **Middleware (token-based):** Register reactive observers with a stable token
  for idempotent replacement and explicit teardown:

```dart
import 'package:levit_reactive/levit_reactive.dart';

const monitorToken = #state_monitor;

void configure(LevitReactiveMiddleware monitor) {
  Lx.addMiddleware(monitor, token: monitorToken);
}

void teardown() {
  Lx.removeMiddlewareByToken(monitorToken);
}
```

- **Listener errors:** The first error a listener throws is rethrown to the code
  that wrote the value, after every other listener ran. If the update
  comes from a completing `LxFuture` or `LxAsyncComputed`, the error goes to the
  current `Zone`. A middleware with `onReactiveError` handles these errors instead. Diagnostics tools implement
  `LevitReactiveErrorObserver` from `spi.dart` to record them without hiding
  them.

- **Opt-in diagnostics:** Worker statistics default off (`Lx.enableWatchMonitoring`).
  Implement `LevitReactiveMetadataObserver` (imported from
  `package:levit_reactive/spi.dart`) to observe name, owner, and sensitivity
  updates; mark `isSensitive: true` at construction to redact initial creation
  events.

## Design Principles

- **Ordered propagation:** deterministic notification and batch semantics.
- **Fine-grained tracking:** recompute only what actually read a changed source.
- **Explicit awaited lifetimes:** clean teardown with aggregated errors.

Runtime tooling can read the cached slot of a built-in reactive with
`LxSpi.cachedValue` from `package:levit_reactive/spi.dart`. Reading this slot
leaves dependency tracking, subscription counts and deferred sources alone.
The internal, unstable `LxSpi.wrapStandardMap` hook lets Levit packages wrap
an indexed backing map with ordinary Dart key equality. It preserves targeted
key notifications. A replacement backing map may define custom equality, so
observation switches to checking all watched keys.

## Metadata on the first event

Stream transformations and reductions, including `transform` on reactive
values and `asLxStream` on futures, inherit the source's sensitivity at
creation. Mark the source sensitive before creating derived wrappers.
Computed values are sensitive while they read a sensitive source, directly or
through other computed values. Set `isSensitive = false` on a derived value that
is safe to show, such as `isSignedIn`.
Use `.lxVar()` to create a scalar or `.lxVarNullable()` when you also
need to assign `null`. Both accept `name` and `isSensitive`. The defaults
are unnamed and visible. Labels stay visible even when values are masked.
Collections, streams, futures and computed values accept these options
through their constructors.

```dart
final count = 0.lxVar(name: 'count');
final token = 'initial'.lxVarNullable(name: 'token', isSensitive: true);
token.value = null;
final balance = LxStream<int>.defer(
  watchBalance,
  initial: 0,
  name: 'balance',
  isSensitive: true,
);
```

Constructor metadata precedes synchronous initialization observers.
`.named()` and `.sensitive()` still update metadata, but cannot undo an
observation made during construction. Sensitivity controls serialization.
Application code and local observers still have access to the underlying object.
