# Advanced Levit Recipes

New to Levit? Start with [Getting Started](ONBOARDING.md) first.

Pick the recipe for the problem you're solving—you don't need to read this guide
top to bottom. Every recipe uses the standard kit import
(`package:levit/levit.dart` or `package:levit_flutter/levit_flutter.dart`), plus
`tasks.dart` for advanced task types or `utilities.dart` for keyed queries, loops, and timers.

---

## Lifecycle guarantees

Cancellation requests a stop. A runner may still be using its resources until
it returns. Choose the wait policy at the boundary that owns the work.

| Boundary | Default | When to change it |
| --- | --- | --- |
| Task engine | `cancellationGrace: null` keeps cancelled runners in their slots until exit. | For independent searches, set `taskEngine.cancellationGrace = const Duration(seconds: 1)`. The clock starts when all slots are full and work waits. After that, cancelled runners can overlap new work and still count toward drain. |
| Widget scope | `replacementTimeout: null` waits for the previous scope to finish initialization and teardown. | Pass a stable `LScopeController(replacementTimeout: const Duration(seconds: 5))` as `lifecycle` to allow overlap. Both phases share the limit. Timeout reports to `FlutterError` and cleanup continues. |
| Cleanup step | `scope.drainTimeout` inherits its parent's limit, initially 30 seconds per step. | Set it to `null` to wait indefinitely. A finite timeout records a `TimeoutException` in `LevitDisposalException` and continues cleanup. It cannot stop abandoned code. |

For an exclusive writer, set `maxConcurrentTasks` to one, keep both overlap
options at `null`, and set `scope.drainTimeout = null` on the owning scope.
Multiple slots can run concurrently even with strict cancellation. If the
writer never returns, these settings can block shutdown. Make the underlying
operation cancellable and release locks in `finally`. A failed cleanup is
reported and replacement can proceed, so enforce exclusivity in the resource
itself if independent owners can access it.

## 1. Coordinated Async Workflows, Retries & Double-Taps

**Use when:** A user action triggers multi-step async work (such as saving a
record and uploading attachments) that must prevent duplicate runs, retry
transient network errors, and cancel cleanly if the screen closes.

Add `LevitTasksMixin` to schedule and cancel background work. The same mixin
creates reactive `tasks`, `isBusy`, `totalProgress`, and `hasBlockingTasks`
on first read.

```dart
import 'package:levit/levit.dart';

class UploadController extends LevitController with LevitTasksMixin {
  UploadController(this.repository);
  final UploadRepository repository;

  static final _retry = LevitRetryPolicy(
    maxRetries: 3,
    initialDelay: const Duration(milliseconds: 200),
    shouldRetry: (error, _) => error is TransientNetworkException,
  );

  Future<void> syncAll(List<Document> docs) async {
    // If any upload fails, sibling uploads are cancelled automatically and
    // every running upload's `finally` block finishes before runGroup returns.
    await taskGroup.runGroup((uploads) async {
      final futures = docs
          .map(
            (doc) => uploads.schedule(
              (task) => repository.upload(doc, cancelled: task.cancelled),
              id: doc.id,
              conflictPolicy: LevitTaskPolicy.restart,
              retryPolicy: _retry,
            ),
          )
          .toList();
      await Future.wait(futures);
    }, name: 'document-sync');
  }
}
```

### Handling overlapping calls (`conflictPolicy`)

When two calls submit the same `id` inside the same group, `conflictPolicy`
controls what happens. On `LevitTasksMixin`, you
can either pass `conflictPolicy:` to `runTask(...)` or use the keyed shorthand
helpers:

| Policy | Shorthand helper | What happens | Typical use |
| :-- | :-- | :-- | :-- |
| `reject` *(default)* | `runTask(..., id: id)` | Fails the new call with `LevitTaskConflictException`. | Exclusive operations that shouldn't overlap. |
| `join` | `runJoin(id, task)` | Shares the result of the already-running call. | Two widgets requesting the same refresh. |
| `restart` | `runLatest(id, task)` / `runLatestOrNull(id, task)` | Cancels the running call and starts the new one (`runLatestOrNull` returns `null` when cancelled/superseded). | Search-as-you-type or filter changes. |
| `coalesceLatest` | `runCoalesceLatest(id, task)` | Lets the current call finish, then runs once more with the latest arguments. | Auto-saving after rapid edits. |
| `enqueue` | `runQueued(id, task)` | Queues every submission in FIFO order. | Ordered writes or mutations. |
| `drop` | `runDrop(id, task)` | Ignores the new call with `LevitTaskDroppedException`. | Preventing double-tap form submits. |

