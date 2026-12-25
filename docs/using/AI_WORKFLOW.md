# AI-Assisted Flutter Workflow with Levit

AI coding assistants write code quickly — the real bottleneck is **reviewing diffs, catching subtle lifecycle bugs before they ship, and verifying what a running app is actually doing**.

Levit is designed around a closed, four-stage engineering loop that makes Flutter codebases legible to humans and verifiable by coding agents without code generation.

---

## Why Levit Works Well with AI Coding Agents

1. **Zero codegen, zero `build_runner` stalls:** Every controller, scope, computed value, and task is plain Dart. Agents edit code and run `dart analyze` or `flutter test` immediately without waiting on generated `.g.dart` files.
2. **Readable, local behavior:** Ownership (`LScope`, `LRouteScope`, `own(...)`), rebuild boundaries (`LWatch`, `LStatusBuilder`), and async conflict policies (`runDrop`, `runLatest`, `runQueued`) appear right where the feature lives — keeping context windows focused and PR reviews fast.
3. **Edit-time compiler guardrails:** [`levit_lints`](../../packages/tools/levit_lints/README.md) runs inside the native Dart analyzer (Dart 3.10+) and flags the exact lifecycle and scoping mistakes agents commonly introduce.
4. **Live runtime eyes (`levit_mcp`):** Instead of guessing from print statements, agents inspect live scopes, reactive dependency graphs, task execution histories, conditional watches, and before/after lifecycle leak diffs over an app-read-only MCP server.

---

## 5-Minute Team Setup

### 1. Install the runtime kit

```bash
flutter pub add levit_flutter
```

*(For pure Dart packages, use `dart pub add levit`.)*

### 2. Give your agent the Levit Skill

Install or reference [`skills/levit`](../../skills/levit/SKILL.md) in your AI coding assistant so the agent starts with Levit's canonical idioms, ownership rules, and MCP investigation playbooks.

### 3. Enable native edit-time lints (`levit_lints`)

Requires Dart 3.10+ (Flutter 3.38.1+). Add the plugin to your root `analysis_options.yaml` — no runtime dependency or separate lint runner is required:

```yaml
plugins:
  levit_lints:
    version: ^0.4.0
    diagnostics:
      await_levit_lifecycle: true
      avoid_global_levit_in_widgets: true
      discarded_levit_future: true
      must_call_super_levit_lifecycle: true
      unowned_levit_resource: true
      avoid_late_lx_worker: true
      avoid_plain_lx_status_fields: true
      avoid_preconstructed_levit_put: true
      avoid_void_levit_put: true
      avoid_redundant_outer_lwatch: true
      avoid_unscoped_overlay: true
      avoid_inline_reactive_in_builder: true
```

See [`packages/tools/levit_lints/README.md`](../../packages/tools/levit_lints/README.md) for the full 12-rule catalog and the Flutter CI activation check.

### 4. Connect live runtime inspection (`levit_mcp` + `levit_devtools`)

Activate the MCP server once (Dart 3.7+):

```bash
dart pub global activate levit_mcp
```

Register it in your MCP client configuration (supply `LEVIT_MCP_TOKEN` via environment or `--token`, and keep tokens out of source control and release builds):

```json
{
  "mcpServers": {
    "levit": {
      "command": "levit_mcp",
      "args": ["--port", "9200", "--token", "dev-local-token"]
    }
  }
}
```

In your app's debug bootstrap, attach `levit_monitor` (plus `levit_devtools` if you also want the Flutter DevTools tab alongside MCP) and bridge task transitions:

```dart
import 'package:flutter/foundation.dart';
import 'package:levit_devtools/levit_devtools.dart';
import 'package:levit_flutter/tasks.dart';
import 'package:levit_monitor/levit_monitor.dart';

Future<void> attachDebugInspectors() async {
  if (!kDebugMode) return;
  const token = String.fromEnvironment('LEVIT_MCP_TOKEN');

  await LevitDevTools.attach(
    historyCapacity: 500,
    extraTransportsBuilder: () => [
      if (token.isNotEmpty)
        LevitWebSocketTransport.connect(
          const String.fromEnvironment(
            'LEVIT_MCP_URL',
            defaultValue: 'ws://127.0.0.1:9200/ws',
          ),
          appId: 'my_app',
          token: token,
          preferBinary: true,
        ),
    ],
  );
  LevitTaskTelemetry.attach(emit: LevitMonitor.emitCustomEvent);
}
```

