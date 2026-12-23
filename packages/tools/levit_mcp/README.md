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
  respects `levit_monitor` redaction for sensitive reactives. Watches and
  comparison baselines live only inside the MCP server process.
- **MCP tools:**
  - `list_sessions` — Active and recently disconnected app sessions.
  - `capture_baseline`, `compare_snapshot`, `clear_baseline` — [Compare lifecycle observations](#compare-lifecycle-observations) within one session.
  - `inspect_scope_tree` — Live DI scope hierarchy, registrations, and cleanup state. Returns at most `limit` scopes plus registrations (default 200, maximum 2000), outer scopes first. When `truncated` is true, pass a returned scope ID as `rootScopeId` to see more of it. `omittedChildren` and `omittedRegistrations` show where entries are missing.
  - `inspect_reactive_graph` — Redacted reactive variables, computed edges and listener counts. Use `reactiveId` to isolate one instance when labels repeat. Check `reactiveDetailsAvailable` for producer support for reactive kinds, structured previews and opt-in worker stats.
  - `inspect_dependencies` — Search nodes with `query`, then pass a returned ID as `anchor` with the same `sessionId` to follow incoming or outgoing relationships, including worker-to-source `observes` edges. Narrow the query when `truncated` is true.
  - `create_watch` — Supply a numeric `reactiveId`, an `operator` and a JSON scalar `value`. For example, `{"reactiveId":7,"operator":">","value":1}` records overshoots. Equality supports numbers, strings, booleans and null. Ordering requires numbers.
  - `list_watches`, `get_watch_hits`, `remove_watch` — Manage MCP's in-memory watches. Hits include up to five preceding event summaries, with 50 retained matches and an eviction count per watch. Disposing an instance ends its watch. Removing a watch discards its hits. DevTools has its own watch list.
  - `query_timeline` — [Page through retained events](#reading-the-timeline) with drop accounting and optional sequence bounds.
  - `inspect_task_tree` — Discover execution IDs, group trees and confirmed active isolate steps.
  - `inspect_task_execution` — [Follow one run](#following-one-task-execution) through retries, progress, isolation and completion.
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

Every running `levit_mcp` needs its own port. MCP clients usually start one
server each, so give a second client a different `--port` and point the app you
want to inspect at that port. A server whose port is taken exits with code 69
and says so on `stderr`.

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
      preferBinary: true,
    ),
    historyCapacity: 500,
  );
  // Optional: forward task transitions and isolate steps (import `tasks.dart`):
  // LevitTaskTelemetry.attach(emit: LevitMonitor.emitCustomEvent);
}
```

The optional `preferBinary` setting asks for compact scalar updates.
The relay confirms `levitBinary=1` and its byte limit on the first JSON
acknowledgement. Each group carries at most 64 updates from one session.
The relay validates the frame before applying updates in order, then
acknowledges the last sequence. Timelines and watches see each update.
JSON producers continue to work unchanged.

If a large app never appears in `list_sessions`, pass `onError:` to
`LevitWebSocketTransport.connect`. It reports a state that is larger than
`--max-message-bytes`.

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
| `--max-message-bytes` | `16777216` | Maximum bytes per message (`>= 1024`). An app sends its complete state in one message when it connects. |
| `--help`, `-h` | `false` | Print CLI usage and exit. |

## Interpreting monitoring state

Tools reject arguments they do not know, so a misspelled filter is an error
and never returns unfiltered data.

Start with `list_sessions`. Pin the resulting `sessionId` across queries,
especially when multiple apps or isolates share a relay. Successful calls
return the same object in `structuredContent` and JSON text. Each session
query includes `connected` and `lastSeq`. A disconnected session
retains its findings but always reports `healthy: false`. A connected session
reports `healthy: true` only when there are no findings, including informational
ones. Check `pending_initializations` for registration keys with work in
progress, including factory rollback. A synchronous initialization or
attachment failure appears in `recent_errors` as `di_instance_init_failed`.

`diagnose_runtime` returns `nextQueries` alongside the findings. Each suggestion
contains a `findingCode` and a read-only tool's `name` and `arguments` for one
sample. Forward the latter two fields to the client to inspect that evidence.
The server never executes suggestions automatically. An evicted error yields
an empty event page. Check `recent_errors` for its summary.

`LevitMonitor.isAttached` and `LevitMonitor.webSocketConnections` in the
producer distinguish local monitoring from a ready built-in relay socket.
Native Flutter releases have no VM service. Keep release monitoring opt-in
and never distribute a build containing a relay token. Variable responses
include `cleanupOwnerId` when direct registration was observed. An assigned
`ownerId` alone cannot prove cleanup.

## Compare lifecycle observations

Pin the same `sessionId` from `list_sessions` throughout. Each call below uses
the selected tool's arguments.

| Tool | Arguments | When to call |
| --- | --- | --- |
| `capture_baseline` | `{"sessionId":"field"}` | Before starting a flow in a connected app. Returns `baselineSeq` and `counts`. An existing baseline is protected from overwrite. |
| `compare_snapshot` | `{"sessionId":"field","limit":10}` | After teardown. Repeat to check growth against the original baseline. |
| `clear_baseline` | `{"sessionId":"field"}` | Release the local baseline when finished. Repeating returns `cleared: false`. |

One metadata baseline is retained per session. Its `baselineSeq` appears in
`list_sessions`. It survives a disconnect until cleared, the session is evicted
or a replacement snapshot moves the sequence backwards. That happens when an
app restarts with the same session ID, which also ends its watches and clears
its recent errors. At capacity, the disconnected session that was inactive the
longest is evicted. A disconnected
comparison is historical. DevTools has an independent baseline.

Read `totals` for before, after and delta. Under `changes`, each nonempty group
of added, removed or changed records has a `count` and a `sample`. The limit
applies independently to each group and finding (1–50, default 10).
Check `notes` for incomplete telemetry. Missing isolate support omits that
comparison. Reactive values and previews are excluded.

| Lifecycle finding | Evidence to follow |
| --- | --- |
| `listener_growth` | The same reactive ID gained listeners. |
| `new_unowned_listeners` | A new reactive has listeners without observed attribution or direct cleanup. |
| `cleanup_registration_lost` | A reactive still has listeners and its former direct cleanup registration is absent. |
| `factory_growth` | The same factory slot owns more instances. |
| `persistent_pending` | A scope or registration has pending work at both observations. |
| `persistent_closing_scopes` | A scope is closing at both observations. |
| `persistent_isolates` | The same execution and isolate start sequence remain active. |

These informational findings require a newer sequence. Follow `nextQueries`
for current evidence and check `query_timeline` between `baselineSeq` and
`lastSeq`. A row can leave a bounded snapshot through eviction. A registration
slot can serve different instances between observations. Confirm a suspected
leak with a teardown test. Comparisons leave `diagnose_runtime` unchanged.

## Following one task execution

Enable the task telemetry bridge before reproducing the issue. First call
`inspect_task_tree` with the session ID from `list_sessions`. For example,
to compare runs of an export, use the following arguments.

```json
{"sessionId":"field","taskId":"export","limit":5}
```

`executions` lists the most recently observed runs first, even without a
group tree. `ownerPath` filters trees, active workers and summaries. `taskId`,
`limit` (default 20, maximum 100) and exclusive `beforeSeq` apply only to
summaries. Keep the filters and pass `nextBeforeSeq` as `beforeSeq` while
`truncated` is true. `totalMatched` counts matches before the page limit.

Choose one returned `executionId` and call `inspect_task_execution`.

```json
{"sessionId":"field","executionId":"run-a","sinceSeq":-1,"limit":50}
```

`execution` summarizes the retained run, including its last observed progress,
attempt and outcome when reported. Read `events` in sequence order to compare
retry delays, cancellation reasons and isolate durations. The page bounds
apply to events only. A worker's `isolateOutcome` can precede the parent
task's `outcome`. Check `isolateActivityAvailable` before interpreting a
null `activeIsolate`. In the tree, `activeIsolates: null` means unavailable
and `[]` means no active worker was observed.

The relay retains task transitions independently of ordinary events, with
the same capacity. Active worker starts can survive both buffers. Replayed
sequences count once. `historyComplete: false` means the start or other steps
may be missing. A run with no remaining evidence returns a tool error.
Inspection never pins a run or changes retention.

## Reading the timeline

Omit `sinceSeq` to get the latest matching events. To read forward from the
oldest retained event, start with this `query_timeline` input, replacing
`field` with the ID from `list_sessions`.

```json
{"sessionId":"field","sinceSeq":-1,"limit":50}
```

Use the returned `nextSinceSeq` as the next exclusive `sinceSeq` while
`hasMore` is true. Keep the same session and filters. Each page is ordered
oldest first. An empty page preserves the cursor. `truncated` means the page
limit excluded matches. `droppedHistoryEvents` counts evictions from retained
history independently of paging.

To bound a reproduction, capture `lastSeq` immediately before and after it.
Pass those numbers as exclusive `sinceSeq` and inclusive `untilSeq`.
Both `query_timeline` and `inspect_task_execution` use these bounds and the
same page size (default 50, maximum 200). Keep `untilSeq` fixed on later
pages. An upper bound excludes later arrivals but cannot prevent eviction.

`scopeId` includes compact `scope_progress` records. `reactiveId` returns a
matching batch once, with its original redacted entries. A `type` filter
matches the envelope, so use `batch` to select batch summaries.
