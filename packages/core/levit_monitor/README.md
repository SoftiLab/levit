# levit_monitor

[![Pub Version](https://img.shields.io/pub/v/levit_monitor)](https://pub.dev/packages/levit_monitor)
[![Platforms](https://img.shields.io/badge/platforms-dart-blue)](https://pub.dev/packages/levit_monitor)
[![License: MIT](https://img.shields.io/badge/license-MIT-purple.svg)](https://opensource.org/licenses/MIT)
[![codecov](https://codecov.io/gh/softilab/levit/graph/badge.svg?token=O8WLU54V7O&flags=levit_monitor)](https://codecov.io/gh/softilab/levit)

## Purpose & Scope

`levit_monitor` is the opt-in diagnostics, redaction, snapshot, and event export
layer for Levit runtimes. It is intentionally **not** bundled by `levit` or
`levit_flutter` and has no dependency on `levit_dart`.

Add `levit_monitor` when you need:

- Structured DI and reactive telemetry for debugging, QA, or production logs.
- Privacy-aware obfuscation before events leave the process.
- Pluggable transports (console, WebSocket, file, multi-transport, or custom).
- Bounded redacted shadow state (`LevitMonitor.snapshot`) and optional history.

## Getting Started

```yaml
dependencies:
  levit: ^0.1.0
  levit_monitor: ^0.1.0
```

```dart
import 'package:levit/levit.dart';
import 'package:levit_monitor/levit_monitor.dart';

Future<void> main() async {
  LevitMonitor.setFilter(
    (event) => event is! LevitReactiveEvent || event.reactive.name != 'secret',
  );
  await LevitMonitor.attach(
    transport: LevitConsoleTransport(),
  );
}
```

Event flow: runtime emits DI/reactive/custom event → filter → obfuscator &
immutable JSON envelope capture → bounded transport queue.

## Custom Events

Application adapters can feed structured domain events (such as `levit_dart`
task events) into the filter, redaction, snapshot, and transport pipeline
without coupling `levit_monitor` to higher-level packages:

```dart
LevitMonitor.emitCustomEvent(
  namespace: 'my_app.sync',
  name: 'finished',
  level: LevitLogLevel.info,
  attributes: {
    'category': 'background',
    'outcome': 'succeeded',
    'runMs': 48,
  },
);
```

- Pass `sensitive: true` to redact the full attribute payload and error details.
- Primitives, lists, maps, `DateTime`, `Duration` (as `inMicroseconds`), and
  `Uri` serialize directly; other objects fall back to safe stringification
  (`toString()`), with cycle, 32-level nesting depth (`'<max depth>'`), and
  non-finite number guards. (`LevitLogEvent` data also supports `toJson()`.)
- See [example/task_adapter.dart](https://github.com/softilab/levit/blob/main/packages/core/levit_monitor/example/task_adapter.dart)
  for bridging a `LevitTaskEngine` to `levit.tasks/tree` custom events.

## Awaited Lifecycle, Redaction & Retention

- **Awaited attach/detach:** `LevitMonitor.attach`, `flush`, `detach`,
  `LevitMonitorMiddleware.updateTransport` (on `package:levit_monitor/spi.dart`),
  and transport `close` all return futures. Transport failures never corrupt
  application state and are aggregated in `LevitMonitorException` on awaited
  `flush` / `detach`.
- **Auto-linking independence:** Attaching monitoring never alters the
  auto-linking setting (if you explicitly opted out via
  `Levit.disableAutoLinking()`, `LevitMonitor.attach()` preserves that choice).
- **Redaction at construction:** Set `isSensitive: true` when constructing a
  reactive (for example `LxVar(token, isSensitive: true)`) so the creation event
  is redacted before buffering or retention.
- **Bounded defaults & production filtering:** History (`historyCapacity: 0`) and worker statistics
  (`enableWorkerStatistics: false`) default off; `maxPendingEvents` defaults to
  `1024`. `LevitWebSocketTransport` buffers up to `256` events with sequence
  acknowledgements (5s timeout), drop accounting (`droppedEvents`), and
  reconnect snapshots (`historyComplete: false`). Optional
  `includeStackTrace: true` captures write call stacks. Unfiltered high-frequency
  reactive telemetry adds substantial overhead (see the native AOT release
  benchmark), so in production use `LevitMonitor.setFilter(...)` to forward only
  low-volume lifecycle, error, or domain events.

## Platform Imports & Live MCP Inspection

- **Browser-safe default:** `package:levit_monitor/levit_monitor.dart` and
  `package:levit_monitor/levit_monitor_protocol.dart` contain no `dart:io`
  imports. Import `package:levit_monitor/levit_monitor_io.dart` for
  `LevitFileTransport`.
- **Custom transports:** Extend `LevitTransport` to consume frozen
  `LevitMonitorEvent` envelopes and implement awaitable `flush` and `close`.
- **Live AI agent inspection:** Connect a running app via
  `LevitWebSocketTransport.connect('ws://127.0.0.1:9200/ws', appId: 'my-app', token: 'dev-local-token')`
  to [levit_mcp](https://github.com/softilab/levit/blob/main/packages/tools/levit_mcp/README.md)
  for read-only scope, reactive graph, timeline, task tree, and diagnostic tools.

## Wire Protocol & Snapshots

`LevitMonitor.snapshot` returns an immutable `Map<String, dynamic>?` snapshot
(backed by the SPI `LevitStateSnapshot` model) maintaining value-free
dependency metadata and redacted reactive state reconstructed from frozen
`LevitEventEnvelope` records (`LevitEventEnvelope.capture` /
`LevitEventEnvelope.stateChange`). Derived `scope_progress` events (`version: 1`)
emit complete scope records whenever ownership or initialization state changes,
so dropped earlier frames never produce partial deltas. See the inline DartDoc
in `package:levit_monitor/levit_monitor_protocol.dart` and
`package:levit_monitor/spi.dart` for exact wire schemas and flag layouts.

## Design Principles

- **Opt-in instrumentation:** explicit attach/detach with zero cost when unused.
- **Privacy by default:** redaction runs before buffering, snapshots, or export.
- **Transport-agnostic delivery:** bounded queues with explicit drop accounting.

## Inspector data

When monitoring starts before widgets mount, the snapshot retains their current subscriptions. Inspectors use `inspectDependencies` on `LevitStateSnapshot` to navigate ownership, computed reads and subscribed views in either direction. A versioned capability in the snapshot lets newer inspectors identify older producers.

State changes and batch entries include `typedValue` for non-sensitive JSON scalars. A present null is a comparable value. Complex and sensitive values omit the field. `LevitWatchList` in the monitor SPI evaluates these events locally in the inspector. Its results cover delivered events during the lifetime of the inspector session.

Snapshots continue to report `inspectionVersion: 1`. A producer with
`reactiveDetailsVersion: 1` also identifies `var`, `list`, `map`, `set`,
`stream`, `future`, `computed`, `asyncComputed` and `worker` instances.
Missing capability metadata means these details are unavailable. Store
registrations retain their scope and registration key for ownership queries.

`structuredValue.value` is a JSON preview captured at initialization or write
time, including writes inside a batch. It supports scalars, collections and
`LxStatus`. For async state, `hasLastValue` distinguishes a retained null from
no previous value. Previews share a budget of eight levels, 64 visited items
and 1,024 string code units. A cycle or exhausted budget sets
`structuredValue.truncated`. Application objects keep their display text.
Sensitive reactives omit previews and typed values. Enabling sensitivity also
scrubs retained events and queued snapshots for that reactive.

A worker reports its source ID and an outgoing `observes` relationship.
`workerStatisticsEnabled` reflects the worker's monitoring setting. When
enabled, its preview includes run count, last and total duration in
microseconds, last run time, async and processing flags, and a redacted error.
Inspection reads cached state without subscribing or forcing computation.

A route visibility signal belongs to the mounted route widget. Follow its
incoming `owns` relationship to the widget, then to the associated route
scope. The widget keeps the same inspector node across scope replacement.
Unmounting it removes both the signal and its ownership link.

Apps using the task kit can forward `levit.tasks/transition` with
`LevitTaskTelemetry.attach(emit: LevitMonitor.emitCustomEvent)`. Configure
`historyCapacity` to retain transitions for late inspectors. The timeline and task history each keep up to
`historyCapacity` events. Live and reconnect snapshots carry recent task
transitions even after unrelated traffic has filled the timeline. Group them
by `executionId` and deduplicate replay by session and sequence number.
`droppedHistoryEvents` counts evictions from the general timeline.
Snapshots retain confirmed `activeIsolates` independently of history capacity.
An absent field means the producer has not advertised isolate activity. Each
worker start carries its execution ID, attempt and step. An exit records its
outcome and its observed duration in microseconds if startup succeeded.

## Cleanup evidence and early eviction

The stream registry in `example/stream_registry.dart` registers one
registry with a controller. After initialization, the registry creates its
children, removes each evicted reference and awaits its close. Controller
teardown drains outstanding closes and releases the remaining children.

`ownerId` describes attribution. `cleanupOwnerId` records the last direct
controller or store cleanup registration observed while attached. Missing
evidence means unverified, including registry children, older producers and
registrations made before attachment. Registration cannot guarantee that a
custom disposer closes its resource. The unowned warning still checks only
attribution.

Task history is disabled by default. When enabled, sanitized transitions are
retained in snapshots. The optional tree adapter omits application labels
unless `publishLabels` is enabled. Use that option only for public labels.
