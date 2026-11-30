# levit

[![Pub Version](https://img.shields.io/pub/v/levit)](https://pub.dev/packages/levit)
[![Platforms](https://img.shields.io/badge/platforms-dart-blue)](https://pub.dev/packages/levit)
[![License: MIT](https://img.shields.io/badge/license-MIT-purple.svg)](https://opensource.org/licenses/MIT)
[![codecov](https://codecov.io/gh/atoumbre/levit/graph/badge.svg?token=AESOtS4YPg&flags=levit)](https://codecov.io/github/atoumbre/levit)

## Purpose & Scope

`levit` is the recommended single import for pure Dart applications (CLI tools,
servers, background workers, and shared domain packages).

It re-exports the complete Dart-side Levit stack without redefining runtime
semantics. Add `levit_monitor` separately when you need runtime telemetry; the
kit keeps observability opt-in.

## What's Included

| Entry point | Provides |
| :-- | :-- |
| `package:levit/levit.dart` | Scopes, controllers, stores, reactive state, `LevitTasksMixin`, `LevitReactiveTasksMixin`, and `LevitRetryPolicy`. |
| `package:levit/utilities.dart` | Keyed queries (`LevitAsyncMap`, `LevitAsyncMapEntry`), managed loops (`LevitLoopEngine`, `LevitLoopService`, `LevitLoopMixin`), and timers (`LevitTimeMixin`, `LevitCountdown`). |
| `package:levit/tasks.dart` | Standalone `LevitTaskEngine`, groups, isolates, caching, middleware, telemetry, and history (`LevitTaskTracker`, `LevitTaskExecutionSummary`). |
| `package:levit/levit_testing.dart` | Default kit plus `LevitTestScope` for isolated overrides, async tracking, and awaited teardown. |

## Getting Started

```yaml
dependencies:
  levit: ^0.1.0
```

```dart
import 'package:levit/levit.dart';

class CounterController extends LevitController {
  final count = 0.lx;
  void increment() => count.value++;
}

Future<void> main() async {
  Levit.enableAutoLinking();
  final scope = Levit.createScope('app');

  try {
    final controller = scope.put(CounterController.new);
    controller.increment();
    print(controller.count.value);
  } finally {
    await scope.dispose();
  }
}
```

`Levit.enableAutoLinking()` links reactive values created in a controller's
constructor or `onInit()` to that controller, so `scope.dispose()` closes
`count`. Call it once at startup. Register timers, subscriptions and reactives
created later with `own(...)`.

## Design Principles

- **Zero-surprise aggregation:** one import, unchanged underlying APIs.
- **Pure Dart boundary:** no Flutter dependency.
- **Production default:** built for shared domain logic, CLIs, and backend services.

Continue with [ownership-first onboarding](https://github.com/softilab/levit/blob/main/docs/ONBOARDING.md) and
[advanced helpers](https://github.com/softilab/levit/blob/main/docs/ADVANCED.md). The runtime requires Dart 3.2.0+. We recommend Dart 3.10.0+ for new apps using all Levit tools.
