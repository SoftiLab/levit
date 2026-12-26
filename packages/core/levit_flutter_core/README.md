# levit_flutter_core

[![Pub Version](https://img.shields.io/pub/v/levit_flutter_core)](https://pub.dev/packages/levit_flutter_core)
[![Platforms](https://img.shields.io/badge/platforms-flutter-blue)](https://pub.dev/packages/levit_flutter_core)
[![License: MIT](https://img.shields.io/badge/license-MIT-purple.svg)](https://opensource.org/licenses/MIT)
[![codecov](https://codecov.io/gh/softilab/levit/graph/badge.svg?token=O8WLU54V7O&flags=levit_flutter_core)](https://codecov.io/gh/softilab/levit)

`levit_flutter_core` provides Levit's Flutter widget-tree bindings, bridging `InheritedWidget` and `ModalRoute` lifecycles with `LevitScope` and fine-grained reactive rebuilds. It also re-exports `levit_dart_core`.

Building a Flutter app? Start with [`levit_flutter`](https://pub.dev/packages/levit_flutter) unless you want the Flutter binding layer without the `levit_dart` utilities and kit overlay/lifecycle helpers.

---

## Quick Start

```yaml
dependencies:
  levit_flutter_core: ^0.5.0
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
        CounterController.new,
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

Register shared dependencies in `LScope.configure` using a block body (`configure: (scope) { scope.put(MyController.new); }`) and resolve them in widgets with `context.levit.find<T>()`.

---

## Choosing the Right Widget

| API | Use when |
| :-- | :-- |
| `LWatch` | Rebuild a focused subtree whenever any reactive read during `build` changes (skips rebuilds when read `LxComputed` results stay equal). |
| `LWatch.value` | Observe one explicit `LxReadable<T>` directly. |
| `LWatch.select` | Derive and observe a small local projection for one subtree. |
| `LWatch.status` | Render `LxStatus<T>` (`onIdle`, `onWaiting`, `onError`, `onSuccess`) with retained `status.hasLastValue` support. |
| `LLocalState` | Own ephemeral UI state for one subtree inline without a scope or controller. |
| `LevitStateMixin` | Add `own(...)` and `lx*` ownership to an ordinary `StatefulWidget` (`State` keeps vsync, keep-alive, restoration, and lifecycle hooks). |
| `LView` / `LView.async` | Consume an already-registered sync or async dependency from the nearest scope. |
| `LScopedView` | Create a child scope, register one primary dependency (`.put`, `.store`, or `onConfigureScope`), and render it. |
| `LScope` / `LScope.async` | Own a sync or async dependency scope for a subtree. |
| `LRouteScope` / `LRouteScope.async` | Bind scope lifetime to a `ModalRoute` and observe reactive `LRouteVisibility`. |

---

## Reactive Tracking, Routes & Overlays

- **Identity-based tracking:** `LWatch`, `LWatch.value`, and `LWatch.status` track sources by object identity (names and owner IDs are diagnostic only). Keep stream wrappers on their owner (`late final count = lxStream(() => repo.counts);`) instead of allocating new wrappers in getters.
- **Route scopes (`LRouteScope` / `LRouteScope.async`):** Reset the local scope when the bound `ModalRoute` changes and expose a stable reactive `LRouteVisibility` signal via `LRouteScope.visibilityOf(context)`.
- **Overlay capture (`LScope.capture`):** Re-provide the nearest scope into dialogs or bottom sheets mounted above the caller's subtree (in `levit_flutter`, prefer `showLevitDialog` and `showLevitModalBottomSheet`):

```dart
showDialog<void>(
  context: context,
  builder: (_) => LScope.capture(
    context,
    child: const Dialog(child: Text('Still inside the page scope')),
  ),
);
```

---

## Serialized Scope Replacement

Attach a stable `LScopeController` to `LScope` or `LScope.async` to observe setup state, retry failed setup (`retry()`), and await terminal cleanup (`dispose()`):

```dart
LScope.async(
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

- Switching between synchronous and asynchronous configuration replaces the scope. Rapid `args` changes coalesce to the latest generation while the previous scope drains.
- Replacement waits for initialization and cleanup by default. A finite `LScopeController(replacementTimeout: ...)` allows overlap after that combined limit. Timeouts and cleanup failures reach `FlutterError.reportError`. For exclusive resources, also set `scope.drainTimeout = null` so teardown waits for each step.
- A future returned by `configure` delays the child until setup finishes. Both synchronous and asynchronous `configure` and `LView.async` resolver errors render `error:` (defaulting to a user-safe message without raw exception text) and report to `FlutterError.reportError`.

---

## Local Widget State & `ValueListenable` Interop

### Local state without a controller

```dart
// Inline: local reactives close automatically on unmount.
LLocalState(
  create: () => (hovered: false.lx, taps: 0.lx),
  builder: (context, s) => MouseRegion(
    onEnter: (_) => s.hovered.value = true,
    onExit: (_) => s.hovered.value = false,
    child: Text('${s.hovered() ? 'Hovered' : 'Idle'} (${s.taps()})'),
  ),
);

// Ordinary State: apply LevitStateMixin after ticker mixins.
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

With `LevitStateMixin`, wrap newly allocated fields explicitly (`late final x = own(0.lx)`) because a `State` does not run inside a scope capture zone.

### Borrowing `ValueListenable<T>` adapter

Create `lxValueListenable(source)` once on your controller or `LevitStateMixin` state (never inside `build`):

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

The adapter subscribes lazily only while Flutter widgets listen and never closes its borrowed source.
