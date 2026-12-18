# Levit

**State, dependency lifetime, and cancellable async work in one runtime for Flutter and pure Dart—with zero code generation.**

[![Pub Version](https://img.shields.io/pub/v/levit_flutter)](https://pub.dev/packages/levit_flutter)
[![License: MIT](https://img.shields.io/badge/license-MIT-purple.svg)](https://opensource.org/licenses/MIT)
[![CodeFactor](https://www.codefactor.io/repository/github/softilab/levit/badge)](https://www.codefactor.io/repository/github/softilab/levit)
[![codecov](https://codecov.io/gh/softilab/levit/graph/badge.svg?token=O8WLU54V7O)](https://codecov.io/gh/softilab/levit)

---

## The Problem Levit Was Built to Solve

Levit started inside a real offline-first social shop management app—one with background photo uploads, offline/online sync, and isolate-based stock recomputation.

As the app grew, our hardest bugs were rarely about updating a variable on screen. They were **ownership and teardown bugs**:

- A user leaves a screen while a draft save or file upload is still running, and the cleanup races with a closing local database.
- Feature state silently stays alive in memory long after the flow that created it has closed.
- A small piece of state changes and triggers far more widget rebuilds than expected.
- Background jobs, retries, and isolate work live in ad hoc glue code disconnected from screen lifecycles.

Levit solves this by putting **scopes (who owns what), reactive state (what updates what), and managed async work (tasks and isolates)** into a single runtime—so every piece of state and every background job has a clear owner, and closing that owner drains work and cleans up resources in reverse order before moving on.

---

## How Levit Works (4 Building Blocks)

You only need four ideas to understand most Levit code:

1. **Reactive values (`.lx`)** — Wrap any value (like `0.lx` or `''.lx`) to make it observable. When you read it inside an `LWatch` widget, only that widget rebuilds when the value changes.
2. **Controllers (`LevitController`)** — Hold the state, derived values (`lxComputed`), streams (`lxStream`), and actions for a screen or feature. Reactive fields on a controller are tracked and closed automatically by default.
3. **Scopes (`LScope` / `LScopedView`)** — Define how long controllers and services live. Mount a scope for your app, a feature flow, or a single screen; when it leaves the widget tree, it drains active work and disposes everything it created.
4. **Managed tasks (`LevitTasksMixin`)** — Run async operations with built-in cancellation, double-tap protection, retries, and background isolates—all tied to the controller's lifetime so work unwinds cleanly before repositories close.

Everything works the same way in **pure Dart** (servers, CLIs, and shared domain packages) with no Flutter dependency required.

---

## Install

```bash
# Flutter app
flutter pub add levit_flutter

# Pure Dart (CLI, server, or shared domain package)
dart pub add levit
```

Runtime kits support **Flutter 3.16+ / Dart 3.2+**. To use all optional tools (including the native analyzer plugin), target **Flutter 3.38.1+ / Dart 3.10+**. See [SDK compatibility](docs/using/SDK_COMPATIBILITY.md).

---

## Quick Start

### 1. A screen with scoped reactive state (Flutter)

`LScopedView.put` creates a scope and controller for this page, and closes both when the page leaves the tree. Wrapping only the changing `Text` in `LWatch` (with `autoWatch: false`) keeps the rest of the `Scaffold` from rebuilding.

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

No `main()` setup or code generation is needed: `count` is linked to `CounterController` automatically, and `lxComputed` registers `doubled` for cleanup too.

### 2. Adding external resources, live streams, and cancellable saves

As a screen grows, use `own(...)` for external resources (like Flutter's `TextEditingController`, timers, or owned repositories), `lx*` shorthands for lazy streams/queries, and `LevitTasksMixin` for cancellable async actions:

```dart
class OrderEditorController extends LevitController with LevitTasksMixin {
  OrderEditorController(this.repo, this.orderId);
  final OrderRepository repo;
  final String orderId;

  // Reactive state (auto-linked) and external Flutter controller (owned):
  final draftNote = ''.lx;
  late final noteInput = own(TextEditingController());

  // Lazy stream and derived value owned by this controller:
  late final order = lxStream(() => repo.watchOrder(orderId));
  late final canSave = lxComputed(() => draftNote().trim().isNotEmpty);

  Future<void> save() async {
    try {
      await runDrop('save-order', (task) async {
        await repo.saveNote(orderId, draftNote(), cancelled: task.cancelled);
      });
    } on LevitTaskDroppedException {
      return; // Another tap already started this save.
    }
  }
}
```

A duplicate tap completes with `LevitTaskDroppedException`, which `save` handles locally.
When the route closes, the scope signals cancellation and waits for the original
save to finish cleanup before releasing owned resources. The caller can still
observe cancellation and genuine save errors.

### 3. Startup reactions and subscriptions with `onInit()`

The [catalog controller](packages/kits/levit_flutter/example/lib/catalog_sync.dart)
uses one task ID for initial load, search and refresh. Typing invalidates the
previous request immediately, even during the 300 ms debounce. A revision
distinguishes separate visits to the same query. Only the current request can
publish results or clear the loading indicator.

The controller automatically owns the worker created in `onInit()`. It uses
`own` for the external subscription and `LevitTimeMixin` for the typing timer.

```dart
import 'dart:async';

import 'package:levit_flutter/levit_flutter.dart';
import 'package:levit_flutter/utilities.dart';

/// A borrowed catalog. A search can finish after cancellation is requested.
abstract interface class CatalogRepository {
  /// Changes that may require a fresh read of the current query.
  Stream<({String label, bool hasUpdates})> get syncEvents;

  /// Returns matching names. Abort the transport on [cancelled] when supported.
  Future<List<String>> search(String text, {required Future<void> cancelled});
}

/// The latest query or refresh owns the results, loading state and error.
class CatalogSyncController extends LevitController
    with LevitTasksMixin, LevitTimeMixin {
  CatalogSyncController(this.repo);
  final CatalogRepository repo;

  final query = ''.lx;
  final items = <String>[].lx;
  final syncStatus = 'Synced'.lx;
  final loading = false.lx;
  final error = LxVar<String?>(null);
  int _revision = 0;

  @override
  void onInit() {
    super.onInit();
    LxWorker(query, (text) {
      final revision = ++_revision;
      taskEngine.cancel('catalog');
      debounce('typing', const Duration(milliseconds: 300), () {
        unawaited(_load(text, revision));
      });
    });
    own(repo.syncEvents.listen((event) {
      if (isClosed) return;
      syncStatus.value = event.label;
      if (event.hasUpdates) unawaited(refresh());
    }));
    unawaited(refresh());
  }

  /// Immediately refreshes the current query, superseding pending typing.
  Future<void> refresh() {
    cancelTimer('typing');
    return _load(query(), ++_revision);
  }

  Future<void> _load(String text, int revision) async {
    bool current() => !isClosed && revision == _revision;
    if (!current()) return;
    Levit.batch(() {
      loading.value = true;
      error.value = null;
    });
    if (!current()) return;
    List<String>? result;
    String? failure;
    try {
      result = await runLatestOrNull<List<String>>('catalog', (task) async {
        final List<String> names;
        try {
          names = await repo.search(text, cancelled: task.cancelled);
        } on Exception {
          task.throwIfCancelled();
          rethrow;
        }
        task.throwIfCancelled();
        return names;
      });
    } catch (e) {
      failure = e.toString();
    }
    if (!current()) return;
    Levit.batch(() {
      if (result != null) items.value = result;
      error.value = failure;
      loading.value = false;
    });
  }
}
```

### 4. The same model in pure Dart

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
  }); // Disposes the controller and its reactive state on exit.
}
```

Ready to build a full feature? Follow the step-by-step [Getting Started guide](docs/using/ONBOARDING.md) or browse [Advanced Recipes](docs/using/ADVANCED.md) (structured task groups, keyed query caching with `lxAsyncMap`, session switching, and isolate offloading).

---

## See It in a Real App: Leave a Screen While Work Keeps Running

In **[Field Desk](examples/field_desk/README.md)**—an offline-first macOS & Web reference app—leaving a work-order inspection flushes its draft to local storage and closes the route's subscriptions, while the **workspace-owned photo queue** keeps resizing and saving photos in native isolates.

| Inspection screen (route scope) | Work orders list (workspace scope) |
| --- | --- |
| ![Inspection FD-1042 with the entered result “Checked by field inspector” highlighted](docs/using/images/inspection-draft.png) | ![Field Desk’s work-order list with “2 preparing” highlighted on FD-1042](docs/using/images/work-order-photos.png) |
| Leaving flushes the draft and disposes route-local state. | Back on the list, both workspace-owned photo jobs keep running. |

![Levit DevTools Tasks with the photo queue’s group and a running photo execution highlighted](docs/using/images/photo-task.png)

*Levit DevTools showing the live photo task group, progress, and native resize isolate running inside that execution. [Run the Field Desk walkthrough →](examples/field_desk/README.md)*

To check cleanup, capture a baseline before opening the inspection and compare after leaving it. [DevTools Diagnostics](packages/tools/levit_devtools/README.md#compare-a-route-before-and-after-teardown) and the [MCP server](packages/tools/levit_mcp/README.md#compare-lifecycle-observations) show changes in listeners, factory instances, pending work and active isolates.

To try a smaller teardown workflow right away from a clone of this repo:

```bash
cd examples/task_board
flutter test test/save_upload_test.dart
flutter run -d chrome -t lib/save_upload.dart
```

---

## Developer Tooling Included

Levit ships first-party debugging, static checks, testing, and AI-agent tooling alongside the runtime:

- **Flutter DevTools tab ([`levit_devtools`](packages/tools/levit_devtools/README.md)):** Connects directly over Dart VM Service (no local server or port setup). Inspect live scopes, reactive values, dependency links, task groups, active isolates, conditional value watches, timeline events, and runtime diagnostics—read-only and redacted for sensitive fields (`isSensitive: true`).
- **Native Dart analyzer plugin ([`levit_lints`](packages/tools/levit_lints/README.md)):** 10 static rules (Dart 3.10+, zero runtime dependency) catching missing `super` lifecycle calls, unawaited teardown, lazy `late` `LxWorker` fields, unscoped raw dialogs/sheets, and global `Levit.find` calls inside widgets.
- **Testing harness (`levit_testing.dart`):** Included in both kits. `LevitTestScope` isolates each test in its own scope, supports typed overrides, and fails the test if async cleanup throws:

```dart
import 'package:levit/levit_testing.dart';

final harness = LevitTestScope(
  overrides: [counterStore.overrideWith((_) => 10.lx)],
);
addTearDown(harness.close);
```

- **AI coding assistant support ([`levit_mcp`](packages/tools/levit_mcp/README.md) & [`skills/levit`](skills/levit/SKILL.md)):** An app-read-only loopback MCP server so AI coding agents can inspect live scopes, reactive graphs, task trees, and inspector-local watches in running apps, paired with a portable Agent Skill and contributor references ([`docs/contributing/QUICK_REFERENCE.md`](docs/contributing/QUICK_REFERENCE.md), [`docs/contributing/ARCHITECTURE_AND_PATTERNS.md`](docs/contributing/ARCHITECTURE_AND_PATTERNS.md)).

---

## Packages

Most apps only need **one runtime kit** (`levit_flutter` or `levit`), plus whichever optional tools fit your workflow:

| Need | Package | Notes |
| :-- | :-- | :-- |
| **Flutter application** | [`levit_flutter`](packages/kits/levit_flutter) | Single import for Flutter widgets, scopes, reactivity, tasks, and `levit_testing.dart`. |
| **Pure Dart / shared domain** | [`levit`](packages/kits/levit) | Recommended single import for servers, CLIs, and shared pure-Dart packages (re-exports `levit_dart`). |
| **Flutter DevTools extension** | [`levit_devtools`](packages/tools/levit_devtools) | Optional read-only DevTools tab over Dart VM Service (Dart 3.4+). |
| **Analyzer rules** | [`levit_lints`](packages/tools/levit_lints) | Optional native Dart analyzer plugin with 12 rules (Dart 3.10+). |
| **Live MCP server** | [`levit_mcp`](packages/tools/levit_mcp) | Optional app-read-only stdio MCP server (with inspector-local watches) for AI agents (Dart 3.7+). |
| **Runtime telemetry** | [`levit_monitor`](packages/core/levit_monitor) | Opt-in redaction, snapshots, and custom transports (never bundled into kits). |
| **Agent authoring skill** | [`skills/levit`](skills/levit/SKILL.md) | Portable Agent Skill (agents start at [`AGENTS.md`](AGENTS.md)). |

<details>
<summary>Internal package architecture (for library authors & custom stacks)</summary>

Levit is layered into focused packages so pure-Dart apps never pull Flutter, production builds pay zero cost for diagnostics, and advanced users can compose lower-level primitives directly:

| Layer | Package | Responsibility |
| :-- | :-- | :-- |
| Foundations | [`levit_scope`](packages/core/levit_scope) | Hierarchical `LevitScope`, aliases, factories, and deterministic LIFO disposal. |
| Foundations | [`levit_reactive`](packages/core/levit_reactive) | `LxVar`, `LxComputed`, `LxFuture`, `LxStream`, `LxWorker`, collections, and batching. |
| Composition | [`levit_dart_core`](packages/core/levit_dart_core) | `Levit` facade, `LevitController`, `LevitStore`, auto-linking, and ownership contracts. |
| Composition | [`levit_flutter_core`](packages/core/levit_flutter_core) | `LScope`, `LWatch`, `LView`, `LScopedView`, `LRouteScope`, and `ValueListenable` interop. |
| Utility layer | [`levit_dart`](packages/kits/levit_dart) | Task engine, `LevitTaskGroup`, isolate offload, `LevitAsyncMap`, loops, and timers. |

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

**Design boundaries:**
- **Storage-agnostic runtime:** Persistence codecs, storage adapters, and persistent task caches stay outside core runtime dependencies.
- **Token-based middleware:** Register DI, state, and task middleware with one stable token per concern to replace in place and remove cleanly on teardown (see [`levit_scope`](packages/core/levit_scope/README.md), [`levit_reactive`](packages/core/levit_reactive/README.md), and [`levit_dart_core`](packages/core/levit_dart_core/README.md)).

</details>

---

## Examples, Documentation & Benchmarks

**Runnable examples ([`examples/`](examples/)):**
- **[Field Desk](examples/field_desk)** — Offline-first macOS & Web workspace with isolate photo processing, local DB persistence, and live DevTools/MCP walkthrough.
- **[Nexus Studio](examples/nexus_studio)** — Shared pure-Dart domain logic running across a Flutter client and Dart server.
- **[Task Board](examples/task_board)** — Cancellable multi-step save/upload workflows and teardown draining.
- **[Async Catalog](examples/async_catalog)** — Keyed query caching (`lxAsyncMap`), pagination, and optimistic rollback.
- **[Pocket Player](examples/pocket_player)** — Levit alongside Flutter `StatefulWidget`s: `LevitStateMixin` with tickers, keep-alive and `didUpdateWidget`, plus `LStateBuilder` for local UI state.
- **[Route Scopes](examples/route_scopes)** & **[Scope Playground](examples/scope_playground)** — Route-bound scopes, route visibility, serialized session replacement, [authenticated GoRouter deep links](examples/route_scopes/lib/academic_deep_link.dart), and [late responses across child switches](examples/scope_playground/lib/session_requests.dart).

**Documentation:**
- [Getting Started](docs/using/ONBOARDING.md) · [Advanced Recipes](docs/using/ADVANCED.md) · [Migrating from Other Stacks](docs/using/MIGRATING.md)
- [Upgrading Levit](docs/using/UPGRADING.md) · [API Stability](docs/using/STABILITY.md) · [SDK Compatibility](docs/using/SDK_COMPATIBILITY.md)

**Benchmarks & stress tests:**
- Comparative benchmark harness: [`performance/benchmarks/README.md`](performance/benchmarks/README.md) · [`performance/reports/benchmark_report.md`](performance/reports/benchmark_report.md) *(headless debug `flutter_test`)*
- Native macOS AOT release timings (diagnostics off vs. on): [`performance/reports/release_benchmark_report.md`](performance/reports/release_benchmark_report.md)
- Reactive, DI, and Flutter lifecycle stress tests: [`performance/stress_tests/README.md`](performance/stress_tests/README.md) · [`performance/reports/stress_test_report.md`](performance/reports/stress_test_report.md)

---

## Influences

Levit stands on the shoulders of ideas proven across Dart, Flutter, and other ecosystems:

- **Signals** (Solid, Preact Signals, Dart `signals`) — Fine-grained dependency tracking and glitch-free derived graphs (`lxComputed`, `LWatch`).
- **GetX** — Low-ceremony reactive syntax (`.lx`) and controller-centric feature ergonomics without code generation.
- **Riverpod & Provider** — Widget-tree dependency scoping (`LScope`, `context.levit`) and portable, overridable state recipes (`LevitStore`, `LevitTestScope`).
- **Structured Concurrency** (Trio, Kotlin Coroutines, Swift `TaskGroup`) — Scoped task groups (`LevitTaskGroup`), cooperative cancellation, inherited deadlines, and draining in-flight work before an owner closes.

---

## Beta Status & Contributing

Levit `0.3.0` is in **public beta**. [Upgrade all direct Levit dependencies
together](docs/using/UPGRADING.md#upgrading-to-levit-030). Since `0.2.0`,
`LWatch` and automatically watched views follow
the identity of each reactive object. If a getter creates a new wrapper on
every read, [move it to the controller](docs/using/UPGRADING.md#upgrading-to-levit-020)
to preserve its subscription across builds. See [API Stability](docs/using/STABILITY.md)
for the release policy.

If you try Levit on a feature or side project and hit a rough edge, a confusing error, or a lifecycle case we should handle better, please [open an issue](https://github.com/softilab/levit/issues/new).

```bash
melos bootstrap
melos run ci --no-select
```

See the [`docs/contributing/` hub](docs/contributing/README.md) (or [`CONTRIBUTING.md`](CONTRIBUTING.md)) for contributor workflow, testing, and documentation standards.
