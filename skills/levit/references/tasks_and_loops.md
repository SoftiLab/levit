# Structured Tasks, Async Maps & Loops (Levit 0.4.0)

## Choosing an entry point

The default kit barrel (`package:levit_flutter/levit_flutter.dart` or `package:levit/levit.dart`) exposes everyday task types:
- `LevitTasksMixin` & `LevitReactiveTasksMixin`
- `LevitTaskConflictPolicy` (`reject`, `join`, `drop`, `restart`, `enqueue`, `coalesceLatest`)
- `LevitTaskContext`, `LevitRetryPolicy`, `LevitTaskPriority`

Use the kit’s `utilities.dart` for `LevitAsyncMap`, managed loops, and timers. Tests using these helpers import both `levit_testing.dart` and `utilities.dart`.

Import the opt-in barrel for advanced orchestration (engine internals, task groups, outcomes, caching, middleware, trackers):

```dart
import 'package:levit_flutter/tasks.dart'; // or package:levit/tasks.dart
```

## Controller Task Execution

Submit sibling tasks from a group body. Nested submissions from the body of a
running leaf on the same engine throw `StateError`. Task callbacks, listeners
and workers can submit follow-up work. A failed `runTask` / `schedule` whose
future nobody listens to reaches the current `Zone` unless `onError` or
`onTaskError` handles it. Queued work keeps the submitter's
zone. Pruning task history leaves active tasks in other groups running.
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

### 0.2.0 Task Contracts

- **Task outcomes.** Handle `LevitTaskDroppedException` when a duplicate `runDrop` call is expected. `runLatestOrNull` maps cancellation and supersession to `null`, which is unambiguous for a non-nullable result.
- **Search and refresh.** Use one task ID for requests that update the same results. Invalidate the revision before debouncing, forward cancellation to the transport and check `task.throwIfCancelled()` after I/O. Publish only if the revision still matches and the owner is open. See the [catalog sync example](../../../packages/kits/levit_flutter/example/lib/catalog_sync.dart) for the full sequence, and the [append feed example](../../../examples/async_catalog/lib/feed.dart) for load-more pagination.
- **Retries:** Configure retries explicitly via `LevitRetryPolicy` with an application error classifier and capped delays; cancellation/deadline exceptions bypass retry.
- **Concurrency & limits:** Controller mixins default to `maxConcurrentTasks = 8` and pending capacity `256`.
- **Work that ignores cancellation:** Cancelled or superseded work that keeps running gives up its slot after `taskEngine.cancellationGrace` (1 second) when other work waits, and may overlap it. Forward cancellation to the transport and set request timeouts. Use `null` when overlap must never happen.
- **Workflow groups:** Use `controller.taskGroup.runGroup(...)` for coordinated child tasks (cancels siblings on error by default). Group deadlines include queue time.
- **Isolates:** Use `scheduleIsolate`, `submitIsolate`, or `runIsolateTask` as one-step `ctx.offload` shorthands. Observe `isolateStarted` and `isolateFinished` on the parent execution. Cancellation reaches the worker and cleanup waits for exit. Inside a running native task, await `ctx.offload(worker, input)` to keep its slot, identity, and cancellation.
- **Disposal:** Task mixins drain active runners in `onBeforeClose()` before owned resources close. Always delegate `await super.onBeforeClose()`.

## Keyed Async Loading (`LevitAsyncMap`)

```dart
import 'package:levit_flutter/levit_flutter.dart';
import 'package:levit_flutter/tasks.dart';
import 'package:levit_flutter/utilities.dart';

class CatalogController extends LevitController with LevitTasksMixin {
  // Automatically owns the map and shares taskEngine on task-mixin controllers.
  late final items = lxAsyncMap<String, Product>(
    (id, ctx) => api.fetchProduct(id),
  );

  // For private reads, mark every load sensitive so task telemetry uses
  // opaque identifiers and monitoring redacts results and errors.
  // Keep private keys out of debugKey and metadata.debugName.
  late final grades = lxAsyncMap<String, Grades>(
    (id, ctx) => api.fetchGrades(id),
    metadata: const LevitTaskMetadata(sensitive: true),
  );

  Future<Product> ensureLoaded(String id) => items.fetch(id);
  Future<void> reload(String id) => items.refresh(id);
}

// In Flutter widget:
LStatusBuilder<Product>(
  controller.items.entry(productId),
  onWaiting: (status) => const CircularProgressIndicator(),
  onError: (status) => Text('${status.error}'),
  onSuccess: (product) => Text(product.title),
)
```

## Managed Loops (`LevitLoopMixin`)

Use `LevitLoopMixin` for periodic/background loops tied to controller lifetime. To replace an existing loop ID, always `await stopService(id)` before re-registering.
