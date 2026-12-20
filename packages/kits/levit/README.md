# levit

[![Pub Version](https://img.shields.io/pub/v/levit)](https://pub.dev/packages/levit)
[![Platforms](https://img.shields.io/badge/platforms-dart-blue)](https://pub.dev/packages/levit)
[![License: MIT](https://img.shields.io/badge/license-MIT-purple.svg)](https://opensource.org/licenses/MIT)
[![codecov](https://codecov.io/gh/softilab/levit/graph/badge.svg?token=O8WLU54V7O&flags=levit)](https://codecov.io/gh/softilab/levit)

## Purpose & Scope

**Scoped dependency lifetime, fine-grained reactivity, and cancellable async work for pure Dart—with zero code generation.**

`levit` is the recommended single import for pure Dart applications (CLI tools,
servers, background workers, and shared domain packages). It provides the same
runtime model as [`levit_flutter`](https://pub.dev/packages/levit_flutter) with
no Flutter dependency. Runtime telemetry (`levit_monitor`) stays opt-in.

## What's Included

| Entry point | Provides |
| :-- | :-- |
| `package:levit/levit.dart` | Scopes, controllers, stores, reactive state, `lx*` shorthands (`lxComputed`, `lxAsyncComputed`, `lxStream`, `lxFuture`), `LevitTasksMixin`, `LevitReactiveTasksMixin`, `LevitRetryPolicy`, and task outcome/cancellation/exception types (`LevitTaskResult`, `LevitTaskCancellationKind`, `LevitTaskCancelledException`, `LevitTaskConflictException`, `LevitTaskDroppedException`, `LevitTaskSupersededException`, `LevitTaskQueueFullException`). |
| `package:levit/utilities.dart` | Keyed queries (`lxAsyncMap`, `LevitAsyncMap`, `LevitAsyncMapEntry`), managed loops (`LevitLoopEngine`, `LevitLoopService`, `LevitLoopMixin`), and timers (`LevitTimeMixin`, `LevitCountdown`). |
| `package:levit/tasks.dart` | Standalone `LevitTaskEngine`, groups, isolates, caching, middleware, telemetry, and history (`LevitTaskTracker`, `LevitTaskExecutionSummary`). |
| `package:levit/levit_testing.dart` | Default kit plus `LevitTestScope` for isolated overrides, async tracking, and awaited teardown. |

## Getting Started

```yaml
dependencies:
  levit: ^0.3.1
```

```dart
import 'package:levit/levit.dart';

class CounterController extends LevitController {
  final count = 0.lx;
  late final doubled = lxComputed(() => count() * 2);

  void increment() => count.value++;
}

Future<void> main() async {
  final scope = Levit.createScope('app');

  try {
    final controller = scope.put(CounterController.new);
    controller.increment();
    print('${controller.count()} × 2 = ${controller.doubled()}');
  } finally {
    await scope.dispose();
  }
}
```

Auto-linking is enabled by default—reactive fields created in a controller's
constructor or `onInit()` (and inside `LevitStore` builders) close automatically
when `scope.dispose()` runs, and `lx*` shorthands own lazy fields. Reserve
`own(...)` for external disposables such as timers, stream subscriptions, and
custom clients.

For `lxAsyncComputed`, set `emitWaitingOnRecompute: true` to enter
`LxWaiting` on refresh while retaining the previous value. First activation
always enters `LxWaiting`. Replace `showWaiting` before 0.4.0. See the
[0.3.1 upgrade guide](https://github.com/softilab/levit/blob/main/docs/using/UPGRADING.md#upgrading-to-levit-031)
if you override this helper.

## Companion Tooling

- [`levit_lints`](https://pub.dev/packages/levit_lints) — native Dart 3.10+ analyzer plugin with 12 lifecycle and ownership rules.
- [`levit_devtools`](https://pub.dev/packages/levit_devtools) — read-only Dart VM Service inspector.
- [`levit_mcp`](https://pub.dev/packages/levit_mcp) — read-only live runtime MCP server for AI coding agents.
- [`levit_monitor`](https://pub.dev/packages/levit_monitor) — opt-in runtime telemetry, redaction, and custom transports.

## Design Principles

- **Zero-surprise aggregation:** one import, unchanged underlying APIs.
- **Pure Dart boundary:** no Flutter dependency.
- **Production default:** built for shared domain logic, CLIs, and backend services.

Continue with [Getting Started](https://github.com/softilab/levit/blob/main/docs/using/ONBOARDING.md) and
[Advanced Recipes](https://github.com/softilab/levit/blob/main/docs/using/ADVANCED.md). The runtime requires Dart 3.2.0+. We recommend Dart 3.10.0+ for new apps using all Levit tools.

## Diagnostic privacy

Use `value.lxVar(name: 'label', isSensitive: true)` to set metadata before
synchronous observers run. Use `.lxVarNullable(...)` for nullable state.
Reactive constructors and controller/store shorthands accept the same options. Explicit names
remain visible. Use `LevitTaskMetadata(sensitive: true)` for private task
keys and reattach the telemetry bridge when the user session changes.
