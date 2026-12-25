# levit_flutter

[![Pub Version](https://img.shields.io/pub/v/levit_flutter)](https://pub.dev/packages/levit_flutter)
[![Platforms](https://img.shields.io/badge/platforms-flutter-blue)](https://pub.dev/packages/levit_flutter)
[![License: MIT](https://img.shields.io/badge/license-MIT-purple.svg)](https://opensource.org/licenses/MIT)
[![codecov](https://codecov.io/gh/softilab/levit/graph/badge.svg?token=O8WLU54V7O&flags=levit_flutter)](https://codecov.io/gh/softilab/levit)

**A readable, lifecycle-safe Flutter runtime for AI-assisted teams and complex apps — with zero code generation.**

`levit_flutter` is the recommended single import for Flutter applications using Levit. Mount scopes for your app, features, or routes so reactive state, Flutter controllers, streams, and background tasks drain and dispose cleanly in reverse dependency order when subtrees close. Runtime telemetry (`levit_monitor`) stays strictly opt-in.

---

## Quick Start

```yaml
dependencies:
  levit_flutter: ^0.4.0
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

Read reactives with `count()` (or `count.value`) and write with `count.value = next`. Auto-linking is enabled by default: `count` closes automatically when `CounterPage` leaves the tree, and `lxComputed` registers `doubled` for cleanup too. Use `own(...)` for external disposables such as `TextEditingController`, `AnimationController`, timers, and stream subscriptions.

---

## Entry Points

| Entry point | Provides |
| :-- | :-- |
| `package:levit_flutter/levit_flutter.dart` | Scopes, controllers, stores, reactive state, `lx*` shorthands (`lxComputed`, `lxAsyncComputed`, `lxStream`, `lxFuture`, `lxValueListenable`), `LevitTasksMixin`, `LevitReactiveTasksMixin`, `LevitRetryPolicy`, task outcome/cancellation/exception types, Flutter scope/reactive widgets, scoped overlays, `asValueListenable()`, and `LevitAppLifecycleMixin`. |
| `package:levit_flutter/utilities.dart` | Keyed async queries (`lxAsyncMap`, `LevitAsyncMap`, `LevitAsyncMapEntry`), managed loops (`LevitLoopEngine`, `LevitLoopService`, `LevitLoopMixin`, `LevitLoopLifecycleMixin`), and timers (`LevitTimeMixin`, `LevitCountdown`). |
| `package:levit_flutter/tasks.dart` | Standalone `LevitTaskEngine`, `LevitTaskGroup`, isolate offload types (`LevitIsolateTaskContext`), caching, `LevitTaskMiddleware`, `LevitTaskTelemetry`, and `LevitTaskTracker`. |
| `package:levit_flutter/levit_testing.dart` | Default kit plus `LevitTestScope` and `closeScopeLifecycleInTest` for isolated overrides, async tracking, and awaited teardown inside `testWidgets`. |

---

## Core Flutter Patterns

### Scoped overlays & route lifetimes

- **Dialogs & bottom sheets:** Use `showLevitDialog` and `showLevitModalBottomSheet` so overlays inherit the caller's `LScope` (via `LScope.capture`) and resolve page-local dependencies through `context.levit.find`. Pass `awaitRemoval: true` when you want the returned future to complete only after the exit animation removes the overlay from the tree.
- **Route scopes:** Use `LRouteScope` / `LAsyncRouteScope` when route identity owns the lifetime and descendants react to `LRouteVisibility` (`current`, `covered`, `inactive`).

### Local widget state alongside Flutter `State`

For ephemeral UI state owned by one subtree, use `LStateBuilder` (inline) or `LevitStateMixin` (on a regular `StatefulWidget` that keeps vsync, keep-alive, restoration, or `didUpdateWidget`). Run `flutter run -t lib/local_state.dart` from `example/` to try both.

### Stable reactive & query observations

- `LWatch` and automatically watched views track each reactive source by object identity. Keep wrappers in stable owner fields (`late final orders = lxStream(() => repo.orders);`) rather than constructing new wrappers in getters.
- `LBuilder`, `LSelectorBuilder`, and `LStatusBuilder` accept any `LxReadable<T>`. Pass a `LevitAsyncMap` entry directly so mounted widgets stay connected across refreshes, and check `status.hasLastValue` (not `lastValue != null`) when `T` is nullable:

```dart
LStatusBuilder<List<Item>>(
  controller.queries.entry(search),
  onWaiting: (status) => status.hasLastValue
      ? ItemList(status.lastValue!)
      : const CircularProgressIndicator(),
  onError: (status) => Text('Refresh failed: ${status.error}'),
  onSuccess: ItemList.new,
);
```

- For `lxAsyncComputed`, pass `emitWaitingOnRecompute: true` to enter `LxWaiting` with the previous value retained on subsequent runs (first activation always enters `LxWaiting`).

### Borrowing `ValueListenable<T>` interop

Use `lxValueListenable(source)` once on your controller when a Flutter API expects a `ValueListenable<T>`:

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

The adapter subscribes lazily on first listener, unsubscribes when the last listener leaves, and never closes or mutates the borrowed source.

### Privacy in diagnostics

Construct private reactives with `isSensitive: true` (for example `token.lxVar(name: 'token', isSensitive: true)` or `.lxVarNullable(...)`) so initial creation events are redacted before any observer runs. Mark private tasks with `LevitTaskMetadata(sensitive: true)`. Explicit labels (`name`) remain visible.

---

## Companion Tooling & AI Workflow

Pair `levit_flutter` with Levit's first-party tools for a closed human + AI feedback loop (see the [AI-Assisted Workflow Guide](https://github.com/softilab/levit/blob/main/docs/using/AI_WORKFLOW.md)):

- [`levit_lints`](https://pub.dev/packages/levit_lints) — native Dart 3.10+ analyzer plugin with 12 lifecycle and widget-scoping rules.
- [`levit_mcp`](https://pub.dev/packages/levit_mcp) — app-read-only live runtime MCP server for AI coding agents.
- [`levit_devtools`](https://pub.dev/packages/levit_devtools) — read-only Flutter DevTools extension over Dart VM Service.
- [`levit_monitor`](https://pub.dev/packages/levit_monitor) — opt-in runtime telemetry, redaction, and custom transports.

---

## Guides & Compatibility

- [Getting Started](https://github.com/softilab/levit/blob/main/docs/using/ONBOARDING.md) · [AI-Assisted Workflow](https://github.com/softilab/levit/blob/main/docs/using/AI_WORKFLOW.md) · [Advanced Recipes](https://github.com/softilab/levit/blob/main/docs/using/ADVANCED.md) · [Adopting Incrementally](https://github.com/softilab/levit/blob/main/docs/using/ADOPTING.md) · [Upgrading](https://github.com/softilab/levit/blob/main/docs/using/UPGRADING.md)
- Runtime minimum: **Flutter 3.16.0+ (Dart 3.2.0+)**. Recommended for all Levit tools: **Flutter 3.38.1+ (Dart 3.10.0+)**. See [SDK Compatibility](https://github.com/softilab/levit/blob/main/docs/using/SDK_COMPATIBILITY.md).
