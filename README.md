# Levit

Choose what survives navigation in a Flutter app. Levit gives state and async work an owner you can inspect and test in Flutter or pure Dart.

[![License: MIT](https://img.shields.io/badge/license-MIT-purple.svg)](https://opensource.org/licenses/MIT)
[![CodeFactor](https://www.codefactor.io/repository/github/atoumbre/levit/badge)](https://www.codefactor.io/repository/github/atoumbre/levit)
[![codecov](https://codecov.io/gh/atoumbre/levit/graph/badge.svg?token=AESOtS4YPg)](https://codecov.io/github/atoumbre/levit)

## Leave an inspection while its photos are processing

In Field Desk, leaving an inspection flushes its draft to local storage and releases the route’s subscriptions. The workspace owns the photo queue, so its jobs can finish after the page closes. These three captures follow work order FD-1042 through that transition.

| Inspection | Work orders |
| --- | --- |
| ![Inspection FD-1042 with the entered result “Checked by field inspector” highlighted](docs/images/inspection-draft.png) | ![Field Desk’s work-order list with “2 preparing” highlighted on FD-1042](docs/images/work-order-photos.png) |
| The inspection controller saves this result before the route closes. | Back on the list, both photos are still being prepared for the same order. |

![Levit DevTools Tasks with the photo queue’s group and a running photo execution highlighted](docs/images/photo-task.png)

The selected photo execution belongs to the queue’s task group. Its details show the native resize running inside that execution. [Run the Field Desk walkthrough](examples/field_desk/README.md)

### Try the teardown in Task Board

The smaller [save and upload example](examples/task_board/README.md#save-and-upload-workflow) puts two uploads under a screen-owned controller. Start **Save with attachments**, then cancel. The [teardown test](examples/task_board/test/save_upload_test.dart) holds an upload’s cleanup open and checks that the repository stays usable until the upload finishes unwinding.

From the root of the **0.1.0 preview checkout**, use FVM to select the pinned SDK and bootstrap the local packages. Then run the example in Chrome.

```sh
fvm install
export PATH="$PWD/.fvm/flutter_sdk/bin:$PATH"
dart pub get
dart run melos bootstrap
cd examples/task_board
flutter test test/save_upload_test.dart
flutter run -d chrome -t lib/save_upload.dart
```

## Installation

**Checkout preview (0.1.0).** The examples above use the packages in this repository. To try the [DevTools quick start](packages/tools/levit_devtools/README.md#inspect-a-flutter-task) in your own Flutter app, run `dart run melos run build:devtools` from the bootstrapped repository root. Add the three dependencies shown in the quick start to your app. If your app and the `levit` checkout are sibling directories, merge the following into the app’s `pubspec_overrides.yaml`, then run `flutter pub get`. Adjust the paths for a different checkout location.

<details>
<summary>Local overrides for the Flutter kit and DevTools</summary>

```yaml
dependency_overrides:
  levit_flutter:
    path: ../levit/packages/kits/levit_flutter
  levit_dart:
    path: ../levit/packages/kits/levit_dart
  levit_flutter_core:
    path: ../levit/packages/core/levit_flutter_core
  levit_dart_core:
    path: ../levit/packages/core/levit_dart_core
  levit_scope:
    path: ../levit/packages/core/levit_scope
  levit_reactive:
    path: ../levit/packages/core/levit_reactive
  levit_monitor:
    path: ../levit/packages/core/levit_monitor
  levit_devtools:
    path: ../levit/packages/tools/levit_devtools
```

</details>

**Hosted release.** Install the currently published kit with `flutter pub add levit_flutter` for Flutter or `dart pub add levit` for pure Dart. The examples on this branch target the 0.1.0 checkout. Check the available versions on pub.dev. [Flutter kit](https://pub.dev/packages/levit_flutter) · [Dart kit](https://pub.dev/packages/levit)

## SDK compatibility

| What you want to do | Minimum SDK | Why |
| --- | --- | --- |
| Use `levit` in a pure Dart app | Dart 3.2.0 | The reactive runtime uses Dart 3.2’s type promotion for private final fields. |
| Use `levit_flutter` in a Flutter app | Flutter 3.16.0 | It bundles Dart 3.2.0 and provides the bottom-sheet sizing API the Flutter kit uses. |
| Build the DevTools extension UI on its own | Flutter 3.22.0 | It provides the Material surface colors the UI uses and bundles Dart 3.4.0 for `levit_monitor`. |
| Start a new app with all Levit tools (recommended) | **Dart 3.10.0** for pure Dart apps or **Flutter 3.38.1** for Flutter apps | The `levit_lints` plugin requires Dart 3.10.0. Flutter 3.38.1 is the first stable Flutter release to bundle stable Dart 3.10.0. |
| Run all repository checks | **Flutter 3.38.1** | The workspace runs Flutter tests and loads `levit_lints` with Flutter’s bundled Dart SDK. |

### Minimums by package

| Package | Minimum Dart | Minimum Flutter | What sets the minimum |
| --- | --- | --- | --- |
| `levit_scope` | 3.0.0 | — | Uses Dart 3 class modifiers, including `final class` and `abstract interface class`. |
| `levit_reactive`, `levit_dart_core`, `levit_dart`, `levit` | 3.2.0 | — | The reactive runtime uses type promotion of private final fields. The core and kits depend on it. |
| `levit_flutter_core`, `levit_flutter` | 3.2.0 | 3.16.0 | Flutter 3.16 bundles Dart 3.2 and provides the bottom-sheet sizing API exposed by the Flutter kit. |
| `levit_monitor`, `levit_devtools` | 3.4.0 | — | The monitor uses `JSAny.isA` in its browser WebSocket connector. The DevTools transport depends on the monitor. |
| [`levit_devtools_extension`](./packages/tools/levit_devtools/levit_devtools_extension) (building the bundled UI) | 3.4.0 | 3.22.0 | The UI uses the monitor and Material surface-container colors. |
| `levit_mcp` | 3.7.0 | — | Its `dart_mcp` dependency requires Dart 3.7. |
| `levit_lints` | 3.10.0 | — | Native analyzer plugins require Dart 3.10. Flutter apps using the plugin need Flutter 3.38.1+. |

## Start with scopes → owners → state → widgets

Choose the lifetime first,
register its owner, keep state on that owner, then observe it from focused widgets.
Follow the [onboarding guide](docs/ONBOARDING.md), the
[migration guide](docs/MIGRATING.md) (coming from Riverpod, Bloc, or GetX), and
use [advanced helpers](docs/ADVANCED.md) when needed.

## Quick Start

### Pure Dart

```dart
import 'package:levit/levit.dart';

class CounterController extends LevitController {
  final count = 0.lx;
  @override
  void onInit() {
    super.onInit();
    own(count);
  }
  void increment() => count.value++;
}

Future<void> main() async {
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
      autoWatch: false,
      builder: (context, controller) => Scaffold(
        body: Center(
          child: LWatch(() => Text('Count: ${controller.count()}')),
        ),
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
