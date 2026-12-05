# Live Debugging with `levit_monitor` + `levit_mcp`

`levit_monitor` is opt-in and independent of the kits. Attach it only when you want structured console, file, custom, or live MCP runtime diagnostics.

## 1. Attach `LevitMonitor` to `levit_mcp`

In debug mode, connect your app to the local loopback `levit_mcp` relay using `LevitWebSocketTransport.connect`:

```dart
import 'package:flutter/foundation.dart';
import 'package:levit_flutter/levit_flutter.dart';
import 'package:levit_monitor/levit_monitor.dart';

Future<void> main() async {
  if (kDebugMode) {
    final token = const String.fromEnvironment('LEVIT_MCP_TOKEN');
    if (token.isNotEmpty) {
      await LevitMonitor.attach(
        transport: LevitWebSocketTransport.connect(
          const String.fromEnvironment(
            'LEVIT_MCP_URL',
            defaultValue: 'ws://127.0.0.1:9200/ws',
          ),
          appId: 'my_app',
          token: token,
        ),
        historyCapacity: 500,
        enableWorkerStatistics: true,
      );
    }
  }

  runApp(const MyApp());
}
```

- Monitoring never alters the auto-linking setting (if you explicitly opted out via `Levit.disableAutoLinking()`, monitoring preserves that choice).
- Use `value.lxVar(name: 'label', isSensitive: true)` to mask values from initialization. Stream, future and computed constructors and owned shorthands accept the same options. Names remain visible.
- Mark private task keys with `LevitTaskMetadata(sensitive: true)`. Reattach telemetry for each new user session. An assigned `ownerId` alone does not verify a cleanup registration.
- Construct secret reactives with `LxVar(val, isSensitive: true)` (prefer construction-time `isSensitive: true` over calling `.sensitive()` afterward so the initial value is never emitted unredacted; or configure `LevitMonitor.setObfuscator(...)`).
- Always `await LevitMonitor.detach()` on graceful shutdown when flushing buffered telemetry.

## 2. Configure `levit_mcp` in Your MCP Client

Activate globally (`dart pub global activate levit_mcp`) and configure:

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

For Flutter Web debug apps, explicitly allow the local dev server origin:

```bash
levit_mcp --port 9200 --token dev-local-token --allow-web-origin http://localhost:8080
```

## 3. Debugging Workflow with `levit_mcp` Tools & Resources

`levit_mcp` is **app-read-only**: it never mutates monitored application state (watch tools mutate only inspector-local state inside the MCP server process).

### MCP Tools (11 total)

1. **`list_sessions`** — Confirm connected and recently disconnected app sessions and inspect event/error/drop counters.
2. **`diagnose_runtime`** — Fast first check for unowned reactives, scopes stuck in `isClosing`, pending async initializations, high listener counts, recent errors, and dropped telemetry.
3. **`inspect_scope_tree`** — Inspect active DI scopes, parent/child hierarchy, registered dependencies, lazy/factory/async flags, and closing state.
4. **`inspect_reactive_graph`** — Filter reactive variables by `ownerId`, `scopeId`, `nameContains`, or `orphansOnly: true`; trace `LxComputed` upstream dependency edges and listener counts.
5. **`inspect_dependencies`** — Search live nodes with `query`, then pass a returned node ID as `anchor` (with the same `sessionId`) to traverse incoming/outgoing one-hop relationships, including worker-to-source `observes` edges.
6. **`query_timeline`** — Slice recent `LevitMonitor` events by `category` (`di`, `state`, `log`, `custom`), `type`, `scopeId`, `reactiveId`, or `sinceSeq`.
7. **`inspect_task_tree`** — Inspect structured task hierarchies (`levit.tasks/tree`) and active isolate steps (`activeIsolates`).
8. **`create_watch`** — Attach an inspector-local conditional scalar watch (`==`, `!=`, `<`, `<=`, `>`, `>=`) on a live `reactiveId`.
9. **`list_watches`** — List active and terminated watches retained for a session.
10. **`get_watch_hits`** — Retrieve retained matching hits (up to 50 per watch, each with up to 5 preceding context events).
11. **`remove_watch`** — Delete an inspector-local watch and discard its hits.

### MCP Resources (2 total)

- **`levit://sessions`** — JSON index of connected and retained session summaries.
- **`levit://sessions/{sessionId}/snapshot`** — Full redacted `LevitStateSnapshot` JSON for a session.

### Bridging Task Events into `levit_monitor`

Because `levit_monitor` does not depend on `levit_dart`, install the one-line telemetry bridge in your app bootstrap (importing your kit's `tasks.dart` barrel):

```dart
LevitTaskTelemetry.attach(emit: LevitMonitor.emitCustomEvent);
```

This forwards `levit.tasks/transition` events (including isolate steps and outcomes) from every `LevitTaskEngine` in the isolate; call `LevitTaskTelemetry.detach()` to stop forwarding.

## 4. Flutter DevTools Extension (`levit_devtools`)

For interactive inspection inside Flutter DevTools over the Dart VM Service (no sockets or tokens required):

```dart
import 'package:levit_devtools/levit_devtools.dart';

Future<void> main() async {
  // Automatically a no-op in release builds (dart.vm.product == true).
  await LevitDevTools.attach();
  runApp(const MyApp());
}
```

Pass `extraTransports: [LevitWebSocketTransport.connect(...)]` to use Flutter DevTools and `levit_mcp` simultaneously, and call `LevitTaskTelemetry.attach(emit: LevitMonitor.emitCustomEvent)` to populate the DevTools Tasks tab.

### Security Defaults

- `levit_mcp` binds strictly to `127.0.0.1`, validates `Host` headers, rejects browser `Origin` headers unless explicitly listed in `--allow-web-origin`, and requires a shared token validated in constant time (`Authorization: Bearer` takes precedence over `?token=`).
- Startup logs print strictly to `stderr` so `stdout` remains reserved for MCP JSON-RPC frames.
