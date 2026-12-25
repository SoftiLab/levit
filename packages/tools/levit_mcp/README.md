# levit_mcp

[![Pub Version](https://img.shields.io/pub/v/levit_mcp)](https://pub.dev/packages/levit_mcp)
[![Platforms](https://img.shields.io/badge/platforms-dart-blue)](https://pub.dev/packages/levit_mcp)
[![License: MIT](https://img.shields.io/badge/license-MIT-purple.svg)](https://opensource.org/licenses/MIT)
[![codecov](https://codecov.io/gh/softilab/levit/graph/badge.svg?token=O8WLU54V7O&flags=levit_mcp)](https://codecov.io/gh/softilab/levit)

App-read-only Model Context Protocol (MCP) server for live Levit runtime inspection. Requires **Dart 3.7+**.

`levit_mcp` receives authenticated loopback WebSocket telemetry from running Dart and Flutter apps instrumented with `levit_monitor` and exposes structured inspection tools to MCP-compatible AI coding agents (Antigravity, Claude Code, Cursor, Gemini CLI, etc.).

- **App-read-only & privacy-safe:** Never mutates monitored application state and preserves `levit_monitor` redaction for `isSensitive: true` reactives and sensitive tasks. Watches and comparison baselines live strictly inside the MCP server process.
- **Authenticated loopback relay:** Binds strictly to `127.0.0.1`, validates `Host` and `Origin` headers, and requires a shared token (`Authorization: Bearer <token>` overrides `?token=`).

---

## Quick Start

### 1. Install and configure your MCP client

```bash
dart pub global activate levit_mcp
```

Add the server to your MCP client configuration (each running `levit_mcp` instance needs its own `--port`; if `--token` and `LEVIT_MCP_TOKEN` are omitted, a random 128-bit token is printed to `stderr`):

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

For Flutter Web debug sessions, explicitly allow your dev-server origin:

```bash
levit_mcp --port 9200 --token dev-local-token --allow-web-origin http://localhost:8080
```

### 2. Connect your Dart or Flutter app

```dart
import 'package:levit_monitor/levit_monitor.dart';

Future<void> main() async {
  await LevitMonitor.attach(
    transport: LevitWebSocketTransport.connect(
      'ws://127.0.0.1:9200/ws',
      appId: 'my_app',
      token: 'dev-local-token',
      preferBinary: true,
    ),
    historyCapacity: 500,
  );
  // Optional: forward task transitions & isolate steps (import `tasks.dart`):
  // LevitTaskTelemetry.attach(emit: LevitMonitor.emitCustomEvent);
}
```

`preferBinary: true` negotiates compact binary batching for bursts of up to 64 small scalar updates while keeping full timeline and watch fidelity (JSON producers remain compatible). Pass `onError:` to `LevitWebSocketTransport.connect` to diagnose apps whose initial snapshot exceeds `--max-message-bytes`. Never ship an embedded MCP token in release builds.

---

## Available Tools & Resources

All tools reject unknown arguments so misspelled filters fail loudly rather than returning unfiltered data. Every session-scoped response includes `sessionId`, `connected`, and `lastSeq`.

| Tool | Purpose |
| :-- | :-- |
| `list_sessions` | List connected and recently disconnected app sessions with counts and active `baselineSeq`. |
| `diagnose_runtime` | Deterministic anomaly check (`unowned_reactives`, `closing_scopes`, `pending_initializations`, `high_listener_count`, `recent_errors`, `dropped_telemetry`) with read-only `nextQueries` suggestions. |
| `inspect_scope_tree` | Live DI scope hierarchy, registrations, and cleanup progress (default `limit: 200`, max `2000`; pass a returned scope ID as `rootScopeId` when `truncated` is `true`). |
| `inspect_reactive_graph` | Redacted reactive variables, computed edges, `ownerId` / `cleanupOwnerId`, and listener counts (filter by `reactiveId`, `ownerId`, `scopeId`, `nameContains`, or `orphansOnly`). |
| `inspect_dependencies` | Search nodes with `query`, then navigate one-hop incoming/outgoing links (`reads`, `observes`, ownership) using `anchor`. |
| `capture_baseline`, `compare_snapshot`, `clear_baseline` | [Compare lifecycle observations](#compare-lifecycle-observations) before and after a route or feature flow. |
| `create_watch`, `list_watches`, `get_watch_hits`, `remove_watch` | Inspector-local conditional watches on numeric/scalar reactives (up to 50 hits per watch, 5 preceding event summaries per hit). |
| `query_timeline` | [Page through retained events](#reading-the-timeline) with optional `sinceSeq` / `untilSeq` bounds and drop accounting. |
| `inspect_task_tree` | Discover task execution IDs, group trees, and confirmed active isolate steps. |
| `inspect_task_execution` | [Follow one task execution](#following-one-task-execution) through retries, progress, isolate steps, and outcome. |

**MCP Resources:** `levit://sessions` and `levit://sessions/{sessionId}/snapshot`.

---

## Core Inspection Workflows

### Compare lifecycle observations

Pin the `sessionId` from `list_sessions` across all three calls:

| Tool | Example arguments | When to call |
| :-- | :-- | :-- |
| `capture_baseline` | `{"sessionId":"field"}` | Before entering a route or feature in a connected session (protects an existing baseline from accidental overwrite). |
| `compare_snapshot` | `{"sessionId":"field","limit":10}` | After leaving and awaiting teardown; repeat the flow and compare again to check growth. |
| `clear_baseline` | `{"sessionId":"field"}` | Release the local baseline when done. |

`compare_snapshot` returns `totals` (`before`, `after`, `delta`), `changes` (bounded samples per changed group, 1–50), `notes` (retention/capability caveats), and lifecycle leads:

| Lifecycle finding | What to investigate |
| :-- | :-- |
| `listener_growth` | The same reactive ID gained listeners across the flow. |
| `new_unowned_listeners` | A new reactive has listeners without observed attribution or cleanup registration. |
| `cleanup_registration_lost` | A reactive still has listeners while its direct cleanup registration disappeared. |
| `factory_growth` | The same factory slot owns more live instances. |
| `persistent_pending` | A scope or registration has pending work at both observations. |
| `persistent_closing_scopes` | A scope remains closing at both observations. |
| `persistent_isolates` | The same execution and isolate start sequence remain active. |

Follow returned `nextQueries` and confirm any suspected leak with an awaited teardown test. Baselines are metadata-only (no reactive values or previews) and independent from Flutter DevTools.

### Following one task execution

Ensure `LevitTaskTelemetry.attach(emit: LevitMonitor.emitCustomEvent)` is enabled in debug startup, then discover runs with `inspect_task_tree`:

```json
{"sessionId":"field","taskId":"export","limit":5}
```

Pick a returned `executionId` and page its retained transitions with `inspect_task_execution`:

```json
{"sessionId":"field","executionId":"run-a","sinceSeq":-1,"limit":50}
```

Task transitions are retained separately from general timeline traffic so noisy logs do not push out an active run's attempts, retries, cancellation reasons, or isolate durations.

### Reading the timeline

Omit `sinceSeq` for the latest matching events, or pass `sinceSeq: -1` to page forward from the oldest retained event using `nextSinceSeq` while `hasMore` is `true`:

```json
{"sessionId":"field","sinceSeq":-1,"limit":50}
```

To isolate one reproduction, capture `lastSeq` immediately before and after the action and pass them as exclusive `sinceSeq` and inclusive `untilSeq`.

---

## CLI Options

| Flag | Default | Description |
| :-- | :-- | :-- |
| `--port`, `-p` | `9200` | Loopback port on `127.0.0.1` (`0` picks an ephemeral port; exits with code `69` if taken). |
| `--token`, `-t` | `LEVIT_MCP_TOKEN` or generated | Shared auth token required by producers (`Authorization: Bearer` overrides `?token=`). |
| `--allow-web-origin` | *(none)* | Repeatable browser `Origin` allowlist entry (`http`/`https`, origin only). |
| `--history-capacity` | `500` | Maximum recent events retained per session (`>= 0`). |
| `--max-sessions` | `16` | Maximum sessions retained simultaneously (`>= 1`). |
| `--max-connections` | `32` | Maximum concurrent WebSocket producer connections (`>= 1`). |
| `--max-message-bytes` | `16777216` | Maximum bytes per incoming message (`>= 1024`). |
| `--help`, `-h` | `false` | Print CLI usage and exit. |

See the [AI-Assisted Flutter Workflow Guide](https://github.com/softilab/levit/blob/main/docs/using/AI_WORKFLOW.md) for combining `levit_mcp`, `skills/levit`, `levit_lints`, and `levit_devtools`.
