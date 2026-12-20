# levit_flutter

[![Pub Version](https://img.shields.io/pub/v/levit_flutter)](https://pub.dev/packages/levit_flutter)
[![Platforms](https://img.shields.io/badge/platforms-flutter-blue)](https://pub.dev/packages/levit_flutter)
[![License: MIT](https://img.shields.io/badge/license-MIT-purple.svg)](https://opensource.org/licenses/MIT)
[![codecov](https://codecov.io/gh/softilab/levit/graph/badge.svg?token=O8WLU54V7O&flags=levit_flutter)](https://codecov.io/gh/softilab/levit)

## Purpose & Scope

**State, dependency lifetime, and cancellable async work in one runtime for Flutter—with zero code generation.**

`levit_flutter` is the recommended single import for Flutter applications using
Levit. Mount scopes for your app, features, or screens so reactive state,
external resources, and background tasks drain and dispose cleanly in reverse
order when routes or subtrees close. Runtime telemetry (`levit_monitor`) stays
strictly opt-in.

## What's Included

| Entry point | Provides |
| :-- | :-- |
| `package:levit_flutter/levit_flutter.dart` | Scopes, controllers, stores, reactive state, `lx*` shorthands (`lxComputed`, `lxAsyncComputed`, `lxStream`, `lxFuture`, `lxValueListenable`), `LevitTasksMixin`, `LevitReactiveTasksMixin`, `LevitRetryPolicy`, and task outcome/cancellation/exception types (`LevitTaskResult`, `LevitTaskCancellationKind`, `LevitTaskCancelledException`, `LevitTaskConflictException`, `LevitTaskDroppedException`, `LevitTaskSupersededException`, `LevitTaskQueueFullException`). Adds scope widgets, reactive views and builders, scoped overlays, `asValueListenable()`, and `LevitAppLifecycleMixin`. |
| `package:levit_flutter/utilities.dart` | Keyed queries (`lxAsyncMap`, `LevitAsyncMap`, `LevitAsyncMapEntry`), managed loops (`LevitLoopEngine`, `LevitLoopService`, `LevitLoopMixin`), and timers (`LevitTimeMixin`, `LevitCountdown`). Includes `LevitLoopLifecycleMixin` for pausing and resuming loops with the app. |
| `package:levit_flutter/tasks.dart` | Standalone `LevitTaskEngine`, groups, isolates, caching, middleware, telemetry, and history (`LevitTaskTracker`, `LevitTaskExecutionSummary`). |
| `package:levit_flutter/levit_testing.dart` | Default kit plus `LevitTestScope` and `closeScopeLifecycleInTest` for isolated overrides, async tracking, and awaited teardown inside `testWidgets`. The harness initializes the Flutter disposal adapter. |

## Getting Started

```yaml
dependencies:
  levit_flutter: ^0.3.1
```

```dart
import 'package:flutter/material.dart';
import 'package:levit_flutter/levit_flutter.dart';

class CounterController extends LevitController {
  final count = 0.lx;
  late final doubled = lxComputed(() => count() * 2);

  void increment() => count.value++;
}

class CounterPage extends StatelessWidget {
  const CounterPage({super.key});

  @override
  Widget build(BuildContext context) {
    return LScopedView.put(
      CounterController.new,
      autoWatch: false,
      builder: (context, controller) => Scaffold(
        appBar: AppBar(title: const Text('Counter')),
        body: Center(
          child: LWatch(
            () => Text('${controller.count()} × 2 = ${controller.doubled()}'),
          ),
        ),
        floatingActionButton: FloatingActionButton(
          onPressed: controller.increment,
          child: const Icon(Icons.add),
        ),
      ),
    );
  }
}

void main() => runApp(const MaterialApp(home: CounterPage()));
```

Auto-linking is enabled by default—`count` closes automatically when `CounterPage`
leaves the tree, and `lxComputed` registers `doubled` for cleanup too. Use
`own(...)` for external disposables such as `TextEditingController` or timers.

## Overlays & Subtree Lifecycle

- **Imperative overlays:** Use `showLevitDialog` and `showLevitModalBottomSheet`
  so dialogs and bottom sheets automatically inherit the caller's `LScope`
  (via `LScope.capture`) and can resolve page-local dependencies with
  `context.levit.find`. Their future completes at pop; pass
  `awaitRemoval: true` to wait until the overlay has left the tree, for
  example before replacing a scope it still reads.
- **Mount hooks:** For widget-lifetime mount/unmount callbacks, use a local
  `StatefulWidget` as shown in the
  [MountObserver example](https://github.com/softilab/levit/blob/main/packages/kits/levit_flutter/example/lib/mount_observer.dart).

## Stable Query Observations

For `lxAsyncComputed`, set `emitWaitingOnRecompute: true` to enter
`LxWaiting` on refresh while retaining the previous value. First activation
always enters `LxWaiting`. Replace `showWaiting` before 0.4.0. See the
[0.3.1 upgrade guide](https://github.com/softilab/levit/blob/main/docs/using/UPGRADING.md#upgrading-to-levit-031)
if you override this helper.

`LWatch` and automatically watched views follow the actual reactive object.
Keep wrappers in owner fields such as `late final orders = lxStream(() => repo.orders);`.
Sharing a diagnostic label across controllers has no effect on subscriptions.

The catalog controller in `example/lib/catalog_sync.dart` shares one task ID
between search and refresh. It advances a revision before debouncing so a
late response cannot overwrite a newer query, even when the user types the
same text again.

For ephemeral UI state owned by one subtree, use `LStateBuilder` (inline) or
`LevitStateMixin` (on an ordinary `State` that also needs tickers or lifecycle
hooks) instead of a controller. Run `flutter run -t lib/local_state.dart` from
`example/` to try both.

`LBuilder`, `LSelectorBuilder`, and `LStatusBuilder` observe `LxReadable<T>`.
Pass a `LevitAsyncMap` entry directly so mounted widgets stay connected across
refreshes, and check `status.hasLastValue` (rather than `lastValue != null`)
when `T` is nullable:

```dart
LStatusBuilder<List<Item>>(
  controller.queries.entry(search),
  onWaiting: (status) => status.hasLastValue
      ? ItemList(status.lastValue!)
      : const CircularProgressIndicator(),
  onError: (status) => Text('Refresh failed: ${status.error}'),
  onSuccess: (items) => ItemList(items),
);
```

See the [async catalog example](https://github.com/softilab/levit/tree/main/examples/async_catalog)
for searchable pagination, retained results, and optimistic updates with rollback.

## Borrowing ValueListenable Interoperability

Use `lxValueListenable(source)` (or `source.asValueListenable()` with `own`)
when a Flutter API expects a `ValueListenable<T>`. Always create the adapter
once on the controller rather than inside `build`:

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

- **Lazy borrowing:** Subscribes on the first listener and unsubscribes when the
  last listener is removed; never closes or mutates the source.
- **Idempotent disposal:** `adapter.dispose()` detaches listeners cleanly; reads
  or new listeners after disposal throw `StateError`, while listener removal
  remains safe during widget teardown.
- **Scoped interop example:** Run `flutter run -t lib/countdown_interop.dart`
  from `example/` for a feature-owned countdown rendered through
  `ValueListenableBuilder`.

## Companion Tooling

- [`levit_devtools`](https://pub.dev/packages/levit_devtools) — read-only Flutter DevTools tab over Dart VM Service.
- [`levit_lints`](https://pub.dev/packages/levit_lints) — native Dart 3.10+ analyzer plugin with 12 lifecycle and scoping rules.
- [`levit_mcp`](https://pub.dev/packages/levit_mcp) — read-only live runtime MCP server for AI coding agents.
- [`levit_monitor`](https://pub.dev/packages/levit_monitor) — opt-in runtime telemetry, redaction, and custom transports.

## Design Principles

- **Widget-tree ownership:** scopes and controller lifecycles align with mount/unmount.
- **Fine-grained rebuilds:** reactive reads drive focused subtree updates.
- **Thin kit composition:** runtime semantics stay in core packages with explicit boundaries.

Start with [Getting Started](https://github.com/softilab/levit/blob/main/docs/using/ONBOARDING.md)
and [Advanced Recipes](https://github.com/softilab/levit/blob/main/docs/using/ADVANCED.md).

For session-based apps, try the [GoRouter deep link through sign-in](https://github.com/softilab/levit/blob/main/examples/route_scopes/lib/academic_deep_link.dart)
and the [A → B → A request example](https://github.com/softilab/levit/blob/main/examples/scope_playground/lib/session_requests.dart).
The runtime requires Flutter 3.16.0+ (Dart 3.2.0+). We recommend Flutter 3.38.1+ for new apps using all Levit tools.

## Diagnostic privacy

Use `value.lxVar(name: 'label', isSensitive: true)` to set metadata before
synchronous observers run. Use `.lxVarNullable(...)` for nullable state.
Reactive constructors and controller/store shorthands accept the same options. Explicit names
remain visible. Use `LevitTaskMetadata(sensitive: true)` for private task
keys and reattach the telemetry bridge when the user session changes.
