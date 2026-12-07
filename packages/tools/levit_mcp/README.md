# levit_mcp

[![Pub Version](https://img.shields.io/pub/v/levit_mcp)](https://pub.dev/packages/levit_mcp)
[![Platforms](https://img.shields.io/badge/platforms-dart-blue)](https://pub.dev/packages/levit_mcp)
[![License: MIT](https://img.shields.io/badge/license-MIT-purple.svg)](https://opensource.org/licenses/MIT)
[![codecov](https://codecov.io/gh/softilab/levit/graph/badge.svg?token=O8WLU54V7O&flags=levit_mcp)](https://codecov.io/gh/softilab/levit)

Read-only Model Context Protocol (MCP) server for live Levit runtime inspection.
Requires Dart 3.7+.

`levit_mcp` accepts authenticated loopback WebSocket telemetry from running Dart
and Flutter applications instrumented with `levit_monitor` and exposes structured
runtime inspection tools to MCP-compatible AI agents (Antigravity, Claude Code,
Cursor, Gemini CLI, etc.).

## Features

- **Authenticated loopback relay:** Binds strictly to `127.0.0.1`, validates
  `Host` and `Origin` headers, and requires a shared token (`Authorization: Bearer <token>` takes precedence over `?token=` when both are present).
- **App-read-only inspection:** Never mutates monitored application state and
  respects `levit_monitor` redaction for sensitive reactives. Conditional
  watches (`create_watch` / `remove_watch`) mutate only inspector-local state
  inside the MCP server process.
- **MCP tools:**
  - `list_sessions` — Active and recently disconnected app sessions.
  - `inspect_scope_tree` — Live DI scope hierarchy, registrations, and cleanup state.
  - `inspect_reactive_graph` — Redacted reactive variables, computed edges and listener counts. Check `reactiveDetailsAvailable` for producer support for reactive kinds, structured previews and opt-in worker stats.
  - `inspect_dependencies` — Search nodes with `query`, then pass a returned ID as `anchor` with the same `sessionId` to follow incoming or outgoing relationships, including worker-to-source `observes` edges.
  - `create_watch` — Supply a numeric `reactiveId`, an `operator` and a JSON scalar `value`. For example, `{"reactiveId":7,"operator":">","value":1}` records overshoots. Equality supports numbers, strings, booleans and null. Ordering requires numbers.
  - `list_watches`, `get_watch_hits`, `remove_watch` — Manage MCP's in-memory watches. Hits include up to five preceding event summaries, with 50 retained matches and an eviction count per watch. Disposing an instance ends its watch. Removing a watch discards its hits. DevTools has its own watch list.
  - `query_timeline` — Bounded filtered event history with drop accounting. Query the `custom` category for `levit.tasks/transition` and group its attributes by `executionId`.
  - `inspect_task_tree` — Task group trees and `activeIsolates` for the selected session or exact `ownerPath`. An empty list means idle. A null value means the producer has not advertised isolate activity. Use `query_timeline` with `category: custom` for `isolateStarted` and `isolateFinished` transitions, `isolateStep`, `isolateOutcome`, and `isolateDurationUs`.
  - `diagnose_runtime` — Deterministic anomaly checks (unowned reactives, closing scopes, pending initializations, high listener counts, recent errors, dropped telemetry).
- **MCP resources:** `levit://sessions` and `levit://sessions/{sessionId}/snapshot`.

## Quick Start

### 1. Install and configure your MCP client

Activate globally from pub.dev:

```bash
dart pub global activate levit_mcp
```

Then configure your MCP client:

```json
{
  "mcpServers": {
    "levit": {
      "command": "levit_mcp",
      "args": [
        "--port",
        "9200",
        "--token",
        "dev-local-token"
      ]
    }
  }
}
```

Or activate from a local checkout of the Levit monorepo:

```bash
dart pub global activate --source path /absolute/path/to/levit/packages/tools/levit_mcp
levit_mcp --port 9200 --token dev-local-token
```

If `--token` and `LEVIT_MCP_TOKEN` are omitted, `levit_mcp` generates a 128-bit
cryptographic token and prints it to `stderr`.

### 2. Connect your Dart or Flutter app

```dart
import 'package:levit_monitor/levit_monitor.dart';

Future<void> main() async {
  await LevitMonitor.attach(
    transport: LevitWebSocketTransport.connect(
      'ws://127.0.0.1:9200/ws',
      appId: 'my_app',
      token: 'dev-local-token',
    ),
    historyCapacity: 500,
  );
  // Optional: forward task transitions and isolate steps (import `tasks.dart`):
  // LevitTaskTelemetry.attach(emit: LevitMonitor.emitCustomEvent);
}
```

For Flutter Web debug sessions, explicitly opt in to the dev-server origin:

```bash
levit_mcp --port 9200 --token dev-local-token --allow-web-origin http://localhost:8080
```

## CLI Options

| Flag | Default | Description |
| :-- | :-- | :-- |
| `--port`, `-p` | `9200` | Loopback port on `127.0.0.1` (`0` selects an ephemeral OS port). |
| `--token`, `-t` | `LEVIT_MCP_TOKEN` or generated | Shared authentication token required by producers (`Authorization: Bearer` overrides `?token=`). |
| `--allow-web-origin` | *(none)* | Repeatable browser `Origin` allowlist entry (`http`/`https` origin without path/query/fragment). |
| `--history-capacity` | `500` | Maximum recent events retained per session snapshot (`>= 0`). |
| `--max-sessions` | `16` | Maximum sessions retained simultaneously (`>= 1`). |
| `--max-connections` | `32` | Maximum concurrent WebSocket producer connections (`>= 1`). |
| `--help`, `-h` | `false` | Print CLI usage and exit. |

## Interpreting monitoring state

`LevitMonitor.isAttached` and `LevitMonitor.webSocketConnections` in the
producer distinguish local monitoring from a ready built-in relay socket.
Native Flutter releases have no VM service. Keep release monitoring opt-in
and never distribute a build containing a relay token. Variable responses
include `cleanupOwnerId` when direct registration was observed. An assigned
`ownerId` alone cannot prove cleanup.
