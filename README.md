# Levit

Choose what survives navigation in a Flutter app. Levit gives state and async work an owner you can inspect and test in Flutter or pure Dart.

[![Pub Version](https://img.shields.io/pub/v/levit_flutter)](https://pub.dev/packages/levit_flutter)
[![License: MIT](https://img.shields.io/badge/license-MIT-purple.svg)](https://opensource.org/licenses/MIT)
[![CodeFactor](https://www.codefactor.io/repository/github/softilab/levit/badge)](https://www.codefactor.io/repository/github/softilab/levit)
[![codecov](https://codecov.io/gh/atoumbre/levit/graph/badge.svg?token=AESOtS4YPg)](https://codecov.io/github/atoumbre/levit)

- **Scopes own their dependencies.** When a route, feature or subtree closes, its controllers, subscriptions and child scopes close with it, in reverse order, and cleanup is awaited.
- **Async work has an owner.** Controller tasks support conflict policies, cooperative cancellation, retries and isolate steps, and they drain before the controller's resources close.
- **Reactive reads are tracked.** Only the widgets and computed values that read a changed value update.
- **The same rules apply in pure Dart.** Services, CLIs and shared domain packages use the same scopes and controllers as Flutter UI.

## Install

```bash
# Flutter app
flutter pub add levit_flutter

# Pure Dart (CLI, server, or shared domain package)
dart pub add levit
```

The Flutter kit needs Flutter 3.16+ and the Dart kit needs Dart 3.2+. To use every Levit tool, including the analyzer plugin, start new apps on Flutter 3.38.1+ or Dart 3.10+. See [SDK compatibility](docs/SDK_COMPATIBILITY.md) for each package.

## Quick Start

### Flutter

```dart
import 'package:flutter/material.dart';
import 'package:levit_flutter/levit_flutter.dart';

class CounterController extends LevitController {
  final count = 0.lx;
  void increment() => count.value++;
}

class CounterPage extends StatelessWidget {
  const CounterPage({super.key});

  @override
  Widget build(BuildContext context) {
    return LScopedView.put(
      CounterController.new,
      builder: (context, controller) => Scaffold(
        body: Center(child: Text('Count: ${controller.count()}')),
        floatingActionButton: FloatingActionButton(
          onPressed: controller.increment,
          child: const Icon(Icons.add),
        ),
      ),
    );
  }
}

void main() {
  Levit.enableAutoLinking();
  runApp(const MaterialApp(home: CounterPage()));
}
```

`LScopedView.put` creates a scope for the page and registers the controller in it. When the page leaves the tree, the scope closes the controller and `count`. The builder rebuilds when a value it reads changes. On larger screens, set `autoWatch: false` and wrap only the changing parts in `LWatch`.

### Pure Dart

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

`Levit.enableAutoLinking()` links reactive values created in a controller's constructor or `onInit()` to that controller, in Flutter and pure Dart alike. Call it once at startup in both. Register other resources, such as timers, subscriptions and reactives created later, with `own(...)`.

Next, follow the [onboarding guide](docs/ONBOARDING.md). If you are coming from Riverpod, Bloc, or GetX, use the [migration guide](docs/MIGRATING.md). For structured tasks, queries and interop, see [advanced recipes](docs/ADVANCED.md).

## See It in a Real App: Leave an Inspection While Its Photos Are Processing

In Field Desk, leaving an inspection flushes its draft to local storage and releases the route’s subscriptions. The workspace owns the photo queue, so its jobs can finish after the page closes. These three captures follow work order FD-1042 through that transition.

| Inspection | Work orders |
| --- | --- |
| ![Inspection FD-1042 with the entered result “Checked by field inspector” highlighted](docs/images/inspection-draft.png) | ![Field Desk’s work-order list with “2 preparing” highlighted on FD-1042](docs/images/work-order-photos.png) |
| The inspection controller saves this result before the route closes. | Back on the list, both photos are still being prepared for the same order. |

![Levit DevTools Tasks with the photo queue’s group and a running photo execution highlighted](docs/images/photo-task.png)

The selected photo execution belongs to the queue’s task group. Its details show the native resize running inside that execution. [Run the Field Desk walkthrough](examples/field_desk/README.md)

### Try the teardown in Task Board

The smaller [save and upload example](examples/task_board/README.md#save-and-upload-workflow) puts two uploads under a screen-owned controller. Start **Save with attachments**, then cancel. The [teardown test](examples/task_board/test/save_upload_test.dart) holds an upload’s cleanup open and checks that the repository stays usable until the upload finishes unwinding.

The examples run from a clone of this repository. After the [development setup](CONTRIBUTING.md#development-setup), run:

```sh
cd examples/task_board
flutter test test/save_upload_test.dart
flutter run -d chrome -t lib/save_upload.dart
```

## What Makes Levit Different

Most stacks solve state, dependency injection, and widget rebuilds with separate tools.
That can work well for a while, but the seams show up when a codebase grows:

- state survives longer than the feature that created it
- dependencies can be resolved, but ownership is unclear
- rebuilds happen, but the triggering read is hard to trace
- pure Dart code and Flutter UI follow different lifecycle rules

Levit takes a different position: scope ownership, cleanup, and reactive propagation should belong to the same runtime model.

## Evidence

The proposition is not just conceptual. This repo includes:

- Cross-framework benchmarks under a shared harness: [`benchmarks/README.md`](./benchmarks/README.md), [`reports/benchmark_report.md`](./reports/benchmark_report.md) *(headless debug `flutter_test`)*, [`reports/release_benchmark_report.md`](./reports/release_benchmark_report.md) *(native macOS AOT release)*
- Stress tests for reactive, DI, and Flutter lifecycle behavior: [`stress_tests/README.md`](./stress_tests/README.md), [`reports/stress_test_report.md`](./reports/stress_test_report.md)
- Examples that show feature scopes, async patterns, and route ownership in practice: [`examples/`](./examples)

## Inspect and Check Your App

- [`levit_devtools`](packages/tools/levit_devtools/README.md) adds a read-only Flutter DevTools tab for scopes, reactives, tasks and diagnostics.
- [`levit_lints`](packages/tools/levit_lints/README.md) catches missing `super` calls, unawaited teardown and unowned resources in the analyzer.
- [`levit_mcp`](packages/tools/levit_mcp/README.md) lets AI coding agents inspect a running app, read-only.

## API Stability

Levit is in beta. The [stability policy](docs/STABILITY.md) lists which APIs are stable, which are experimental, and how breaking changes are announced.

## Which Package Should I Import?

| Goal | Package | Notes |
| :-- | :-- | :-- |
| Flutter application | [`levit_flutter`](./packages/kits/levit_flutter) | Recommended single import for Flutter apps (includes `tasks.dart` and `levit_testing.dart`). |
| Pure Dart application | [`levit`](./packages/kits/levit) | Recommended single import for CLI, server, and shared domain code (includes `tasks.dart` and `levit_testing.dart`). |
| Flutter bindings without the higher-level Flutter kit | [`levit_flutter_core`](./packages/core/levit_flutter_core) | Owns `LScope`, `LWatch`, `LView`, builders, and `ValueListenable` interop; re-exports `levit_dart_core`. |
| Core composition APIs only | [`levit_dart_core`](./packages/core/levit_dart_core) | Owns `Levit`, `LevitController`, `LevitStore`, and resource ownership contracts. |
| Task, query, loop, and timer utilities on Dart core | [`levit_dart`](./packages/kits/levit_dart) | Provides task mixins and retry policy by default, advanced orchestration and history through `tasks.dart`, and keyed queries, loops, and countdowns through `utilities.dart`. |
| Reactive primitives only | [`levit_reactive`](./packages/core/levit_reactive) | Owns `LxVar`, `LxComputed`, `LxFuture`, `LxStream`, `LxWorker`, and batch propagation. |
| Scoped DI & lifecycle only | [`levit_scope`](./packages/core/levit_scope) | Owns hierarchical `LevitScope`, aliases, factories, and deterministic LIFO disposal. |
| Runtime telemetry and diagnostics | [`levit_monitor`](./packages/core/levit_monitor) | Opt-in; add separately when you need redaction, snapshots, or event export. |
| Lifecycle & reactive analyzer rules | [`levit_lints`](./packages/tools/levit_lints) | Native Dart analyzer plugin (Dart 3.10+); no runtime dependency. |
| Flutter DevTools extension | [`levit_devtools`](./packages/tools/levit_devtools) | Read-only Flutter DevTools tab over Dart VM Service (zero server/token setup). |
| Live runtime MCP server | [`levit_mcp`](./packages/tools/levit_mcp) | Read-only stdio MCP server over authenticated loopback WebSockets (Dart 3.7+). |
| Agent authoring skill | [`skills/levit`](./skills/levit/SKILL.md) | Portable Agent Skill with Levit patterns and best practices. |

## Architecture Model

```mermaid
flowchart LR
  subgraph Recommended kits
    K1[levit]
    K2[levit_flutter]
  end

  subgraph Utility layer
    U1[levit_dart]
  end

  subgraph Composition
    C1[levit_dart_core]
    C2[levit_flutter_core]
    C3["levit_monitor (opt-in)"]
  end

  subgraph Foundations
    F1[levit_scope]
    F2[levit_reactive]
  end

  subgraph Tooling
    T1["levit_lints (opt-in)"]
    T2["levit_mcp (opt-in)"]
  end

  K1 --> U1
  K2 --> C2
  K2 --> U1
  U1 --> C1
  C2 --> C1
  C1 --> F1
  C1 --> F2
  C3 -.observes.-> F1
  C3 -.observes.-> F2
  T1 -.-> C1
  T2 -.inspects.-> C3
```

`levit_monitor` is intentionally separate from `levit` and `levit_flutter`; add it only when you need runtime telemetry.

## Testing Ownership & Cleanup

Both kits expose `levit_testing.dart` (`package:levit/levit_testing.dart` and `package:levit_flutter/levit_testing.dart`) with `LevitTestScope` for isolated store overrides, explicit async tracking (`track` / `settle`), and awaited teardown that surfaces cleanup errors:

```dart
final harness = LevitTestScope(
  overrides: [counterStore.overrideWith((ref) => ref.own(10.lx))],
);
addTearDown(harness.close);
```

See [docs/ONBOARDING.md](docs/ONBOARDING.md#step-5-test-your-feature) for both pure Dart and Flutter widget teardown tests.

## Middleware Lifecycle

Token-based registration is the canonical pattern:

- Use one stable token per concern.
- Re-register with the same token to replace behavior in place.
- Remove by token during feature teardown.

Reference docs:

- DI middleware lifecycle: [`packages/core/levit_scope/README.md`](./packages/core/levit_scope/README.md)
- Reactive middleware lifecycle: [`packages/core/levit_reactive/README.md`](./packages/core/levit_reactive/README.md)
- Unified facade lifecycle: [`packages/core/levit_dart_core/README.md`](./packages/core/levit_dart_core/README.md)

## Documentation Contract

- Inline DartDoc on public APIs is the authoritative API reference.
- Package READMEs document package scope, architecture role, and onboarding.
- This root README documents ecosystem-level architecture and adoption guidance.

The runtime stays independent of storage backends; persistence codecs,
storage adapters, and persistent task caches are intentionally kept outside
runtime dependencies. Native Flutter interoperability and runtime correctness
remain in this repository.

## For AI assistants

Agents and coding tools should start with [`AGENTS.md`](./AGENTS.md), then:

- [`LLM-Short.txt`](./LLM-Short.txt) — default quick reference for Levit patterns
- [`LLM.txt`](./LLM.txt) — full guidance for scopes, stores, async DI, and middleware

## Examples

Example applications live in [`examples/`](./examples):

- [Field Desk](./examples/field_desk) — local-first Flutter reference app and live inspector walkthrough.
- [`examples/task_board`](./examples/task_board)
- [`examples/async_catalog`](./examples/async_catalog)
- [`examples/route_scopes`](./examples/route_scopes)
- [`examples/scope_playground`](./examples/scope_playground)
- [`examples/nexus_studio`](./examples/nexus_studio)

## Contributing

```bash
melos bootstrap
melos test
```

See [`CONTRIBUTING.md`](./CONTRIBUTING.md) for workflow details.
