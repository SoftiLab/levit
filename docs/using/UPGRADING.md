# Upgrading Levit

For a new integration, see [Adopting Levit Incrementally](ADOPTING.md).

## Upgrading to Levit 0.5.0

### Direct migration from 0.3.0

Upgrade directly from 0.3.0 to 0.5.0. Levit 0.4.0 was never published to
pub.dev. The same migration tables apply if you used a 0.4.x development build.

1. Change every direct Levit constraint to `^0.5.0`, including development
   dependencies and the `levit_lints` plugin in `analysis_options.yaml`.
   Run `flutter pub get` or `dart pub get`. Check the
   [minimum SDKs](SDK_COMPATIBILITY.md#minimums-by-package).
2. Apply the tables below. The public naming convention uses `Lx` for reactive
   values, `L` for Flutter widgets and their controllers, and `Levit` for
   runtime services. Keep the kit import and add only the entry points you use.
3. Review [lifecycle guarantees](ADVANCED.md#lifecycle-guarantees). If you relied
   on bounded overlap in a 0.4.x build, set a one-second cancellation grace
   and a five-second replacement timeout where concurrent work is safe.
4. Run `flutter analyze` and `flutter test`, or `dart analyze` and `dart test`.
   Exercise a session change with pending work, an async failure, and a return
   to a screen with cached computed values. The behavior checks below cover
   changes that compile without edits.

### Flutter widget consolidation (6 core widgets)

| Earlier API | `0.5.0` |
| :-- | :-- |
| `LAsyncScope(...)` | `LScope.async(...)` |
| `LAsyncRouteScope(...)` | `LRouteScope.async(...)` |
| `LAsyncView<T>(...)` / `LAsyncView.store(...)` | `LView<T>.async(...)` / `LView.asyncStore(...)` |
| `class MyView extends LAsyncView<T>` | `class MyView extends LView<T>` with `super.async()` |
| `LBuilder(x, (v) => ...)` | `LWatch.value(x, (v) => ...)` |
| `LSelectorBuilder(() => ..., (v) => ...)` | `LWatch.select(() => ..., (v) => ...)` |
| `LStatusBuilder(x, onSuccess: ...)` | `LWatch.status(x, onSuccess: ...)` |
| `LStateBuilder(create: ..., builder: ...)` | `LLocalState(create: ..., builder: ...)` |
| `LevitScopeLifecycleController` | `LScopeController` (`dispose()` + `disposed`) |

`autoWatch` remains `true` by default on `LView` and `LScopedView`.

### Scope, DI, and store APIs

| Earlier API | `0.5.0` |
| :-- | :-- |
| `lazyPut(builder, isFactory: true)` | `putFactory(builder)` |
| `lazyPutAsync(builder, isFactory: true)` | `putFactoryAsync(builder)` |
| `bindExisting<Alias, Concrete>()` | `alias<Alias, Concrete>()` (middleware source `'alias'`) |
| `findAsyncStore` / `overrideAsyncStore` | `findStoreAsync` / `overrideStoreAsync` |
| `isAsyncStoreRegistered` / `isAsyncStoreInstantiated` | Keep these synchronous predicates. Code using the preview names `isStoreRegisteredAsync` / `isStoreInstantiatedAsync` should switch back. |
| `context.levit.put` / `lazyPut` / `lazyPutAsync` | Removed — register in `LScope(configure: ...)` or `LRouteScope(configure: ...)` so `context.levit` stays lookup-only |
| `LScope(configure: (s) => s.put<MyCtrl>(MyCtrl.new))` | `LScope(configure: (s) => s.put(MyCtrl.new))` now infers `MyCtrl` directly on sync `LScope`, `LRouteScope`, and `LScopedView` |

### Reactivity, tasks, utilities, and testing

| Earlier API | `0.5.0` |
| :-- | :-- |
| `rx.close()`, `worker.close()`, `testScope.close()`, `lifecycle.close()`, `map.close()` | `dispose()` everywhere (`isDisposed` on `LxAsyncMapEntry`, `disposed` on `LScopeController`) |
| `showWaiting:` | `emitWaitingOnRecompute:` |
| `status.isLoading` | `status.isWaiting` |
| `LxFuture.from(() => ...)` | `LxFuture(...)` |
| `(() => ...).lx` / `.lxStatic` | `lxComputed(() => ...)` (on controllers/stores/`LevitStateMixin`) or `LxComputed(() => ...)` |
| `value.lx.sensitive()` | `LxVar(value, isSensitive: true)` or `value.lxVar(isSensitive: true)` |
| `Lx.enableWatchMonitoring` / `Levit.enableWatchMonitoring` | `Lx.enableWorkerStats` / `Levit.enableWorkerStats` |
| `LevitReactiveTasksMixin` | Merged into `LevitTasksMixin` (reactive `tasks`, `isBusy`, `totalProgress`, and `hasBlockingTasks` are lazily allocated on first read) |
| `LevitAsyncMap` / `LevitAsyncMapEntry` | `LxAsyncMap` / `LxAsyncMapEntry` |
| `LevitTaskConflictPolicy` / `LevitTaskMetadata` | `LevitTaskPolicy` / `LevitTaskMeta` |
| `package:levit_flutter/levit_testing.dart` (and `levit`, `levit_dart`, `levit_dart_core`) | `package:levit_flutter/testing.dart` (and `levit/testing.dart`, `levit_dart/testing.dart`, `levit_dart_core/testing.dart`) |

### Behavior checks for the direct upgrade

If you are coming from 0.3.0, review the following changes alongside the
renames. Handle expected failures where they occur so they do not reach your
crash reporter.

### Errors and failures

- Expect errors that Levit used to hide. Each of these now reaches your crash
  reporting, so handle the ones you consider normal:
  - A failed `runTask(...)` or `schedule(...)` goes to the current `Zone` if
    nobody listens to its future and there is no `onError` or `onTaskError`.
    Cancelled, superseded and dropped work stays quiet.
  - A failed `LScope` or `LScope.async` setup and a failed `LView.async`
    resolution go to `FlutterError.reportError`, with or without an `error:`
    builder. In widget tests that provoke one, call `tester.takeException()`.
  - A failed asynchronous `onInit` goes to the current `Zone` when it fails.
    It is part of the disposal failure only if teardown had already started.
  - A failed asynchronous `LxWorker` callback goes to the current `Zone` even
    when worker statistics are enabled. So does an error thrown by its
    `onProcessingError` handler.
  - An error thrown by a listener, worker or eager computed value when an
    `LxFuture` or `LxAsyncComputed` completes goes to the current `Zone` right
    away. It used to stay hidden until `close()`, which threw it.
  - Attaching `LevitMonitor` no longer keeps listener errors from the code that
    wrote the value. Your own `onReactiveError` middleware still handles them.
- Expect `LxStream` to turn a subscription failure, such as listening to a
  single-subscription stream twice, into an `LxError` instead of throwing.
- Expect the default error widgets to show a generic message instead of the
  exception text. Update tests that look for the raw text, or pass a localized
  error builder.

### Tasks and background work

- Move same-engine task submissions out of running leaves and into group
  bodies. Nested submission from the body of a leaf now throws `StateError`
  synchronously. Task callbacks, reactive listeners and workers may still
  submit follow-up work, also after an `await`. Queued tasks keep the
  submitter's zone, including coalesced replacements.
- Cancelled runners keep their slots until exit. Use a single slot for
  serialized writes. `runLatest` changes the visible status immediately,
  even if the replacement is waiting for a slot. A finite `cancellationGrace`
  permits overlapping runners when the engine is full. Work queued with
  `runQueued` under the same ID still runs in sequence.
- Remove workarounds that restarted long chains of work. A worker, async
  computed value or task that keeps triggering its own next run no longer grows
  memory or overflows the stack. Zones that your code opens inside each run,
  such as `runZonedGuarded`, or alternating `scope.run` calls on different
  scopes, still nest. Open them once around the whole chain.

### Scopes, stores and teardown

- `LScope` and `LScope.async` wait for the predecessor to finish by default.
  A cleanup failure is reported and the replacement opens. Use `retry()` for
  failed setup. A finite `LScopeController(replacementTimeout: ...)` sets a
  single deadline across initialization and cleanup, then permits overlap.
- Check cleanup that can take longer than 30 seconds, such as finishing an
  upload. Teardown now gives up on each step after that time, reports a
  `TimeoutException` that names the resource, and closes everything else. The
  abandoned work keeps running and can meet resources that are already closed.
  Raise `scope.drainTimeout` on the scope that owns the work, set it to `null` to
  wait without a limit as before, or change `LevitScope.defaultDrainTimeout` for
  the whole app.
- Isolate tasks now end as soon as they return, even with timers or ports left
  open.
- Check code that relies on teardown order. A dependency now closes after the
  dependencies that looked it up while they were being built, even if it was
  registered later. Circular lookups fail with a `StateError` that lists the
  path.
- Expect a `LevitAsyncStore` whose builder failed to build again on the next
  lookup. It used to return the same error until it was deleted.
- Register tenant-specific dependencies in their own scope. Lazy builders
  and setup hooks now resolve from the scope that owns the registration.
- Direct reactive registrations through the kits close on removal. Remove
  duplicate ownership. Await teardown to observe store rollback failures.
  Circular async store lookups now fail with `StateError`.

### Widgets and collections

- Expect `LWatch` to run its builder again, up to four times in one build, when
  subscribing to a source starts it and changes its value. A stream or async
  value that fails at once now shows its error instead of staying on
  `LxWaiting`. A builder that throws stays subscribed to what it read, so a
  later valid value repairs the widget. Keep builders free of side effects.
- Expect fewer rebuilds. `LWatch`, `LWatch.value` and `LWatch.status` skip their
  builder when an `LxComputed` runs again and its result is equal to the one on
  screen. Check builders that also show something else, such as a plain field
  or `DateTime.now()`, and make that value reactive. Check results that compare
  equal although their contents differ, such as a class whose `==` only looks
  at an ID, and pass `equals:` to the computed value. Returning the same
  mutable list again still rebuilds.
- Check computed values that read something non-reactive, such as a plain field
  or `DateTime.now()`. An `LxComputed` keeps its result while nobody observes it,
  so reopening a screen no longer runs it again unless one of its inputs changed.
  Make that state reactive, or call `refresh()`.
- Expect `LxComputed.refresh()` to notify listeners when the computation returns
  the same mutable object again, because its contents can have changed.
- Stop editing closed collections. Operations that must produce a removed
  element or an updated map value now throw `StateError`.

### Sensitive data and logs

- Review displays of values derived from sensitive sources. An `LxComputed` or
  `LxAsyncComputed` that reads one is now redacted too. Set
  `isSensitive = false` on a derived value that is safe to show.
- Mark sensitive sources before deriving streams. The reactive task history
  map is redacted by default. Continue marking sensitive task events.
- Expect log data with a `toJson()` method to be expanded and redacted when the
  event is serialized. `LevitLogEvent.toJson()` returns the result, not the
  object.

### Monitoring and MCP tools

- Check scripts that call `levit_mcp` tools. Unknown arguments are now errors,
  and `inspect_scope_tree` returns at most 200 scopes plus registrations unless
  you pass `limit`. The server accepts messages up to 16 MiB, so larger apps can
  connect. Change that with `--max-message-bytes`.
- Expect `LevitWebSocketTransport` to report a message that the relay finds too
  large to `onError`, and to keep slowing down its retries until the relay
  acknowledges an event.
- Set `maxBytes` on `LevitFileTransport` if you need more than 50 MiB. The file
  used to grow without a limit.

### Waiting during recomputation

Rename `showWaiting:` to `emitWaitingOnRecompute:` on `lxAsyncComputed`,
`LxAsyncComputed`, `LxComputed.async` and `LxComputed.deferred`.

```dart
late final results = lxAsyncComputed(
  () => repository.search(query()),
  emitWaitingOnRecompute: true,
);
```

First activation enters `LxWaiting` even if you supplied `initial`. On later
runs, the default keeps the previous status until the new result arrives.
With `true`, the status changes to `LxWaiting` and retains the previous value.

For custom implementations of `LevitRef.lxAsyncComputed`, or overrides on
`LevitController` or `LevitStateMixin`, replace `showWaiting` with
`bool emitWaitingOnRecompute = false` and forward that argument directly.

### Other changes

- An open `Levit.batchAsync` in another async context preserves the order
  and number of notifications for writes made inside listeners.
- Creating a reactive while an unrelated async factory or `onInit` is
  pending no longer triggers a missing capture list warning.
- The DevTools extension and the default MCP server handshake report `0.5.0`.

## Upgrading from a 0.4.x development build

Levit 0.4.0 was an unpublished development build. For pub.dev dependencies,
use the [direct migration from 0.3.0 to 0.5.0](#direct-migration-from-030).

The 0.4.x builds allowed overlap after a one-second cancellation grace or a
five-second replacement deadline. Setting both options to `null` in those
builds gives you the 0.5.0 defaults. The 30-second limit on individual
cleanup steps applies in both versions.

## Upgrading to Levit 0.3.0

Upgrade directly from `0.2.0`. The planned `0.2.1` changes ship in `0.3.0`.
Change all direct Levit constraints to `^0.3.0`, including development
dependencies and the `levit_lints` plugin in `analysis_options.yaml` if you
use it. Run `flutter pub get` or `dart pub get` and rerun your tests.

- **Local widget state:** `LStateBuilder` owns state for one subtree without a
  scope or controller, and `LevitStateMixin` adds `own(...)` and the `lx*`
  shorthands to an ordinary Flutter `State`. See
  [Local widget state](ADVANCED.md#local-widget-state-llocalstate--levitstatemixin).
- **`own(AnimationController)`** now works without a `dispose:` callback.
- **Overlays:** `showLevitDialog` and `showLevitModalBottomSheet` accept
  `awaitRemoval: true` to complete after the overlay has left the tree rather
  than at pop time.
- **`lxAsyncMap(..., metadata:)`** attaches `LevitTaskMetadata` to every load,
  for example `sensitive: true` to mask task identifiers and redact results
  and errors in reactive monitoring. Diagnostic labels stay visible.
- **`levit_lints`:** the new `avoid_void_levit_put` rule flags registrations
  inferred as `void`, such as `configure: (scope) => scope.put(C.new)`. The
  new `avoid_inline_reactive_in_builder` rule flags
  `LBuilder(false.lx, ...)`, and `unowned_levit_resource` now also checks
  `State` classes that use `LevitStateMixin`. Enable the new rules under
  `diagnostics:` in `analysis_options.yaml`. Existing code with those
  patterns will then report them, and so will `LevitStateMixin` states with
  unowned fields if `unowned_levit_resource` is already enabled.
- **Monitoring:** WebSocket transport still uses JSON by default. Set
  `preferBinary: true` to negotiate grouped scalar updates with the
  [MCP relay](../../packages/tools/levit_mcp/README.md). The MCP server now
  reports `0.3.0` by default.

## Upgrading to Levit 0.2.0

Change every direct Levit dependency to `^0.2.0` together, including any
monitoring, DevTools and lint packages. A constraint such as `^0.1.1` excludes
`0.2.0`. Run `flutter pub get` or `dart pub get` and rerun your tests.
The [minimum SDK versions](SDK_COMPATIBILITY.md#minimums-by-package) are unchanged.

**Breaking change for Flutter apps.** Check for getters and builders that
recreate reactive wrappers. You can move those wrappers to their owner
before updating from `0.1.x`.

**Breaking change for custom `didAttachToScope` overrides.** Check for
overrides that delete their own registration or dispose their scope. See
[Move teardown out of `didAttachToScope`](#move-teardown-out-of-didattachtoscope).

### Keep reactive wrappers on their owner

`LWatch` and views with `autoWatch` now subscribe to the exact object read
during a build. Previously, a widget could stay subscribed to the previous
controller if the new controller had the same registration key and field
name. Changing `name` or `ownerId` now affects diagnostics only.

**Check getters and builders that create a new wrapper on every read.** Each
new object starts a new observation. Fields that already return the same
object across builds need no changes.

For example, this getter creates a new wrapper every time the widget builds.

```dart
LxStream<int> get count => LxStream(repository.counts);
```

Replace it with a field on the controller. The widget can keep reading
`controller.count` as before.

```dart
late final count = lxStream(() => repository.counts);
```

The controller owns the wrapper and closes it during teardown. If the stream
only supports one subscription, make sure `repository.counts` returns a fresh
stream each time the factory runs.

To switch the underlying stream while the wrapper is open, call
`count.restartDeferred(() => repository.counts)`. If you need to rebind after
the stream completes, pass `completionPolicy: LxStreamCompletionPolicy.retain`
when creating the wrapper. By default, completion closes it.

**Verify the change** by switching a row between two controllers with the
same field name. The row should show the second controller's value immediately
and ignore later updates from the first.

### Move teardown out of `didAttachToScope`

This hook now has the same restriction as `onInit`. An instance cannot remove
its own registration or dispose its scope while it is being set up. In `0.1.x`
these calls succeeded from `didAttachToScope`.

- `delete` and `reset` return a future that fails with `StateError`. The
  registration stays in place.
- `dispose` throws `StateError`. If the hook does not catch it, setup fails
  and the lookup reports the error.

If the hook decides that the instance should not stay registered, start the
teardown after setup returns.

```dart
@override
void didAttachToScope(LevitScope scope, {String? key}) {
  super.didAttachToScope(scope, key: key);
  if (isExpired) {
    scheduleMicrotask(() => scope.delete<SessionController>());
  }
}
```

Import `dart:async` for `scheduleMicrotask`. The caller still receives the
instance before it is removed. To reject the instance instead, throw from the
hook and let the scope clean it up.

### Let the scope clean up failed factory results

If `onInit` or `didAttachToScope` throws synchronously, the registering scope
starts cleaning up the new instance immediately. Remove any workaround that
manually closes that instance. The lookup reports the original error and the
factory remains available for retry.

If a test needs to check cleanup, await `scope.waitForInitialization()` on
the registering scope. Await `delete`, `reset` or `dispose` to observe cleanup
failures when removing the registration. Do this from outside the failed
instance's drain and close callbacks. Waiting there for the same registration
or scope to finish now fails with `StateError`. A synchronous `requestCancel()`
can still start deletion.

### Retry failed singleton setup

If a setup hook reads its own singleton and then throws, look it up again
through the original key or any alias. For `lazyPut` and `lazyPutAsync`, the
next lookup constructs a fresh instance. Use `findAsync` for an async builder.
For a failed `put`, register the singleton and its aliases again. All bindings
from the failed attempt are removed before alias deletion observers run.

### Check a lifetime with the updated inspectors

Snapshot comparison is optional and requires no changes to app bootstrap.
Update the [DevTools extension](../../packages/tools/levit_devtools/README.md#compare-a-route-before-and-after-teardown)
or [MCP server](../../packages/tools/levit_mcp/README.md#compare-lifecycle-observations)
alongside the monitor. Capture a baseline, switch controllers or reproduce a
factory failure, then compare after cleanup. Inspect listener counts on the
original reactive ID and pending work on the registering scope. A missing
row alone cannot confirm that disposal ran.

## Upgrading to Levit 0.1.1

If you implement `LevitRef` or override helpers on `LevitController`, add
the optional named parameter `bool isSensitive = false` to `lxComputed`,
`lxAsyncComputed`, `lxStream` and `lxFuture`. Forward `isSensitive` to the
underlying helper or reactive constructor. Code that only calls these helpers
needs no changes. See the [Dart core changelog](../../packages/core/levit_dart_core/CHANGELOG.md#011).

## Related docs

- [Getting Started](ONBOARDING.md)
- [AI-Assisted Workflow](AI_WORKFLOW.md)
- [Adopting Levit Incrementally](ADOPTING.md)
- [API stability and versioning](STABILITY.md)
- [SDK compatibility](SDK_COMPATIBILITY.md)
- [Flutter kit changelog](../../packages/kits/levit_flutter/CHANGELOG.md)
- [Dart kit changelog](../../packages/kits/levit/CHANGELOG.md)