**How it behaves:**
- **Cooperative cancellation:** Dart `Future`s cannot be forcefully killed from
  outside, so pass `task.cancelled` to your HTTP/IO client or call
  `task.throwIfCancelled()` between steps, and release handles in `finally`.
  When the controller closes, Levit cancels all active tasks and waits for them
  to finish before closing your repositories or other owned resources. Work that
  has not finished after 30 seconds is reported and left behind. Change that with
  `scope.drainTimeout`.
- **Work that ignores cancellation** keeps its slot until it exits by default.
  See [lifecycle guarantees](#lifecycle-guarantees) before opting into overlap.
- **No silent failures:** If a task fails, nobody listens to its future, and
  there is no `onError` or `onTaskError`, the error reaches the current `Zone`
  and your crash reporting. Cancelled and dropped calls stay quiet.
- **Concurrency & deadlines:** A parent group can safely wait on child tasks
  without deadlocking the worker pool—only individual scheduled tasks use
  concurrency slots (default `8` at a time, up to `256` queued). If you set a
  deadline on a parent group, every child task inherits it.
- **CPU-heavy work in native isolates (`ctx.offload`):** Inside any task,
  offload heavy work to a top-level or static function with
  `await ctx.offload(worker, input)`. It reuses the task's concurrency slot,
  respects cooperative cancellation, maps worker progress into a sub-range, and
  reports active isolate steps to DevTools and `levit_mcp`:

```dart
import 'dart:typed_data';
import 'package:levit/levit.dart';
import 'package:levit/tasks.dart'; // Exports LevitIsolateTaskContext

// Top-level or static isolate worker:
Future<Uint8List> _resizeImage(
  Uint8List bytes,
  LevitIsolateTaskContext ctx,
) async {
  ctx.throwIfCancelled();
  ctx.reportProgress(0.5);
  return encodeResizedJpeg(bytes);
}

// Inside a LevitTasksMixin controller:
Future<void> processPhoto(String id, Uint8List rawBytes) => runTask<void>(
  (ctx) async {
    ctx.reportProgress(0.1);
    final optimized = await ctx.offload(
      _resizeImage,
      rawBytes,
      progressStart: 0.1,
      progressEnd: 0.8,
    );
    ctx.throwIfCancelled();
    await repository.savePhoto(id, optimized);
    ctx.reportProgress(1);
  },
  id: 'photo-$id',
);
```

  *(For standalone isolate jobs outside a multi-step task, you can also import
  `tasks.dart` and use `scheduleIsolate`, `submitIsolate`, or `runIsolateTask`,
  which each wrap a single `ctx.offload` step.)*
- See [examples/task_board/lib/save_upload.dart](../../examples/task_board/lib/save_upload.dart)
  and [examples/field_desk/lib/photos/queue.dart](../../examples/field_desk/lib/photos/queue.dart)
  for complete working workflows.

### Returning to the same child during external I/O

A child ID identifies a child. A revision identifies one visit. In
[the session request example](../../examples/scope_playground/lib/session_requests.dart),
a controller survives A → B → A. It increments the revision before each
switch and uses the same `runLatestOrNull` key across children. A response
from visit 1 is stale on visit 3 even though both requested A.

Cancellation signals the running task. If its runner directly awaits an HTTP
future, the runner and its caller can remain pending until that future settles.
A wrapper that races cancellation or times out can finish earlier while the
underlying request continues. Scope shutdown drains tracked runners. It cannot
join detached continuations, abort arbitrary HTTP requests, or undo remote
writes. Connect cancellation to the transport when it supports abort.

The example checks `task.throwIfCancelled()` after the read and in the
transport exception handler. An ordinary exception escaping an already
cancelled runner can surface as a cleanup failure when the owner drains.
Keep this handler narrow and let genuine cleanup failures propagate.
The caller checks the captured revision and `!isClosed` before publishing
data or an error and again before clearing loading in `finally`. Guard any
side effects inside a detached continuation where they actually occur.
Invalidate the revision on logout too if the controller survives logout.

[The tests](../../examples/scope_playground/test/session_requests_test.dart)
hold the second A open while the first A succeeds or fails, then deliver B
after the new A. They also check that a current failure is visible.

### Debounced catalog search

Use [`lxAsyncComputed`](ONBOARDING.md#step-4-load-async-data-cleanly) when
results follow a single input. The [complete catalog controller](../../packages/kits/levit_flutter/example/lib/catalog_sync.dart)
also handles an initial load, a 300 ms typing delay, refresh events from a
subscription and transport cancellation. All reads share one task ID.

1. In `onInit`, create an `LxWorker` for the query, own the external sync
   subscription with `own(...)` and start the first refresh.
2. On each edit, advance the revision and cancel the running task **before**
   starting the debounce. A slow response can arrive during those 300 ms.
   If the user types A → B → A, the two visits to A have different revisions.
3. On refresh, cancel the typing timer and start a new revision immediately.
   Use `runLatestOrNull` for both paths. Pass `task.cancelled` to the transport
   and call `task.throwIfCancelled()` when handling an expected abort.
4. Check the revision and `!isClosed` before publishing results, errors or
   loading state. A listener can change the query synchronously when loading
   starts, so check again before submitting the request.

The [catalog tests](../../packages/kits/levit_flutter/test/catalog_request_order_test.dart)
exercise late responses, refresh during debounce and closing the screen while
the timer is pending.

---

## 2. Caching Queries, Refreshing Data, and Reconnecting Streams

In [Getting Started](ONBOARDING.md), `lxAsyncComputed` covered a single reactive
fetch. When your app needs more control over how async data is cached,
refreshed, or reconnected, pick the tool that matches your scenario:

| Scenario | Use | Why |
| :-- | :-- | :-- |
| Wrap one `Future` as loading/data/error | `lxFuture` / `LxFuture` | Simplest wrapper when inputs don't change (supports `restart(...)`). |
| Wrap or reconnect a live `Stream` / WebSocket | `lxStream` / `LxStream.defer` | Lazy subscription, keeps listeners connected across `restartDeferred(...)`, and supports `completionPolicy: retain`. |
| Auto-refetch whenever reactive state changes | `lxAsyncComputed` / `LxComputed.async` | Supports `latest` (ignore older runs), `exhaustLatest` (finish the current run, then run once more with the latest input), and `await computed.wait` for awaiting the next settled value. |
| Cache and refresh data per ID or search query | `lxAsyncMap` / `LxAsyncMap` | Keeps one cached entry per key, deduplicates concurrent fetches, and cleans up unused entries automatically. |

### Caching & refreshing by key (`LxAsyncMap`)

**Use when:** A screen fetches data by key (a search string, user ID, or filter)
and you want automatic caching, pull-to-refresh, and stale-while-revalidate UI.

You give `LxAsyncMap` a loader function once on your controller. After that:
- Watching `byQuery.entry(query)` in the UI automatically starts loading on
  first read and keeps the widget subscribed even across refreshes.
- Calling `await byQuery.fetch(query)` returns cached data if it is still fresh,
  or joins an already-running request for that key.
- Calling `await byQuery.refresh(query)` forces a fresh reload (great for
  pull-to-refresh) while keeping the previous list visible on screen.

```dart
import 'package:levit/levit.dart';
import 'package:levit/utilities.dart';

class ProductsController extends LevitController with LevitTasksMixin {
  ProductsController(this.repo);
  final ProductRepository repo;

  // Automatically uses taskEngine when mixed with LevitTasksMixin:
  late final byQuery = lxAsyncMap<String, List<Product>>(
    (query, task) => repo.search(query, cancelled: task.cancelled),
  );

  // Pull-to-refresh triggers a reload while keeping current items visible:
  Future<void> reload(String query) => byQuery.refresh(query);
}

// In Flutter — pass entry(query) directly to LWatch.status:
LWatch.status<List<Product>>(
  controller.byQuery.entry(query),
  onWaiting: (status) => status.hasLastValue
      ? ProductList(status.lastValue!) // Show previous results while refreshing
      : const CircularProgressIndicator(),
  onError: (status) => Text('Refresh failed: ${status.error}'),
  onSuccess: ProductList.new,
);
```

For private reads, pass `metadata: const LevitTaskMeta(sensitive: true)`
(from `tasks.dart`) to `lxAsyncMap`. Every load, refresh and retry is then
marked sensitive. Task telemetry uses opaque identifiers and reactive
monitoring redacts results, previous values and errors from the first event.
Labels stay visible, so keep private keys out of `name`, `debugKey` and `debugName`.

**How caching and memory cleanup work by default:**
- **Cache freshness (30s):** Calling `fetch(key)` within 30 seconds returns the
  cached value immediately without hitting the network again.
- **Automatic cleanup (30s / 128 entries):** Once no widget is watching a key,
  it stays in memory for 30 seconds in case the user navigates back, then gets
  evicted (up to 128 unused entries kept). Anything currently visible on screen
  or still loading is never evicted.
- **Nullable values:** Always check `status.hasLastValue` instead of
  `status.lastValue != null` if your loader can validly return `null`.

### Reconnecting a live stream without breaking listeners (`LxStream.defer`)

**Use when:** You have a live stream (like a WebSocket or chat feed) that needs
to disconnect and reconnect on demand—for example, after a network drop or auth
token refresh—without making every listening widget resubscribe.

Use `lxStream(...)` (which wraps `LxStream.defer` with `own`) with
`LxStreamCompletionPolicy.retain`, then call `restartDeferred(...)` whenever you
want to bind a fresh stream:

```dart
class FeedController extends LevitController {
  FeedController(this.socket);
  final SocketClient socket;

  late final feed = lxStream<Event>(
    () => socket.watchEvents(),
    completionPolicy: LxStreamCompletionPolicy.retain,
  );

  void reconnect() {
    feed.restartDeferred(() => socket.watchEvents());
  }
}
```

- **Lazy & owned:** `lxStream(...)` registers the stream with the controller so
  it closes when `FeedController` closes, and the underlying stream only
  subscribes while something is listening.
- **Why `completionPolicy: retain`?** By default, an `LxStream` closes when its
  source stream ends. Setting `retain` keeps its last value visible so you can
  call `restartDeferred(...)` later to start a fresh run.

---

## 3. Async Scope Setup, Session Switching & Route Lifetimes

**Use when:** Switching a logged-in user, workspace, or route parameter must
finish tearing down the old scope (and its connections/controllers) completely
before initializing the next one.

Attach a stable `LScopeController` to `LScope.async` (or `LScope`)
to render loading/error states, retry failed setup, and await cleanup in tests:

```dart
class SessionHost extends StatefulWidget {
  const SessionHost({super.key, required this.sessionId});
  final String sessionId;

  @override
  State<SessionHost> createState() => _SessionHostState();
}

class _SessionHostState extends State<SessionHost> {
  final lifecycle = LScopeController();

  @override
  Widget build(BuildContext context) {
    return LScope.async(
      lifecycle: lifecycle,
      args: [widget.sessionId], // Changing args closes the old scope before opening the new one
      configure: (scope) async {
        final conn = await SessionConnection.open(widget.sessionId);
        scope.put(() => conn);
      },
      loading: (_) => const Center(child: CircularProgressIndicator()),
      error: (_, error) => TextButton(
        onPressed: lifecycle.retry,
        child: Text('Retry ($error)'),
      ),
      child: const SessionBody(),
    );
  }
}
```

**How it behaves:**
- **Fast switches skip stale work:** If `sessionId` changes `A → B → C` while
  `A` is still shutting down, Levit finishes closing `A`, skips `B`, and opens
  `C` directly—stale work from `A` can never accidentally close `C`.
- **Replacement waits by default.** A cleanup failure is reported through
  `FlutterError` and the next session opens. A finite `replacementTimeout`
  allows the new session to open while the previous one is still closing.
  A timeout reports the delay and leaves cleanup running.
- **Failed setup is reported:** `configure` errors render `error:` and also reach
  `FlutterError.onError`.
- **Route-tied lifetimes (`LRouteScope` / `LRouteScope.async`):** Use these
  instead of `LScope` when a `Navigator` route owns the state and you want to
  react when another screen covers or uncovers this route via
  `LRouteScope.visibilityOf(context)` (for example, pausing video playback or
  refreshing data on return).
- See [examples/scope_playground/lib/session_replacement.dart](../../examples/scope_playground/lib/session_replacement.dart).

### GoRouter deep links through sign-in

In [the academic period example](../../examples/route_scopes/lib/academic_deep_link.dart),
the app scope owns the session and one `lxValueListenable(signedIn)`
adapter. A long-lived router uses it as `refreshListenable`. The redirect
reads only session state because the workspace scope may not exist yet.
It carries the period as an encoded query parameter through the local sign-in
route and back to the workspace.

The destination creates an `LScope` for the workspace. A page below it
resolves `context.levit.find<Workspace>()` in `didChangeDependencies`.
Keying the page by period and remembering the controller prevents router
refreshes from overwriting later local selections. Changing the period reuses
the workspace. Signing out removes that scope. Validate requested periods
against the authenticated user's permissions before fetching real data.

---

## 4. Scoped Overrides, Interface Aliases & Factories

### Overriding a `LevitStore` for a subtree or test

**Use when:** A feature subtree, preview mode, or test should swap out a
`LevitStore` without affecting the rest of the app.

Install overrides before the store is first read in that scope—the child scope
owns the overridden value and cleans it up when it closes:

```dart
final counterStore = LevitStore((_) => 0.lx);

final child = parent.createScope('feature');
child.applyOverrides([
  counterStore.overrideWith((_) => 10.lx),
]);

final parentCount = counterStore.findIn(parent); // 0
final childCount = counterStore.findIn(child);   // 10
```

Inside a store builder, resolve other stores with `ref.findStore` /
`ref.findStoreAsync` and register async cleanup callbacks with `ref.onDispose`.

### Exposing multiple interfaces for one singleton (`alias`)

**Use when:** One concrete class implements separate read/write interfaces and
both should resolve to the exact same instance.

Register the concrete class once, then point each interface to it with
`alias`:

```dart
scope.put(() => UserRepository());
scope.alias<UserReader, UserRepository>();
scope.alias<UserWriter, UserRepository>();
```

Both interfaces return the same `UserRepository`, and disposal still runs only
once when `UserRepository` (or its scope) is closed.

### Creating a fresh instance per lookup (`putFactory` / `putFactoryAsync`)

**Use when:** Every `find()` call needs a new instance (such as a per-request
helper or disposable form session) rather than a shared singleton:

```dart
scope.putFactory(() => RequestSession());
```

Levit still tracks every disposable instance created by that factory and closes
them automatically when the scope disposes. To release one instance early, call
`await scope.releaseFactoryInstance(instance)`.

---

## 5. Explicit Resource Ownership (`own`), Custom Owners & `onBeforeClose`

### When to use `own(...)`

Auto-linking is **enabled by default** in both Flutter and pure Dart—reactive
values (`0.lx`, `LxWorker`, etc.) created during controller construction,
`onInit()`, or a `LevitStore` builder are disposed automatically. For `late final`
Levit fields, prefer the built-in `lx*` shorthands (`lxComputed`,
`lxAsyncComputed`, `lxStream`, `lxFuture`, `lxAsyncMap`, `lxValueListenable`).

Reach for `own(...)` (or `ref.own(...)` in `LevitStore`) primarily for:

1. **External / non-reactive resources** — Flutter objects (`TextEditingController`,
   `ScrollController`, `FocusNode`), `StreamSubscription`, `Timer`, `Sink`,
   owned `LevitDisposable` repositories, or third-party clients with `dispose:`.
2. **Dynamically created reactives** — reactives allocated later inside event
   handlers after `onInit()`, or controllers constructed directly outside a
   scope.
3. **Manual ownership mode** — when you explicitly opt out of auto-linking via
   `Levit.disableAutoLinking()`.

```dart
class SearchController extends LevitController {
  // Flutter ChangeNotifiers (TextEditingController, FocusNode, ScrollController, ...)
  // are disposed automatically via own(...) once any Levit Flutter widget mounts
  // (or via LevitTestScope / LevitFlutter.ensureInitialized() in non-widget tests):
  late final textController = own(TextEditingController());

  // Third-party objects that are neither ChangeNotifier nor LevitDisposable take
  // an explicit dispose callback:
  late final externalClient = own(
    ExternalSocket(),
    dispose: (client) => client.shutdown(),
  );

  // Prefer lx* shorthands for late Levit fields:
  final filter = ''.lx;
  late final trimmedFilter = lxComputed(() => filter().trim());

  @override
  void onInit() {
    super.onInit();
    // Always create active timers and subscriptions in onInit() rather than as
    // `late final` fields (which only start when first read):
    own(Timer.periodic(const Duration(seconds: 30), (_) => refresh()));
  }

  void refresh() {}
}
```

#### Advanced: Disabling Auto-Linking

If your application prefers fully manual `own(...)` registration without
constructor/`onInit()` capture zones, call `Levit.disableAutoLinking()` once at
startup (and `Levit.enableAutoLinking()` to re-enable it later). When disabled,
register every controller/store reactive explicitly via `own(...)` or an `lx*`
shorthand.

### Choosing between `LevitController` and `LevitDisposable`

- **Need `own(...)`, auto-linking, `onBeforeClose`, monitoring identity, or
  task/time/loop mixins?** Extend `LevitController`—even for non-UI services or
  repositories (it is pure Dart with no Flutter dependency).
- **Only need one cleanup method (or extending a third-party base class)?**
  Implement `LevitDisposable` so the owning scope awaits your `dispose()`
  method automatically:

```dart
final class DatabasePool implements LevitDisposable {
  DatabasePool(this._connection);
  final Connection _connection;

  @override
  Future<void> dispose() => _connection.close();
}
```

### Flushing work before owned resources close (`onBeforeClose`)

**Use when:** Your controller needs to flush buffered analytics or send a last
API call *while its repository and other owned resources are still open*. Always
await `super.onBeforeClose()`:

```dart
@override
Future<void> onBeforeClose() async {
  await super.onBeforeClose();
  await flushBufferedEvents();
}
```

---

## 6. Flutter Interop & Built-In Controller Mixins

### Bridging to `ValueListenable<T>` (`lxValueListenable` / `asValueListenable`)

**Use when:** A Flutter widget or third-party package only accepts a
`ValueListenable<T>` (such as `ValueListenableBuilder`, animations, or map
controllers). Always create the adapter once on your controller with
`lxValueListenable(...)` rather than inside `build()`:

```dart
class CounterController extends LevitController {
  final count = 0.lx;
  late final listenable = lxValueListenable(count);
}

ValueListenableBuilder<int>(
  valueListenable: controller.listenable,
  builder: (_, value, __) => Text('$value'),
);
```

The adapter subscribes only while Flutter widgets are listening, and disposing
the adapter unsubscribes without closing `count`.

### Local widget state (`LLocalState` / `LevitStateMixin`)

**Use when:** State belongs to one widget only (hover, expanded, a local
draft, an animation) and promoting it to a controller would add a scope for a
boolean. Levit adds to Flutter's `State` rather than replacing it: Flutter keeps
vsync, keep-alive, restoration and lifecycle hooks; Levit adds ownership and
reactivity.

```dart
// Inline: create runs once per mount; reactives it creates close on unmount.
LLocalState(
  create: () => (expanded: false.lx),
  builder: (context, s) => ExpansionTile(
    title: Text(s.expanded() ? 'Hide details' : 'Show details'),
    onExpansionChanged: (open) => s.expanded.value = open,
    children: const [Text('Details')],
  ),
);

// Full widget: an ordinary State with Levit ownership.
class _PlayerState extends State<Player>
    with SingleTickerProviderStateMixin, LevitStateMixin {
  late final spin = own(
    AnimationController(vsync: this, duration: const Duration(seconds: 1)),
  );
  late final playing = own(false.lx);

  @override
  void didUpdateWidget(Player oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.trackId != widget.trackId) playing.value = false;
  }

  @override
  Widget build(BuildContext context) => RotationTransition(
        turns: spin,
        child: LWatch(() => Icon(playing() ? Icons.pause : Icons.play_arrow)),
      );
}
```

`LLocalState` borrows explicitly owned fields even when `create` first
reads a lazy field. Release non-reactive resources with `dispose:`. Flutter
does not wait for cleanup futures and reports errors through `FlutterError`.
With `LevitStateMixin`, wrap newly allocated resources
explicitly (`late final x = own(0.lx)`) and apply the mixin after ticker
mixins. State shared across widgets, or holding business logic, still belongs
in a controller.

### Debouncing, throttling & countdowns (`LevitTimeMixin`)

**Use when:** You want search-input debouncing, button throttling, or a
pause/resume countdown timer that cancels automatically when the controller
closes:

```dart
import 'package:levit/levit.dart';
import 'package:levit/utilities.dart';

class QuizController extends LevitController with LevitTimeMixin {
  late final LevitCountdown timer;

  @override
  void onInit() {
    super.onInit();
    timer = startCountdown(
      duration: const Duration(seconds: 30),
      onFinish: submitAnswers,
    );
  }

  void onSearchChanged(String text) {
    debounce('search', const Duration(milliseconds: 300), () {
      runSearch(text);
    });
  }
}
```

Control the countdown with `timer.pause()`, `resume()`, `stop()`, and `start()`.
Countdown and timer callbacks are synchronous; launch async work through
`LevitTasksMixin`. The two mixins can be declared in either order. Pending
callbacks are dropped as soon as the controller starts closing, before its
tasks drain. See
[countdown semantics](../../packages/kits/levit_dart/README.md#elapsed-time-countdowns).

### Selection state & managed background loops

- Keep stable item IDs in a controller-owned `LxSet`. Use `add` and `remove`
  for multi-selection, or `assignOne(id)` for single selection. For a bulk
  single-selection input, `if (ids.isNotEmpty) selected.assignOne(ids.last);`
  selects the last ID and preserves the current selection on empty input.
- **`LevitLoopMixin` / `LevitLoopLifecycleMixin`:** Use when a controller runs a
  periodic polling loop or continuous background worker tied to its lifecycle
  (and optionally paused when the Flutter app goes to the background). Always
  await `stopService` / `dispose` so the active iteration finishes cleanly.

---

## 7. Performance Tuning (When Needed)

Levit's defaults are fast enough for most apps. Reach for these tools only when
profiling shows a specific hotspot:

- **Updating several fields at once?** Fetch data first and use `Levit.batch`
  to publish related writes together. Use `Levit.batchAsync` when you need
  to defer notifications across awaits. While it is open, other writes in
  the same isolate check their async context and keep their normal delivery
  order. Values remain shared and errors do not roll back writes.
- **Widget rebuilding although what it shows stays the same?** Read an
  `LxComputed` instead of its source. `LWatch(() => ItemTile(selected: isSelected()))` with
  `isSelected = lxComputed(() => selectedId() == id)` rebuilds only when the
  answer changes. For a value that only one widget needs, use
  `LWatch.select`.
- **Expensive filter or sort running too often?** Derive its input first. A
  computed value runs only if one of its inputs has another result, so with
  `query = lxComputed(() => search().trim().toLowerCase())` a search that reads
  `query` stays idle when only the case or spacing changes. Its result also
  survives closing and reopening a screen, as long as its controller lives.
- **Large map or list rebuilding too many rows?** Observe a single item with
  `map.entry(key)` or `list.entry(index)` so row #42 rebuilds only when item #42
  changes.
- **Tight hot-path computed with fixed inputs?** Pass `staticDeps: true` to
  `lxComputed` / `LxComputed` *only* when every evaluation reads the exact same
  fields (no `if` branches skipping a read):

```dart
final quantity = 1.lx;
final unitPrice = 250.lx;
late final total = lxComputed(
  () => quantity() * unitPrice(),
  staticDeps: true,
);
```

---

## 8. Runtime Observability & Diagnostics

**Use when:** You want to inspect which scopes and controllers are currently
alive, log reactive changes with sensitive fields redacted, or stream live
runtime state to an AI coding agent.

Add `levit_monitor` separately (it is opt-in and never bundled into `levit` or
`levit_flutter`):

```dart
import 'package:levit/levit.dart';
import 'package:levit_monitor/levit_monitor.dart';

Future<void> main() async {
  await LevitMonitor.attach(transport: LevitConsoleTransport());
}
```

- **Redact secrets from the start:** Mark sensitive values at construction
  (`LxVar(token, isSensitive: true)`) so even the initial creation event is
  redacted before logging or buffering. Stream, future, and computed
  constructors and their owned shorthands accept the same option. A chained
  metadata update happens after synchronous initialization observers run.
  Computed values that read a sensitive source are redacted as well. Set
  `isSensitive = false` on one that is safe to show.
- **Attaching never hides errors:** The monitor records listener errors and
  still lets them reach the code that wrote the value.
- **Lightweight snapshots without `levit_monitor`:** Call `scope.describe()`
  anywhere to get a read-only snapshot of scope ancestry, registrations, and
  cleanup progress without exposing values.
- **Production filtering:** Unfiltered high-frequency reactive telemetry adds
  significant overhead (see the native AOT release benchmark). Keep unfiltered
  monitoring for debug/QA, and configure `LevitMonitor.setFilter(...)` when
  forwarding low-volume lifecycle or error events in production.
- **Task telemetry in DevTools / MCP:** Because `levit_monitor` stays decoupled
  from `levit_dart`, bridge task transitions into the monitor in debug startup
  with `LevitTaskTelemetry.attach(emit: LevitMonitor.emitCustomEvent);` (from
  `tasks.dart`). Mark private submissions with
  `LevitTaskMeta(sensitive: true)`. Reattach the bridge after a user
  change to rotate its opaque task IDs. In inspectors, `cleanupOwnerId`
  records direct registration separately from `ownerId` attribution.
  To investigate a retry, choose a session from `list_sessions`, find the
  run in `inspect_task_tree` and pass its `executionId` to
  [`inspect_task_execution`](../../packages/tools/levit_mcp/README.md#following-one-task-execution).
  Its transitions can still be available after unrelated log traffic
  has pushed them out of the general timeline.
- **Web vs. IO imports:** `package:levit_monitor/levit_monitor.dart` works on
  all platforms including Web; import `package:levit_monitor/levit_monitor_io.dart`
  for `LevitFileTransport`, which stops at 50 MiB unless you set `maxBytes`.
- **Optional developer tooling:**
  - [levit_devtools](../../packages/tools/levit_devtools) — read-only Flutter DevTools extension
    streaming redacted scopes, reactives, tasks, timeline, and diagnostics over
    Dart VM Service (`await LevitDevTools.attach()`).
  - [levit_lints](../../packages/tools/levit_lints) — native Dart analyzer plugin (Dart 3.10+, 12 rules) that
    flags missing `super` lifecycle calls, unowned resources, lazy `late`
    `LxWorker` fields, discarded Levit futures, global `Levit.find` inside
    widgets, registrations inferred as `void`, redundant outer `LWatch`, and
    unscoped raw overlays.
  - [levit_mcp](../../packages/tools/levit_mcp) — app-read-only MCP server over
    authenticated loopback WebSockets for live runtime inspection, local
    conditional watches and snapshot comparisons by AI agents.
- **Check a route lifetime.** In DevTools **Diagnostics**, capture a baseline
  before entering the route. Compare after leaving and awaiting cleanup.
  Repeat to check whether the same reactive keeps gaining listeners or a
  factory retains more instances. The [MCP workflow](../../packages/tools/levit_mcp/README.md#compare-lifecycle-observations)
  returns the same lifecycle findings and suggests follow-up queries.
- **Storage boundary:** Persistence codecs, storage adapters, and persistent
  task caches are intentionally kept outside core runtime dependencies. See
  [examples/field_desk](../../examples/field_desk) for a complete offline-first
  Sembast persistence pattern.

---

## Related Docs

- [Getting Started](ONBOARDING.md)
- [AI-Assisted Workflow](AI_WORKFLOW.md)
- [Adopting Levit Incrementally](ADOPTING.md)
- [Upgrading Levit](UPGRADING.md)
- [API Stability](STABILITY.md)
- [SDK Compatibility](SDK_COMPATIBILITY.md)
- API Reference: [`levit_flutter`](https://pub.dev/documentation/levit_flutter/latest/) · [`levit`](https://pub.dev/documentation/levit/latest/)
