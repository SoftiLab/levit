# levit_dart

[![Pub Version](https://img.shields.io/pub/v/levit_dart)](https://pub.dev/packages/levit_dart)
[![Platforms](https://img.shields.io/badge/platforms-dart-blue)](https://pub.dev/packages/levit_dart)
[![License: MIT](https://img.shields.io/badge/license-MIT-purple.svg)](https://opensource.org/licenses/MIT)
[![codecov](https://codecov.io/gh/softilab/levit/graph/badge.svg?token=O8WLU54V7O&flags=levit_dart)](https://codecov.io/gh/softilab/levit)

`levit_dart` is the pure-Dart structured concurrency, keyed-query, loop, and timer utility layer built on top of `levit_dart_core`.

For application code, prefer the single-import kits [`levit`](https://pub.dev/packages/levit) (pure Dart) or [`levit_flutter`](https://pub.dev/packages/levit_flutter) (Flutter), which re-export everything here.

---

## Entry Points

| Entry point | Provides |
| :-- | :-- |
| `package:levit_dart/levit_dart.dart` | Core runtime plus `LevitTasksMixin`, `LevitRetryPolicy`, and task outcome/cancellation/exception types. |
| `package:levit_dart/utilities.dart` | Keyed queries (`lxAsyncMap`, `LxAsyncMap`, `LxAsyncMapEntry`), managed loops (`LevitLoopEngine`, `LevitLoopService`, `LevitLoopMixin`), and timers (`LevitTimeMixin`, `LevitCountdown`). |
| `package:levit_dart/tasks.dart` | Standalone `LevitTaskEngine`, `LevitTaskGroup`, isolate offload (`LevitIsolateTaskContext`), caching, `LevitTaskMiddleware`, `LevitTaskTelemetry`, and `LevitTaskTracker`. |
| `package:levit_dart/testing.dart` | Default barrel plus `LevitTestScope` for isolated overrides, async tracking, and awaited teardown. |

---

## Quick Start

```yaml
dependencies:
  levit_dart: ^0.5.0
```

```dart
import 'package:levit_dart/levit_dart.dart';

class SyncController extends LevitController with LevitTasksMixin {
  SyncController(this.writeChanges);
  final Future<void> Function() writeChanges;

  Future<void> sync() async {
    await runTask<void>(
      (task) async {
        task.reportProgress(0.25);
        await writeChanges();
        task.throwIfCancelled();
        task.reportProgress(1);
      },
      id: 'sync',
      conflictPolicy: LevitTaskPolicy.join,
      metadata: const LevitTaskMeta(
        category: 'sync',
        blocksUserInteraction: true,
      ),
    );
  }
}
```

---

## Structured Tasks & Conflict Policies

Use `LevitTasksMixin` to schedule work, retry failures, and cancel tasks. It records task history even before the first observer. The controller creates `tasks`, `isBusy`, `totalProgress`, and `hasBlockingTasks` on first read. Reading them from another scope leaves ownership with the controller. Submitting work from an async computed value does not subscribe it to task history.

The mixin owns a `LevitTaskEngine` with 8 concurrent slots, 256 pending queue entries, and 4:2:1 high/normal/low priority fairness by default. It drains active runners during `onBeforeClose` before releasing other owned resources.

### Conflict Policies

When submissions share a logical `id` inside the same group:

| Policy | Shorthand helper | Behavior |
| :-- | :-- | :-- |
| `reject` *(default)* | `runTask(..., id: id)` | Fails the new call with `LevitTaskConflictException`. |
| `join` | `runJoin(id, task)` | Shares the result of the latest outstanding execution. |
| `drop` | `runDrop(id, task)` | Ignores the new call with `LevitTaskDroppedException`. |
| `restart` | `runLatest(id, task)` / `runLatestOrNull(id, task)` | Cooperatively cancels outstanding work and immediately gives the replacement the visible status (`runLatestOrNull` returns `null` when superseded/cancelled). |
| `enqueue` | `runQueued(id, task)` | Runs every submission in FIFO order. |
| `coalesceLatest` | `runCoalesceLatest(id, task)` | Finishes the current run, then runs once more with the latest submission. |

### Structured Task Groups (`taskGroup.runGroup`)

Coordinate child tasks from a group body (submitting another leaf from inside a running leaf on the same engine throws `StateError`; task callbacks, listeners, and workers may still submit follow-up work). Child groups default to `LevitTaskGroupPolicy.cancelOnError` and await every descendant's `finally` block:

```dart
await taskGroup.runGroup((group) async {
  final uploads = files
      .map(
        (file) => group.schedule(
          (task) async {
            task.throwIfCancelled();
            return repository.upload(file, cancelled: task.cancelled);
          },
        ),
      )
      .toList();
  await Future.wait(uploads);
}, name: 'project-sync');
```

**Core scheduling & safety guarantees:**
- **Deadlines & retries:** Deadlines are absolute `DateTime` values (including queue wait) inherited by descendants. `LevitRetryPolicy` requires an explicit `shouldRetry(error, stack)` predicate with capped exponential backoff and jitter; cancellation and deadline errors are never retried.
- **Cancelled work** keeps its slot until it exits by default. Set `maxConcurrentTasks` to one for serialized runners. For independent searches, opt into overlap with `taskEngine.cancellationGrace = const Duration(seconds: 1)`. Each cancelled runner gets its own grace period while work waits for a slot. It still counts in `runningCount` and must drain at shutdown.
- **Unhandled failures:** Unobserved `runTask` / `schedule` failures without `onError` or `onTaskError` reach the current `Zone` (cancelled, superseded, and dropped outcomes stay quiet). `submit(...)` hands errors to its execution handle. Listening to a joined handle's `result` or `outcome` observes the shared failure for every caller.
- **Awaited teardown:** `await taskEngine.dispose()` stops admission, signals cancellation, and drains running bodies and `finally` blocks (an owning scope caps each teardown step at `scope.drainTimeout`, 30 seconds by default).

### Native Isolate Offloading (`ctx.offload`)

Offload CPU-heavy steps inside a running task to a top-level or static worker while keeping its concurrency slot, cooperative cancellation, and sub-range progress mapping (`progressStart` / `progressEnd`):

```dart
import 'package:levit_dart/levit_dart.dart';
import 'package:levit_dart/tasks.dart';

Future<List<int>> _compress(List<int> bytes, LevitIsolateTaskContext ctx) async {
  ctx.throwIfCancelled();
  ctx.reportProgress(0.5);
  return compressBytes(bytes);
}

// Inside a task body:
final compressed = await ctx.offload(
  _compress,
  rawBytes,
  progressStart: 0.2,
  progressEnd: 0.8,
);
```

Standalone shorthands `scheduleIsolate`, `submitIsolate`, and `runIsolateTask` wrap a single `ctx.offload` step. The isolate ends as soon as the worker returns, and `isolateStarted` / `isolateFinished` events report worker lifecycle to DevTools and `levit_mcp`.

---

## Keyed Async Queries (`LxAsyncMap`)

Use `lxAsyncMap<K, T>` (from `utilities.dart`) for keyed, task-backed caching with automatic deduplication, stale-while-revalidate, and bounded eviction (default 30s freshness, 30s inactive grace, up to 128 unused entries):

```dart
import 'package:levit_dart/utilities.dart';

late final results = lxAsyncMap<String, List<Item>>(
  (search, task) => repository.search(search, cancelled: task.cancelled),
);

final handle = results.entry('flutter');      // Stable observation handle
final items = await results.fetch('flutter'); // Reuse fresh cache or join
await results.refresh('flutter');             // Force reload
```

- Pass `metadata: const LevitTaskMeta(sensitive: true)` (from `tasks.dart`) for private reads so task IDs are tokenized and results/errors are redacted from the first event (keep private data out of `name`, `debugKey`, and `debugName`).
- For ordered collections, store item IDs in an `LxList<ID>` (or selection in an `LxSet<ID>` using `assignOne` for single selection) and observe `entities.entry(order[index])`.

---

## Managed Loops (`LevitLoopMixin`)

Use `LevitLoopMixin` / `LevitLoopEngine` for periodic or isolate-backed background loops tied to controller lifetimes:

- Always await `stopService`, `stopAllServices`, and `LevitLoopEngine.dispose` so the active iteration and its `finally` block finish cleanly.
- Await `stopService(id)` before registering a replacement with the same ID.
- Bulk `resumeAllServices` preserves services individually paused with `pauseService`.

---

## Elapsed-Time Countdowns

`LevitTimeMixin.startCountdown` creates a controller-owned countdown backed by a monotonic `Stopwatch`:

```dart
import 'package:levit_dart/levit_dart.dart';
import 'package:levit_dart/utilities.dart';

class CountdownController extends LevitController with LevitTimeMixin {
  late final countdown = startCountdown(
    duration: const Duration(seconds: 5),
    interval: const Duration(milliseconds: 100),
    onTick: (remaining) => print(remaining),
    onFinish: () => print('Finished'),
  );

  void restart() {
    countdown.stop();
    countdown.start();
  }
}
```

Delayed ticks catch up without replaying missed callbacks, `onFinish` runs once at `Duration.zero`, and closing the controller stops pending callbacks immediately. Callbacks are synchronous; launch async work via `LevitTasksMixin`.

---

## Task Telemetry & Privacy

Bridge task transitions into `levit_monitor` once at debug bootstrap (keeping domain code decoupled from `levit_monitor`):

```dart
import 'package:levit_dart/tasks.dart';
import 'package:levit_monitor/levit_monitor.dart';

void attachTaskTelemetry() {
  LevitTaskTelemetry.attach(emit: LevitMonitor.emitCustomEvent);
}
```

- The reactive `tasks` map on `LevitTasksMixin` is sensitive by default.
- Mark private submissions with `LevitTaskMeta(sensitive: true)`: `LevitTaskTelemetry` replaces logical task IDs and owner paths with domain-separated HMAC-SHA256 tokens using a per-attachment secret. Reattach the bridge when the active user session changes to rotate tokens.
- Use `LevitTaskTracker` under a long-lived owner for app-wide busy/blocking state (retains active runs plus up to `maxHistory: 100` completed summaries).
