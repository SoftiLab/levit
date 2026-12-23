# Upgrading Levit

If your app already uses Levit, follow the sections for each version you cross.
For a move from Riverpod, Bloc, Cubit or GetX, see [Migrating to Levit](MIGRATING.md).

## Upgrading to Levit 0.3.1

Existing `^0.3.0` constraints allow this patch. To require the new option
and the fixes, set all direct Levit dependencies
to `^0.3.1`, including development dependencies and the `levit_lints` plugin
in `analysis_options.yaml` if used. Run `flutter pub get` or `dart pub get`
and rerun your tests.

### Waiting during recomputation

Rename `showWaiting:` to `emitWaitingOnRecompute:` on `lxAsyncComputed`,
`LxAsyncComputed`, `LxComputed.async` and `LxComputed.deferred`. The old name
still works in `0.3.x` and is deprecated for removal in `0.4.0`.

```dart
late final results = lxAsyncComputed(
  () => repository.search(query()),
  emitWaitingOnRecompute: true,
);
```

First activation enters `LxWaiting` even if you supplied `initial`. On later
runs, the default keeps the previous status until the new result arrives.
With `true`, the status changes to `LxWaiting` and retains the previous value.
A non-null `emitWaitingOnRecompute` takes precedence, including `false`.

**Compatibility exception for custom implementations.** If you implement
`LevitRef.lxAsyncComputed` or override `lxAsyncComputed` on `LevitController`
or `LevitStateMixin`, add `bool? emitWaitingOnRecompute` to the named parameters.
Keep `bool showWaiting = false` for existing callers and forward
`emitWaitingOnRecompute: emitWaitingOnRecompute ?? showWaiting` to the underlying
computation. Code that only calls the helper can migrate by renaming the argument.

### Other changes

- An open `Levit.batchAsync` in another async context preserves the order
  and number of notifications for writes made inside listeners.
- Creating a reactive while an unrelated async factory or `onInit` is
  pending no longer triggers a missing capture list warning.
- The DevTools extension and the default MCP server handshake report `0.3.1`.

## Upgrading to Levit 0.3.0

Upgrade directly from `0.2.0`. The planned `0.2.1` changes ship in `0.3.0`.
Change all direct Levit constraints to `^0.3.0`, including development
dependencies and the `levit_lints` plugin in `analysis_options.yaml` if you
use it. Run `flutter pub get` or `dart pub get` and rerun your tests.

- **Local widget state:** `LStateBuilder` owns state for one subtree without a
  scope or controller, and `LevitStateMixin` adds `own(...)` and the `lx*`
  shorthands to an ordinary Flutter `State`. See
  [Local widget state](ADVANCED.md#local-widget-state-lstatebuilder--levitstatemixin).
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

- [API stability and versioning](STABILITY.md)
- [SDK compatibility](SDK_COMPATIBILITY.md)
- [Flutter kit changelog](../../packages/kits/levit_flutter/CHANGELOG.md)
- [Dart kit changelog](../../packages/kits/levit/CHANGELOG.md)
