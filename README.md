# Levit

**A readable, lifecycle-safe Flutter and Dart runtime built for AI-assisted teams and complex apps — with zero code generation.**

[![Pub Version](https://img.shields.io/pub/v/levit_flutter)](https://pub.dev/packages/levit_flutter)
[![License: MIT](https://img.shields.io/badge/license-MIT-purple.svg)](https://opensource.org/licenses/MIT)
[![CodeFactor](https://www.codefactor.io/repository/github/softilab/levit/badge)](https://www.codefactor.io/repository/github/softilab/levit)
[![codecov](https://codecov.io/gh/softilab/levit/graph/badge.svg?token=O8WLU54V7O)](https://codecov.io/gh/softilab/levit)

---

## Why Levit

Modern Flutter teams — especially **AI-assisted teams** and teams shipping **complex, async-heavy apps** — spend far more time reviewing, debugging, and maintaining state lifetimes than typing boilerplate.

Levit brings **scoped ownership**, **fine-grained reactivity**, **structured async concurrency**, and **first-party static + live observability** into one cohesive runtime:

1. **Code humans and AI can actually read.** Plain Dart classes, zero generated `.g.dart` files, zero `build_runner` loops, and explicit ownership boundaries. Every PR diff shows who owns state, when it closes, and what rebuilds.
2. **Closed-loop AI-assisted development.** Pair the portable [Agent Skill](skills/levit/SKILL.md) with native edit-time analyzer rules ([`levit_lints`](packages/tools/levit_lints/README.md)), deterministic tests (`LevitTestScope`), and live app-read-only inspection ([`levit_mcp`](packages/tools/levit_mcp/README.md) & [`levit_devtools`](packages/tools/levit_devtools/README.md)) so both humans and agents verify running state and lifecycle cleanup directly.
3. **Built for complex production apps.** Hierarchical scopes drain active tasks, isolates, streams, and resources in reverse dependency order before closing — preventing leaked subscriptions, stale post-navigation writes, and background race conditions.

Everything runs with the same semantics in **pure Dart** (servers, CLIs, and shared domain packages) with no Flutter dependency required.

---

## Install

```bash
# Flutter app
flutter pub add levit_flutter

# Pure Dart (CLI, server, or shared domain package)
dart pub add levit
```

Runtime kits support **Flutter 3.16+ / Dart 3.2+**. For new apps using all Levit tools (including the native Dart analyzer plugin), use **Flutter 3.38.1+ / Dart 3.10+**. See [SDK Compatibility](docs/using/SDK_COMPATIBILITY.md).

---

## Readable Code by Default

### 1. Scoped reactive screen (Flutter)

`LScopedView.put` creates a scope and controller for this page and closes both when the page leaves the tree. Wrapping only the dynamic `Text` in `LWatch` (with `autoWatch: false`) keeps the surrounding `Scaffold` out of rebuilds.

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

Read reactives with `count()` (or `count.value`) and write with `count.value = next`. Reactive fields created on a `LevitController` are linked and disposed automatically; `lxComputed` registers `doubled` for cleanup too.

### 2. Async work tied to screen lifetimes

Express double-tap protection, cooperative cancellation, and reactive search queries directly in plain Dart:

```dart
import 'package:levit_flutter/levit_flutter.dart';

class NoteController extends LevitController with LevitTasksMixin {
  NoteController(this.writeNote);
  final Future<void> Function(String text, Future<void> cancelled) writeNote;

  final draft = ''.lx;

  Future<void> save() async {
    final text = draft();
    try {
      await runDrop('save', (task) => writeNote(text, task.cancelled));
    } on LevitTaskDroppedException {
      return; // A save is already running.
    }
  }
}
```

When the screen closes, Levit signals `task.cancelled` and drains active cleanup before closing repositories or owned resources.

For reactive async queries driven by user input, derive an `LxAsyncComputed` and render it with [`LStatusBuilder`](docs/using/ONBOARDING.md#step-4-load-async-data-cleanly):

```dart
class SearchController extends LevitController {
  SearchController(this.search);
  final Future<List<String>> Function(String text) search;

  final query = ''.lx;
  late final results = lxAsyncComputed(
    () => search(query()),
    emitWaitingOnRecompute: true,
  );

  void setQuery(String text) => query.value = text;
}
```

### 3. The exact same model in pure Dart

```dart
import 'package:levit/levit.dart';

class SyncController extends LevitController {
  final synced = 0.lx;
  void record() => synced.value++;
}

Future<void> main() async {
  await Levit.runInScope(() {
    final sync = Levit.put(SyncController.new);
    sync.record();
    print('Synced: ${sync.synced()}');
  }); // Drains and disposes the controller and its reactive state on exit.
}
```

---

## Built for AI-Assisted Flutter Workflows

Levit turns AI-assisted coding into a tight, verifiable feedback loop — see the full [AI-Assisted Workflow Guide](docs/using/AI_WORKFLOW.md):

| Stage | Tool | What It Guarantees |
| :-- | :-- | :-- |
| **1. Author** | [`skills/levit`](skills/levit/SKILL.md) + zero codegen | Agents follow idiomatic, readable Dart with clear scope ownership and no `build_runner` wait cycles. |
| **2. Guard at edit time** | [`levit_lints`](packages/tools/levit_lints/README.md) | 12 native Dart analyzer rules catch unowned resources, global widget lookups, dropped teardown futures, `void`-inferred `put`, and unscoped dialogs immediately. |
| **3. Verify in tests** | `levit_testing.dart` (`LevitTestScope`) | Isolated scopes, typed overrides, real `settle()`, and awaited teardown that fails tests on cleanup errors. |
| **4. Inspect live state** | [`levit_mcp`](packages/tools/levit_mcp/README.md) & [`levit_devtools`](packages/tools/levit_devtools/README.md) | App-read-only inspection of live scopes, reactive graphs, task trees, conditional watches, and before/after leak baselines (`capture_baseline` → `compare_snapshot`) with automatic `isSensitive` redaction. |

---

## See It in a Complex App: Field Desk

In **[Field Desk](examples/field_desk/README.md)** — an offline-first macOS & Web reference app — leaving a work-order inspection flushes its draft to local storage and closes route-local subscriptions, while the **workspace-owned photo queue** continues resizing and saving photos in native isolates.

| Inspection screen (route scope) | Work orders list (workspace scope) |
| --- | --- |
| ![Inspection FD-1042 with the entered result “Checked by field inspector” highlighted](docs/using/images/inspection-draft.png) | ![Field Desk’s work-order list with “2 preparing” highlighted on FD-1042](docs/using/images/work-order-photos.png) |
| Leaving flushes the draft and disposes route-local state. | Back on the list, both workspace-owned photo jobs keep running. |

![Levit DevTools Tasks with the photo queue’s group and a running photo execution highlighted](docs/using/images/photo-task.png)

*Levit DevTools showing the live photo task group, progress, and native resize isolate running inside that execution. [Run the Field Desk walkthrough →](examples/field_desk/README.md)*

To verify cleanup after a route closes, capture a baseline before opening the screen and compare after leaving in [DevTools Diagnostics](packages/tools/levit_devtools/README.md#compare-a-route-before-and-after-teardown) or via [`levit_mcp`](packages/tools/levit_mcp/README.md#compare-lifecycle-observations).

---

## Packages

Most teams install **one runtime kit** plus the optional tools that fit their workflow:

| Need | Package | Notes |
| :-- | :-- | :-- |
| **Flutter application** | [`levit_flutter`](packages/kits/levit_flutter/README.md) | Single import for Flutter widgets, scopes, reactivity, tasks, and `levit_testing.dart`. |
| **Pure Dart / shared domain** | [`levit`](packages/kits/levit/README.md) | Single import for servers, CLIs, and shared pure-Dart packages. |
| **Native analyzer rules** | [`levit_lints`](packages/tools/levit_lints/README.md) | Native Dart 3.10+ analyzer plugin with 12 lifecycle and scoping rules (zero runtime dependency). |
| **Live MCP server** | [`levit_mcp`](packages/tools/levit_mcp/README.md) | App-read-only stdio MCP server with inspector-local watches and lifecycle baselines (Dart 3.7+). |
| **Flutter DevTools tab** | [`levit_devtools`](packages/tools/levit_devtools/README.md) | Read-only DevTools extension over Dart VM Service — no local port setup required (Dart 3.4+). |
| **Runtime telemetry** | [`levit_monitor`](packages/core/levit_monitor/README.md) | Opt-in redaction, snapshots, and custom transports (never bundled into runtime kits). |
| **Agent authoring skill** | [`skills/levit`](skills/levit/SKILL.md) | Portable Agent Skill for AI coding assistants. |

<details>
<summary>Internal package architecture (for library authors & custom stacks)</summary>

Levit is layered into focused packages with zero third-party dependencies in the reactive and scope foundations, so pure-Dart apps never pull Flutter and production builds pay zero cost for diagnostics:

| Layer | Package | Responsibility |
| :-- | :-- | :-- |
| Foundations | [`levit_scope`](packages/core/levit_scope/README.md) | Hierarchical `LevitScope`, aliases, factories, and deterministic LIFO disposal. |
| Foundations | [`levit_reactive`](packages/core/levit_reactive/README.md) | Glitch-free `LxVar`, `LxComputed`, `LxFuture`, `LxStream`, `LxWorker`, per-entry collections, and batching. |
| Composition | [`levit_dart_core`](packages/core/levit_dart_core/README.md) | `Levit` facade, `LevitController`, `LevitStore`, auto-linking, and ownership contracts. |
| Composition | [`levit_flutter_core`](packages/core/levit_flutter_core/README.md) | `LScope`, `LWatch`, `LView`, `LScopedView`, `LRouteScope`, `LStateBuilder`, `LevitStateMixin`, and `ValueListenable` interop. |
| Utility layer | [`levit_dart`](packages/kits/levit_dart/README.md) | `LevitTaskEngine`, `LevitTaskGroup`, isolate offload, `LevitAsyncMap`, loops, and timers. |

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
    T2["levit_devtools (opt-in)"]
    T3["levit_mcp (opt-in)"]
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
  T1 -.checks.-> C1
  T2 -.inspects.-> C3
  T3 -.inspects.-> C3
```

</details>

---

## Documentation, Examples & Benchmarks

**User Guides:**
- [Getting Started](docs/using/ONBOARDING.md) — progressive tutorial from first screen to production app startup
- [AI-Assisted Workflow](docs/using/AI_WORKFLOW.md) — Skill, `levit_lints`, `LevitTestScope`, `levit_mcp`, and `levit_devtools` end to end
- [Advanced Recipes](docs/using/ADVANCED.md) — structured tasks, isolates, keyed caches, session switching, and performance tuning
- [Adopting Levit Incrementally](docs/using/ADOPTING.md) — add Levit to one feature or route inside an existing app
- [Upgrading Levit](docs/using/UPGRADING.md) · [API Stability](docs/using/STABILITY.md) · [SDK Compatibility](docs/using/SDK_COMPATIBILITY.md)

**Runnable Examples ([`examples/`](examples/README.md)):**
- **[Field Desk](examples/field_desk/README.md)** — offline-first macOS & Web workspace with isolate photo processing, local DB persistence, and live DevTools/MCP walkthrough
- **[Nexus Studio](examples/nexus_studio/README.md)** — shared pure-Dart domain logic across a Flutter client and Dart server
- **[Task Board](examples/task_board/README.md)** — cancellable save/upload task groups and awaited repository cleanup
- **[Async Catalog](examples/async_catalog/README.md)** — keyed query caching (`lxAsyncMap`), append pagination, and optimistic rollback
- **[Pocket Player](examples/pocket_player/README.md)** — Levit alongside Flutter `StatefulWidget`s (`LevitStateMixin` + `LStateBuilder`)
- **[Route Scopes](examples/route_scopes/README.md)** & **[Scope Playground](examples/scope_playground/README.md)** — route lifetimes, GoRouter deep links, serialized session replacement, and stale-response guards

**Benchmarks & Stress Tests:**
- Benchmark harness & reports: [`performance/benchmarks/README.md`](performance/benchmarks/README.md) · [`performance/reports/benchmark_report.md`](performance/reports/benchmark_report.md) · [`performance/reports/release_benchmark_report.md`](performance/reports/release_benchmark_report.md)
- Stress tests: [`performance/stress_tests/README.md`](performance/stress_tests/README.md) · [`performance/reports/stress_test_report.md`](performance/reports/stress_test_report.md)

---

## Beta Status & Contributing

Levit `0.4.0` is in **public beta**. Update all direct Levit dependencies together when upgrading (see [Upgrading Levit](docs/using/UPGRADING.md) and [API Stability](docs/using/STABILITY.md)).

If you hit a rough edge, confusing error, or lifecycle scenario we should handle better, please [open an issue](https://github.com/softilab/levit/issues/new).

```bash
melos bootstrap
melos run ci --no-select
```

See the [`docs/contributing/` hub](docs/contributing/README.md) (or [`CONTRIBUTING.md`](CONTRIBUTING.md)) for contributor workflow, testing, and documentation standards.