Launch your Flutter debug build with `--dart-define=LEVIT_MCP_TOKEN=dev-local-token` (add `--allow-web-origin http://localhost:<port>` to `levit_mcp` for Flutter Web debug sessions).

---

## The Daily Closed Loop

### 1. Author readable, scope-first code

Start every feature by picking the lifetime boundary (`LScope`, `LRouteScope`, `LScopedView`, or `LStateBuilder`), keeping business logic in `LevitController`, and wrapping only dynamic leaves in `LWatch`:

- Prefer `count()` for reads and `count.value = next` for writes.
- Use block bodies in `LScope(configure: (scope) { scope.put(MyController.new); })`.
- Use `lx*` helpers (`lxComputed`, `lxAsyncComputed`, `lxStream`, `lxFuture`, `lxAsyncMap`, `lxValueListenable`) for `late final` fields and `own(...)` for external disposables.

### 2. Run static guardrails before tests

```bash
flutter analyze
```

`levit_lints` immediately catches common AI mistakes:
- Calling global `Levit.find` inside widgets instead of `context.levit.find`.
- Using raw `showDialog` / `showModalBottomSheet` instead of `showLevitDialog` / `showLevitModalBottomSheet`.
- Forgetting `super.onInit()`, `await super.onBeforeClose()`, or `await super.onClose()`.
- Creating `late final` `LxWorker` fields or inline reactives inside `LBuilder`.
- Discarding teardown futures (`scope.dispose()`, `scope.delete()`, `rx.close()`).

### 3. Verify behavior and cleanup deterministically

Use `LevitTestScope` from `package:levit_flutter/levit_testing.dart` (or `package:levit/levit_testing.dart`):

```dart
import 'package:levit_flutter/levit_testing.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('drains work and disposes cleanly', () async {
    final harness = LevitTestScope(
      overrides: [configStore.overrideWith((_) => const TestConfig())],
    );
    addTearDown(harness.close);

    final controller = harness.put(SyncController.new);
    await harness.track(controller.syncNow());
    await harness.settle();
    expect(controller.synced(), 1);
  });
}
```

`addTearDown(harness.close)` drains active work and fails the test if any cleanup throws.

### 4. Debug and verify live state with `levit_mcp`

When investigating stale UI, duplicate requests, slow tasks, or suspected leaks, the agent queries the running app directly:

| Symptom | MCP Tool Sequence |
| :-- | :-- |
| **Quick health triage** | `list_sessions` → `diagnose_runtime` → follow returned `nextQueries` |
| **Stale UI or excess rebuilds** | `inspect_dependencies` (`query`) → `inspect_reactive_graph` (`reactiveId`) → `query_timeline` |
| **Suspected route or flow leak** | `capture_baseline` → exercise & leave route → `compare_snapshot` → repeat → `clear_baseline` |
| **Stuck retry, cancellation, or isolate** | `inspect_task_tree` (`taskId` / `ownerPath`) → `inspect_task_execution` (`executionId`) |
| **Intermittent state bug** | `create_watch` (`reactiveId`, `operator`, `value`) → reproduce → `get_watch_hits` → `remove_watch` |

Humans can inspect the exact same runtime data visually in Flutter DevTools ([`levit_devtools`](../../packages/tools/levit_devtools/README.md)) across its **State Explorer**, **Tasks**, **Diagnostics**, and **Timeline** tabs.

---

## Privacy & Safety Guarantees

- **App-read-only inspection:** Neither `levit_mcp` nor `levit_devtools` can mutate your running application's state. Watches and comparison baselines live strictly inside the inspector process.
- **Built-in secret redaction:** Construct private reactives with `isSensitive: true` (for example `token.lxVar(name: 'token', isSensitive: true)`) and mark private tasks with `LevitTaskMetadata(sensitive: true)`. Derived `LxComputed` values automatically inherit sensitivity, and values are redacted before leaving the app.
- **Release safety:** `LevitDevTools.attach()` is a no-op in release builds by default, and `levit_monitor` is never bundled into `levit_flutter` or `levit`. Never ship an embedded MCP token in release builds.

---

## Related Docs

- [Getting Started](ONBOARDING.md)
- [Advanced Recipes](ADVANCED.md)
- [Adopting Levit Incrementally](ADOPTING.md)
- [`levit_lints`](../../packages/tools/levit_lints/README.md) · [`levit_mcp`](../../packages/tools/levit_mcp/README.md) · [`levit_devtools`](../../packages/tools/levit_devtools/README.md)
- [Field Desk End-to-End Walkthrough](../../examples/field_desk/README.md)
