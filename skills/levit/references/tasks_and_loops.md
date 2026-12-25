# Structured Tasks, Async Maps & Loops

## Choosing an Entry Point

- **Default kit (`levit_flutter.dart` / `levit.dart`):** `LevitTasksMixin`, `LevitReactiveTasksMixin`, `LevitTaskConflictPolicy`, `LevitTaskContext`, `LevitRetryPolicy`, `LevitTaskPriority`, and task outcome/exception types.
- **`utilities.dart`:** `LevitAsyncMap` / `lxAsyncMap`, `LevitLoopMixin` / `LevitLoopEngine` (plus `LevitLoopLifecycleMixin` in Flutter), `LevitTimeMixin` / `LevitCountdown`.
- **`tasks.dart`:** Standalone `LevitTaskEngine`, `LevitTaskGroup`, `LevitIsolateTaskContext`, caching, `LevitTaskMiddleware`, `LevitTaskTelemetry`, and `LevitTaskTracker`.

## Controller Task Execution

```dart
class SaveController extends LevitController with LevitReactiveTasksMixin {
  Future<void> saveDocument(Document doc) async {
    await runTask<void>(
      (ctx) async {
        ctx.throwIfCancelled();
        await api.save(doc, onProgress: ctx.reportProgress);
      },
      id: 'save',
      conflictPolicy: LevitTaskConflictPolicy.coalesceLatest,
      retryPolicy: LevitRetryPolicy(
        maxRetries: 2,
        shouldRetry: (error, _) => error is NetworkException,
      ),
    );
  }
}
```

### Scheduling & Lifecycle Contracts

- **Coordinate from groups, not leaves:** Submitting another leaf on the same engine from inside a running leaf throws `StateError`. Coordinate siblings inside `taskGroup.runGroup(...)` (defaults to `cancelOnError` and inherits earliest absolute deadline). Task callbacks, reactive listeners, and workers may still submit follow-up work.
- **Conflict policies:** `reject` (default), `join` (`runJoin`), `drop` (`runDrop` — catch `LevitTaskDroppedException`), `restart` (`runLatest` / `runLatestOrNull`), `enqueue` (`runQueued`), `coalesceLatest` (`runCoalesceLatest`).
- **Search & refresh:** Share one task ID across search and refresh, advance a revision counter before debouncing, pass `task.cancelled` to the transport, call `task.throwIfCancelled()` after I/O, and publish only while the revision matches and `!isClosed`. See [catalog_sync.dart](../../../packages/kits/levit_flutter/example/lib/catalog_sync.dart) and [examples/async_catalog/lib/feed.dart](../../../examples/async_catalog/lib/feed.dart).
- **Concurrency & grace:** Controller mixins default to `maxConcurrentTasks = 8` and `maxPending = 256`. Cancelled work that ignores cancellation releases its worker slot after `cancellationGrace` (1s default; set `null` to forbid overlap).
- **Unhandled failures:** Unobserved `runTask` / `schedule` failures without `onError` or `onTaskError` reach the current `Zone` (cancelled, superseded, and dropped outcomes stay quiet).
- **Isolate offloading:** Inside a native task, use `await ctx.offload(worker, input, progressStart: ..., progressEnd: ...)` to keep the task's slot, identity, and cancellation (`scheduleIsolate` / `submitIsolate` / `runIsolateTask` are one-step shorthands).
- **Teardown:** Task mixins drain active runners in `onBeforeClose()` before other owned resources close — always `await super.onBeforeClose()`.

## Keyed Async Loading (`LevitAsyncMap`)

```dart
import 'package:levit_flutter/levit_flutter.dart';
import 'package:levit_flutter/tasks.dart';
import 'package:levit_flutter/utilities.dart';

class CatalogController extends LevitController with LevitTasksMixin {
  late final items = lxAsyncMap<String, Product>(
    (id, ctx) => api.fetchProduct(id, cancelled: ctx.cancelled),
  );

  // Mark private loads sensitive so telemetry tokenizes IDs and redacts data.
  late final grades = lxAsyncMap<String, Grades>(
    (id, ctx) => api.fetchGrades(id, cancelled: ctx.cancelled),
    metadata: const LevitTaskMetadata(sensitive: true),
  );

  Future<Product> ensureLoaded(String id) => items.fetch(id);
  Future<void> reload(String id) => items.refresh(id);
}

// In Flutter:
LStatusBuilder<Product>(
  controller.items.entry(productId),
  onWaiting: (status) => const CircularProgressIndicator(),
  onError: (status) => Text('${status.error}'),
  onSuccess: (product) => Text(product.title),
)
```

## Managed Loops & Timers

- Use `LevitLoopMixin` (and `LevitLoopLifecycleMixin` in Flutter) for periodic background loops; always `await stopService(id)` before replacing an existing loop ID.
- Use `LevitTimeMixin` for `debounce`, `throttle`, and `startCountdown`; pending callbacks stop automatically as soon as the controller starts closing.
