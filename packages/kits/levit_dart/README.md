# levit_dart

[![Pub Version](https://img.shields.io/pub/v/levit_dart)](https://pub.dev/packages/levit_dart)
[![Platforms](https://img.shields.io/badge/platforms-dart-blue)](https://pub.dev/packages/levit_dart)
[![License: MIT](https://img.shields.io/badge/license-MIT-purple.svg)](https://opensource.org/licenses/MIT)
[![codecov](https://codecov.io/gh/softilab/levit/graph/badge.svg?token=O8WLU54V7O&flags=levit_dart)](https://codecov.io/gh/softilab/levit)

## Purpose & Scope

`levit_dart` adds controller-owned work to `levit_dart_core`. Choose the entry points your feature uses.

| Entry point | Provides |
| :-- | :-- |
| `package:levit_dart/levit_dart.dart` | Scopes, controllers, stores, reactive state, `LevitTasksMixin`, `LevitReactiveTasksMixin`, `LevitRetryPolicy`, and task outcome/cancellation/exception types (`LevitTaskResult`, `LevitTaskCancellationKind`, `LevitTaskCancelledException`, `LevitTaskConflictException`, `LevitTaskDroppedException`, `LevitTaskSupersededException`, `LevitTaskQueueFullException`). |
| `package:levit_dart/utilities.dart` | Keyed queries (`lxAsyncMap`, `LevitAsyncMap`, `LevitAsyncMapEntry`), managed loops (`LevitLoopEngine`, `LevitLoopService`, `LevitLoopMixin`), and timers (`LevitTimeMixin`, `LevitCountdown`). |
| `package:levit_dart/tasks.dart` | Standalone `LevitTaskEngine`, groups, isolates, caching, middleware, telemetry, and history (`LevitTaskTracker`, `LevitTaskExecutionSummary`). |
| `package:levit_dart/levit_testing.dart` | Default kit plus `LevitTestScope` for isolated overrides, async tracking, and awaited teardown. |

Keep selected IDs in a controller-owned `LxSet`. Use `addAll` for multi-selection or `assignOne` for single selection. Pass `ctx.reportProgress` to external work so its callbacks stay bound to the originating execution. Read the execution label from `event.metadata.debugName`.

Use this package directly when you want the pure Dart utility layer. For the
recommended app-level single import, use [`levit`](https://pub.dev/packages/levit)
(pure Dart) or [`levit_flutter`](https://pub.dev/packages/levit_flutter) (Flutter).

## Getting Started

```yaml
dependencies:
  levit_dart: ^0.4.0
```

```dart
import 'package:levit_dart/levit_dart.dart';

class SyncController extends LevitController with LevitReactiveTasksMixin {
  Future<void> sync() async {
    await runTask(
      (task) async {
        task.reportProgress(0.25);
        // perform sync work
        task.throwIfCancelled();
      },
      id: 'sync',
      metadata: const LevitTaskMetadata(
        category: 'sync',
        blocksUserInteraction: true,
      ),
    );
  }
}
```

## Choosing a Task Mixin

| Mixin | Use when | Primary API |
| :-- | :-- | :-- |
| `LevitTasksMixin` | You need scheduling, retries, caching, or cancellation without UI-facing reactive task state. | `taskEngine.schedule(...)`, `taskGroup.runGroup(...)` |
| `LevitReactiveTasksMixin` | You want reactive task details, busy state, and progress observable by UI or runtime code. | `runTask(...)`, `tasks`, `isBusy`, `totalProgress`, `hasBlockingTasks` |

Both mixins own one `LevitTaskEngine` and drain active runners during
`onBeforeClose` before other owned resources are released.

## Named Work & Conflict Policies

Use a stable logical `id` whenever callers can overlap within the same group,
either via `conflictPolicy:` or the shorthand helpers on `LevitTasksMixin` and
`LevitReactiveTasksMixin`:

| Policy | Shorthand helper | Behavior |
| :-- | :-- | :-- |
| `reject` | `runTask(..., id: id)` | Default. Fail the new submission with `LevitTaskConflictException`. |
| `join` | `runJoin(id, task)` | Share the result of the latest outstanding execution. |
| `drop` | `runDrop(id, task)` | Complete with `LevitTaskDroppedException` without running the submission. |
| `restart` | `runLatest(id, task)` / `runLatestOrNull(id, task)` | Cooperatively cancel outstanding work and admit the replacement (`runLatestOrNull` returns `null` when superseded/cancelled). |
| `enqueue` | `runQueued(id, task)` | Preserve every submission in FIFO order for that logical ID. |
| `coalesceLatest` | `runCoalesceLatest(id, task)` | Keep one trailing execution and replace its work with the latest submission. |

```dart
final execution = controller.taskEngine.submit(
  (context) async {
    final result = await repository.sync(
      onProgress: context.reportProgress,
    );
    context.throwIfCancelled();
    return result;
  },
  id: 'sync-drain',
  conflictPolicy: LevitTaskConflictPolicy.join,
  metadata: const LevitTaskMetadata(
    debugName: 'sync drain',
    category: 'sync',
  ),
);

execution.cancel();
await execution.result;
```

`scheduleIsolate`, `submitIsolate`, and `runIsolateTask` each schedule an ordinary
task whose callback delegates to `ctx.offload(worker, input)`. Their usual result,
handle, cancellation, cache, and conflict policies apply.

Inside a running native task, use `await ctx.offload(render, input)` to run one
CPU-bound step in its existing worker slot. The isolate receives the same task
ID, execution ID, attempt, and cooperative cancellation. The engine waits for
isolate exit before admitting the next task or retrying. The isolate ends when
the worker returns, even if it left a timer or port open. Import `tasks.dart`
to name `LevitIsolateTaskContext` in the top-level or static worker signature.
For a multi-stage job, pass `progressStart` and `progressEnd` to map the
worker's 0–1 progress into its share of the parent task. For example, a resize
between reading and saving can use `progressStart: 1 / 3, progressEnd: 2 / 3`.
`isolateStarted` marks the worker handshake. `isolateFinished` records the step's
outcome and, when the worker started, its observed lifetime. Correlate the
one-based `isolateStep` with `executionId` and `attempt`. A cache hit has no isolate events.
Await successive offloads in order. Web callers should select a browser implementation.

## Structured Workflows

Coordinate work from a group body. Submitting another leaf from the body of a
running leaf on the same engine throws `StateError` synchronously, even with
spare slots. Task callbacks such as `onSuccess`, and listeners or workers that
react to a write inside the leaf, can submit follow-up work, also after an
`await`. Each queued task runs in its submission zone. A coalesced task uses
the latest submission's zone. Tree listener errors cannot block completion.

History eviction and `clearCompleted()` leave live work in sibling groups
alone. Busy checks include concurrent executions sharing an ID. Explicit
`clearTask(id)` still cancels matching work. Overlapping cache writes to the
same provider object and key are reconciled within one isolate. Persistence
remains best effort and shared backends need their own concurrency controls.
Both task mixins expose a supervisor-root `taskGroup`. Start coordinated
workflows with `taskGroup.runGroup((group) async { ... })`; child workflow
groups default to `cancelOnError` and await every descendant's `finally` block:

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

Key scheduling and lifecycle guarantees:

- **Slots & backpressure:** Group bodies coordinate without consuming worker
  slots; only leaf tasks occupy slots (controller mixins default to `8` slots;
  pending submissions default to `maxPending: 256` with 4:2:1 high/normal/low
  fairness).
- **Deadlines & retries:** Deadlines are absolute `DateTime` values that include
  queue time and inherit the earliest limit. `LevitRetryPolicy` requires a
  `shouldRetry(error, stack)` classifier with bounded exponential backoff +
  jitter; cancellation and deadline errors are never retried.
- **Outcomes & shutdown:** `LevitTaskExecution.outcome` distinguishes success
  (including nullable `null`), failure, cancellation, dropping, and supersession.
  `await taskEngine.dispose()` closes admission, signals cancellation, and waits
  for running bodies and `finally` cleanup without a limit of its own. An owning
  scope gives up after its `drainTimeout` (30 seconds by default).
- **Work that ignores cancellation:** Cancelled or superseded work keeps running
  until it stops by itself. If other work waits for a slot, it gives up its own
  after `cancellationGrace` (1 second by default) and the two can overlap. Pass
  `null` to `LevitTaskEngine` when that must never happen.
- **Unhandled failures:** `runTask(...)` and `schedule(...)` report a failure to
  the current `Zone` if nobody listens to the returned future and there is no
  `onError` or `onTaskError`. Cancelled, superseded and dropped work is never
  reported. A handle from `submit(...)` leaves the failure to its `result` and
  `outcome`.
- **Aggregate tracking & telemetry:** Attach `LevitTaskTracker` under a
  long-lived owner for app-wide busy/blocking state, observe live groups via
  `taskEngine.taskTree`, or subscribe to `LevitTaskMiddleware` in your
  composition layer to bridge events to `LevitMonitor.emitCustomEvent` without
  coupling domain code to `levit_monitor`.
  The tracker keeps active executions plus `maxHistory` completed summaries
  (100 by default). When over the limit, it evicts completed executions in
  their original insertion order. Its default backing map indexes completed
  executions and keeps a count for `hasBlockingTasks`. Replacing
  `executions.value` with your own map falls back to scanning that map.

### Inspecting task transitions

At bootstrap, after attaching your monitor, install the task bridge once per
isolate. Import the task entry point from your kit and the monitor from
`package:levit_monitor/levit_monitor.dart`.

```dart
LevitTaskTelemetry.attach(emit: LevitMonitor.emitCustomEvent);
```

Every engine, including engines created later, sends `levit.tasks/transition`.
Group events by `executionId` to follow queueing, attempts, retries, progress
and outcome. The retry-scheduled event carries the upcoming attempt number.
Events carry timing and owner/group metadata and omit arguments and results.
Use `LevitTaskTelemetry.detach()` to stop forwarding. Existing group tree
publishers can continue sending `levit.tasks/tree`.

## Queries

For `lxAsyncComputed`, set `emitWaitingOnRecompute: true` to enter
`LxWaiting` on refresh while retaining the previous value. First activation
always enters `LxWaiting`. Replace `showWaiting` before 0.5.0. See the
[0.4.0 upgrade guide](https://github.com/softilab/levit/blob/main/docs/using/UPGRADING.md#upgrading-to-levit-040)
if you override this helper.

Use `lxAsyncMap<K, T>` (which owns a `LevitAsyncMap<K, T>` and automatically
shares `taskEngine` on `LevitTasksMixin` and `LevitReactiveTasksMixin`
controllers) for keyed, task-backed loading with freshness and bounded
retention:

```dart
import 'package:levit_dart/utilities.dart';

late final results = lxAsyncMap<String, List<Item>>(
  (search, task) => repository.search(search, cancelled: task.cancelled),
);
final view = results.entry('flutter');        // Stable observation handle.
final status = results['flutter'];            // First read starts a load.
final items = await results.fetch('flutter'); // Reuse fresh data or join.
await results.refresh('flutter');             // Force reload and await result.
```

- Waiting and error statuses retain previous data (`status.hasLastValue`);
  `peek` reads without starting a load.
- For private reads, pass `metadata: const LevitTaskMetadata(sensitive: true)`
  from `package:levit_dart/tasks.dart`. This masks task and owner identifiers
  and redacts results, retained values and errors in reactive monitoring.
  Labels stay visible. Keep private data out of `name`, `debugKey` and `debugName`.
- Freshness and inactive grace each default to 30 seconds (up to 128 inactive
  entries); active observers and in-flight `fetch`/`refresh` calls pin entries
  against eviction.
- For ordered entities, combine an `LxList<ID>` for order with a
  `LevitAsyncMap<ID, T>` for data and observe `entities.entry(order[index])`.
- See [examples/async_catalog](https://github.com/softilab/levit/tree/main/examples/async_catalog)
  for pagination, retained-data UI, and optimistic updates with rollback.

## Loop Completion

Use `LevitLoopMixin` / `LevitLoopEngine` for managed periodic or continuous
workloads:

- Always await `stopService`, `stopAllServices`, and `LevitLoopEngine.dispose`:
  active iterations (including `finally` blocks) and isolate ports finish
  gracefully before stop completes.
- Await `stopService(id)` before registering a replacement for the same ID.
- Bulk resume preserves services explicitly paused with `pauseService`.

## Elapsed-Time Countdowns

`LevitTimeMixin.startCountdown` creates a controller-owned countdown backed by
a monotonic `Stopwatch`:

```dart
final countdown = startCountdown(
  duration: const Duration(seconds: 5),
  interval: const Duration(milliseconds: 100),
  onTick: (remaining) => print(remaining),
  onFinish: () => print('Finished'),
);
countdown.pause();  // Freeze exact remaining time, including partial ticks.
countdown.resume(); // Continue, excluding paused duration.
countdown.stop();   // Reset to full duration without calling onFinish.
countdown.start();  // Start a fresh run.
```

- Delayed ticks catch up rather than replaying missed callbacks, and the
  deadline tick always publishes `Duration.zero` and calls `onFinish` once.
- A countdown created with `startCountdown` stops as soon as its controller
  starts closing, without calling `onTick` or `onFinish`.
- Callbacks are synchronous; use the task engine for async work. Pass a custom
  `Stopwatch` to standalone `LevitCountdown` for deterministic tests, and own
  or await `dispose()` on standalone instances.

## Design Principles

- **Controller-first ownership:** tasks, queries, loops, and timers drain cleanly on controller close.
- **Explicit concurrency semantics:** conflict policies, deadlines, retries, and cancellation are opt-in and visible.
- **Pure Dart portability:** zero Flutter dependency.

## Sensitive task diagnostics

The reactive `tasks` map is sensitive from creation because keys can contain
private IDs. Task event telemetry has its own sensitivity setting.
Mark every submission that uses a private key with
`LevitTaskMetadata(sensitive: true)`. Before invoking the emitter,
`LevitTaskTelemetry` replaces the logical task ID and owner path with
domain-separated HMAC-SHA256 tokens. A random secret lasts for one bridge
attachment. Reconnect keeps the tokens stable. Detach and reattach the bridge
when a user or monitoring session changes. No key lookup table is retained.

Transitions expose engine-generated execution and group IDs, phase, attempt,
timings, progress, isolate activity and outcome enums. Caller-provided
correlation IDs are tokenized. The `taskSensitive` attribute signals that the
bridge sanitized identifiers. Preserve it in custom emitters. The monitor
reports `isSensitive` on these transitions while keeping correlation fields
readable. Explicit custom-event `sensitive: true` still masks all attributes.

Scheduling keys and local middleware, tracker, exception and engine data remain
available to application code. Protect separate logs, group labels, telemetry
adapters and submissions that reuse the same key independently.
