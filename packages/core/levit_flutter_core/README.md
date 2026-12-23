# levit_flutter_core

[![Pub Version](https://img.shields.io/pub/v/levit_flutter_core)](https://pub.dev/packages/levit_flutter_core)
[![Platforms](https://img.shields.io/badge/platforms-flutter-blue)](https://pub.dev/packages/levit_flutter_core)
[![License: MIT](https://img.shields.io/badge/license-MIT-purple.svg)](https://opensource.org/licenses/MIT)
[![codecov](https://codecov.io/gh/softilab/levit/graph/badge.svg?token=O8WLU54V7O&flags=levit_flutter_core)](https://codecov.io/gh/softilab/levit)

## Purpose & Scope

`levit_flutter_core` owns the Flutter binding layer for Levit, bridging Flutter
`InheritedWidget` tree lifecycles with Levit `Zone`-based scopes. It also
re-exports `levit_dart_core` for convenience.

Use this package directly when you want Flutter bindings without the
higher-level `levit_dart` utilities and overlay/lifecycle helpers bundled in
[`levit_flutter`](https://pub.dev/packages/levit_flutter).

Register dependencies in the owning `LScope.configure` callback with `scope.put<T>(builder)`. Widgets resolve the nearest registration with `context.levit.find<T>()`.

## Choosing the Right Widget

| API | Use when | Prefer another API when |
| :-- | :-- | :-- |
| `LWatch` | A small subtree should rebuild for whichever reactive values it reads during build. | The dependency is already explicit and singular; prefer `LBuilder`. |
| `LBuilder` | You already know the exact `LxReadable` / `LxReactive` to observe. | The subtree depends on several reactive reads discovered during build; prefer `LWatch`. |
| `LSelectorBuilder` | You want a small derived value local to one subtree without promoting it to controller state. | The derived value is shared across widgets or long-lived; move it into a controller/store computed. |
| `LStatusBuilder` | You are rendering an `LxStatus<T>` with waiting, error, idle, and success branches. | You are not working with `LxStatus`; prefer `LBuilder` or `LWatch`. |
| `LStateBuilder` | Ephemeral UI state (hover, expanded, a local draft) belongs to one subtree only: no scope, no controller. | The state is shared, holds business logic, or the widget needs vsync or lifecycle hooks; use a controller or `LevitStateMixin`. |
| `LevitStateMixin` | An ordinary `StatefulWidget` (tickers, keep-alive, restoration, lifecycle hooks) should own Levit reactives and Flutter controllers. | No Flutter `State` features are needed; prefer `LStateBuilder`. |
| `LView` | The controller/service already exists in the nearest scope and you only need to render it. | The widget should create and own a child scope; prefer `LScopedView`. |
| `LAsyncView` | The dependency resolves asynchronously from the current scope. | You also need to create a new scope boundary; compose `LScope` or `LAsyncScope` with `LView` / `LAsyncView`. |
| `LScopedView` | One widget should create a child scope, register a dependency, and render it. | The scope already exists (`LView`) or needs async initialization (`LAsyncScope` + `LView` / `LAsyncView`). |
| `LScope` / `LAsyncScope` | You need a sync or async scope boundary for a subtree (compose with `LView` / `LAsyncView` as needed). | A single synchronous controller-view pair is enough; prefer `LScopedView`. |
| `LRouteScope` / `LAsyncRouteScope` | Route identity and route visibility are the ownership boundary. | The scope is only subtree-local; prefer `LScope` or `LAsyncScope`. |

## Getting Started

```yaml
dependencies:
  levit_flutter_core: ^0.4.0
```

```dart
import 'package:flutter/material.dart';
import 'package:levit_flutter_core/levit_flutter_core.dart';

class CounterController extends LevitController {
  final count = 0.lx;
  void increment() => count.value++;
}

void main() {
  runApp(
    MaterialApp(
      home: LScope.put(
        () => CounterController(),
        child: Builder(
          builder: (context) {
            final controller = context.levit.find<CounterController>();
            return Scaffold(
              body: Center(
                child: LWatch(() => Text('Count: ${controller.count()}')),
              ),
              floatingActionButton: FloatingActionButton(
                onPressed: controller.increment,
                child: const Icon(Icons.add),
              ),
            );
          },
        ),
      ),
    ),
  );
}
```

## Keeping observations stable

`LBuilder` and `LStatusBuilder` switch subscriptions by source identity.
Moving a selector to a different scope reevaluates even a stable callback.
Default status, async view and scope error widgets hide exception details.
Use a custom error builder for localized, user-safe recovery instructions.
`LWatch` follows the object read on each build. Changing a name or owner ID
only affects diagnostics. Switching between two live fields with the same
label moves the subscription to the selected field.

Create stream wrappers once on their owner, for example with
`late final count = lxStream(() => repository.counts);`. Returning a new
`LxStream` from a getter starts a new observation on every rebuild.

## Route-Aware Scoping & Overlay Capture

Use `LRouteScope` / `LAsyncRouteScope` when a route is the lifetime boundary;
both reset the local scope when the bound route changes and expose a reactive
`LRouteVisibility` signal via `LRouteScope.visibilityOf(context)`.
In DevTools, expand the route scope and its route widget to find
`routeVisibility`. The widget keeps the same signal during scope replacement
and closes it when unmounted.

```dart
Navigator(
  pages: [
    MaterialPage(
      key: const ValueKey('profile-route'),
      child: LRouteScope.put(
        () => ProfileController(),
        child: Builder(
          builder: (context) {
            final visibility = LRouteScope.visibilityOf(context)!;
            return LBuilder<LRouteVisibility>(
              visibility,
              (state) => Text('Route is ${state.name}'),
            );
          },
        ),
      ),
    ),
  ],
  onPopPage: (route, result) => route.didPop(result),
);
```

For dialogs and overlays rendered under a separate route subtree, wrap their
content with `LScope.capture(context, child: ...)` so `context.levit.find` still
resolves page-local dependencies (when using the `levit_flutter` kit,
`showLevitDialog` and `showLevitModalBottomSheet` wrap with `LScope.capture`
automatically):

```dart
showDialog(
  context: context,
  builder: (_) => LScope.capture(
    context,
    child: const Dialog(child: Text('Still inside the page scope')),
  ),
);
```

## Serialized Scope Replacement & View Updates

Pass a stable `LevitScopeLifecycleController` to `LScope` or `LAsyncScope` to
observe transitions (`settled`, `error`), retry failed setups (`retry()`), and
await terminal cleanup (`close()`):

```dart
LAsyncScope(
  lifecycle: lifecycle,
  args: [sessionId],
  configure: (scope) async {
    scope.put(() => SessionConnection(sessionId));
  },
  loading: (_) => const Center(child: CircularProgressIndicator()),
  error: (_, error) => TextButton(
    onPressed: lifecycle.retry,
    child: Text('Retry ($error)'),
  ),
  child: const SessionBody(),
);
```

- **Serialized & coalesced:** Rapid argument changes coalesce to the latest
  configuration while the previous generation finishes cleanup; an obsolete
  initializer cannot close a newer scope.
- **Never stuck on the old scope:** A previous scope that fails to close is
  reported and the next one opens. One that is still closing after 5 seconds is
  reported and finishes in the background. Set `replacementTimeout` on the
  lifecycle controller to change the limit, or `null` to always wait.
- **Reported setup failures:** Errors from `configure`, and from the resolver of an
  `LAsyncView`, render `error:` and go to `FlutterError.reportError`. Widget
  tests that provoke one need `tester.takeException()`.
- **View resolution:** Consuming `LView` / `LAsyncView` resolve on mount, scope
  change, or explicit `args` change—a new resolver closure alone does not
  refetch. Pass `localOnly: true` to `.store` constructors or use
  `context.levit.findStore` / `findAsyncStore` for typed stores.
- **Unmount & self-disposal:** Widget `dispose()` starts cleanup synchronously
  and reports failures via `FlutterError.reportError` (and through awaited
  `lifecycle.close()`). Scope factories run inside `scope.runInitialization` and
  throw `StateError` if they attempt to await their own scope's disposal.

## Local Widget State

Levit adds to Flutter's `State` rather than replacing it. Ephemeral UI state
does not need a scope or a controller:

```dart
// Inline: Flutter's StatefulBuilder, but reactive.
LStateBuilder(
  create: () => (hovered: false.lx, taps: 0.lx),
  builder: (context, s) => MouseRegion(
    onEnter: (_) => s.hovered.value = true,
    onExit: (_) => s.hovered.value = false,
    child: Text('${s.hovered() ? 'Hovered' : 'Idle'} (${s.taps()})'),
  ),
);

// Full widget: keep Flutter's State, add Levit ownership.
class _SpinnerState extends State<Spinner>
    with SingleTickerProviderStateMixin, LevitStateMixin {
  late final spin = own(
    AnimationController(vsync: this, duration: const Duration(seconds: 1)),
  );
  late final hovered = own(false.lx);

  @override
  Widget build(BuildContext context) => RotationTransition(
        turns: spin,
        child: LWatch(() => Icon(Icons.star, size: hovered() ? 48 : 32)),
      );
}
```

- **`LStateBuilder`** runs `create` once per mount and closes local reactives
  on unmount (records included). Explicitly owned fields stay with their
  controller, store or parent state even on first read. Use `dispose:` for
  non-reactive resources. Cleanup starts before local reactives close.
  Flutter continues unmounting while futures settle and reports failures
  through `FlutterError.reportError`. Use a new `Key` to reset the state.
- **`LevitStateMixin`** adds `own(...)` and the `lx*` shorthands to any
  `State` and releases owned resources synchronously, in reverse order, before
  `super.dispose()`. Wrap fields explicitly (`late final x = own(0.lx)`): a
  `State` is never inside an auto-link capture zone. Apply it after ticker
  mixins so owned `AnimationController`s are disposed before the ticker check.

## Status Builders & ValueListenable Interoperability

With `LevitStateMixin`, set `emitWaitingOnRecompute: true` on `lxAsyncComputed`
to let `LStatusBuilder` render a waiting state during refresh with the last
value retained. First activation always enters `LxWaiting`. Overrides must
accept `bool? emitWaitingOnRecompute` and forward
`emitWaitingOnRecompute ?? showWaiting` until the deprecated alias is removed
in 0.5.0.

- **`LxReadable<T>` builders:** `LBuilder`, `LSelectorBuilder`, and
  `LStatusBuilder` accept any `LxReadable<T>`. `LStatusBuilder.onWaiting`,
  `onError`, and `onIdle` receive the full `LxStatus<T>` (check
  `status.hasLastValue` rather than `lastValue != null` for nullable data).
- **`ValueListenable` adapter:** Use `lxValueListenable(source)` (or
  `source.asValueListenable()` with `own`) when a Flutter API requires a
  `ValueListenable<T>`. Always create the adapter once on the controller rather
  than inside `build`—so it subscribes lazily on first listener, unsubscribes
  when the last listener leaves, and `dispose()` detaches without closing the
  source:

```dart
class CounterController extends LevitController {
  final count = 0.lx;
  late final display = lxValueListenable(count);
}

ValueListenableBuilder<int>(
  valueListenable: controller.display,
  builder: (_, value, __) => Text('$value'),
);
```

## Design Principles

- **Tree-owned lifecycles:** widget mount/unmount drives scope setup and disposal.
- **Fine-grained rebuilds:** widgets rebuild only for values read during build,
  and for a computed value only when its result changes.
- **Explicit composition:** sync and async scope/view variants remain distinct.
