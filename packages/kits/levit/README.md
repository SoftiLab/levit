# levit

[![Pub Version](https://img.shields.io/pub/v/levit)](https://pub.dev/packages/levit)
[![Platforms](https://img.shields.io/badge/platforms-dart-blue)](https://pub.dev/packages/levit)
[![License: MIT](https://img.shields.io/badge/license-MIT-purple.svg)](https://opensource.org/licenses/MIT)
[![codecov](https://codecov.io/gh/softilab/levit/graph/badge.svg?token=O8WLU54V7O&flags=levit)](https://codecov.io/gh/softilab/levit)

**A readable, lifecycle-safe Dart runtime for servers, CLIs, and shared domain packages — with zero code generation.**

`levit` is the recommended single import for pure Dart applications. It brings the exact same scoped dependency lifetimes, fine-grained reactivity, and structured async tasks as [`levit_flutter`](https://pub.dev/packages/levit_flutter) with zero Flutter dependency. Runtime telemetry (`levit_monitor`) stays strictly opt-in.

---

## Quick Start

```yaml
dependencies:
  levit: ^0.4.0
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

Read reactives with `count()` (or `count.value`) and write with `count.value = next`. Reactive fields created in a controller constructor or `onInit()` close automatically when `scope.dispose()` runs, and `lx*` shorthands own lazy fields. Use `own(...)` for external disposables such as timers, stream subscriptions, and custom clients.

---

## Entry Points

| Entry point | Provides |
| :-- | :-- |
| `package:levit/levit.dart` | Scopes, controllers, stores, reactive state, `lx*` shorthands (`lxComputed`, `lxAsyncComputed`, `lxStream`, `lxFuture`), `LevitTasksMixin`, `LevitReactiveTasksMixin`, `LevitRetryPolicy`, and task outcome/cancellation/exception types. |
| `package:levit/utilities.dart` | Keyed async queries (`lxAsyncMap`, `LevitAsyncMap`, `LevitAsyncMapEntry`), managed loops (`LevitLoopEngine`, `LevitLoopService`, `LevitLoopMixin`), and timers (`LevitTimeMixin`, `LevitCountdown`). |
| `package:levit/tasks.dart` | Standalone `LevitTaskEngine`, `LevitTaskGroup`, isolate workers (`LevitIsolateTaskContext`), caching, `LevitTaskMiddleware`, `LevitTaskTelemetry`, and `LevitTaskTracker`. |
| `package:levit/levit_testing.dart` | Default kit plus `LevitTestScope` for isolated overrides, async tracking, and awaited teardown. |

---

## Diagnostic Privacy

Construct private reactives with `isSensitive: true` (for example `token.lxVar(name: 'token', isSensitive: true)` or `.lxVarNullable(...)`) so initial creation events are redacted before any observer runs. Mark private tasks with `LevitTaskMetadata(sensitive: true)`. Explicit labels (`name`) remain visible.

---

## Companion Tooling

- [`levit_lints`](https://pub.dev/packages/levit_lints) — native Dart 3.10+ analyzer plugin with 12 lifecycle and ownership rules.
- [`levit_mcp`](https://pub.dev/packages/levit_mcp) — app-read-only live runtime MCP server for AI coding agents.
- [`levit_devtools`](https://pub.dev/packages/levit_devtools) — read-only Dart VM Service inspector.
- [`levit_monitor`](https://pub.dev/packages/levit_monitor) — opt-in runtime telemetry, redaction, and custom transports.

---

## Guides & Compatibility

- [Getting Started](https://github.com/softilab/levit/blob/main/docs/using/ONBOARDING.md) · [AI-Assisted Workflow](https://github.com/softilab/levit/blob/main/docs/using/AI_WORKFLOW.md) · [Advanced Recipes](https://github.com/softilab/levit/blob/main/docs/using/ADVANCED.md) · [Upgrading](https://github.com/softilab/levit/blob/main/docs/using/UPGRADING.md)
- Runtime minimum: **Dart 3.2.0+**. Recommended for all Levit tools: **Dart 3.10.0+**. See [SDK Compatibility](https://github.com/softilab/levit/blob/main/docs/using/SDK_COMPATIBILITY.md).
