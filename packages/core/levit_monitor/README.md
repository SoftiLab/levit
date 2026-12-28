# levit_monitor

[![Pub Version](https://img.shields.io/pub/v/levit_monitor)](https://pub.dev/packages/levit_monitor)
[![Platforms](https://img.shields.io/badge/platforms-dart-blue)](https://pub.dev/packages/levit_monitor)
[![License: MIT](https://img.shields.io/badge/license-MIT-purple.svg)](https://opensource.org/licenses/MIT)
[![codecov](https://codecov.io/gh/softilab/levit/graph/badge.svg?token=O8WLU54V7O&flags=levit_monitor)](https://codecov.io/gh/softilab/levit)

`levit_monitor` is the opt-in runtime telemetry, redaction, snapshot, and transport pipeline for Levit applications. It is intentionally **not** bundled by `levit` or `levit_flutter` and has zero dependency on `levit_dart`.

It powers [`levit_devtools`](https://pub.dev/packages/levit_devtools), [`levit_mcp`](https://pub.dev/packages/levit_mcp), and custom production logging or observability pipelines.

---

## Quick Start

```yaml
dependencies:
  levit: ^0.5.0
  levit_monitor: ^0.5.0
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

Pipeline: runtime event → filter → redaction & immutable JSON envelope capture → bounded transport queue.

Returning `false` from a write filter still allows a separately accepted batch to include the write. If the filter throws, the monitor drops that write from the batch too and reports the failure on flush or detach.

---

## Transports & Platform Imports

- **Browser-safe default (`package:levit_monitor/levit_monitor.dart`):** Zero `dart:io` imports. Includes `LevitConsoleTransport`, `LevitWebSocketTransport`, `LevitMultiTransport`, and custom `LevitTransport` base class.
- **File transport (`package:levit_monitor/levit_monitor_io.dart`):** Exports `LevitFileTransport`, writing newline-delimited JSON capped at `maxBytes` (`50 MiB` by default; pass `null` only when an external rotator manages the file).
- **WebSocket binary batching:** Pass `preferBinary: true` to `LevitWebSocketTransport.connect` to negotiate compact binary frames grouping up to 64 small scalar updates during high-frequency bursts while keeping JSON fallback and exact sequence acknowledgements.

```dart
Future<void> startInspection(String token) => LevitMonitor.attach(
  transport: LevitWebSocketTransport.connect(
    'ws://127.0.0.1:9200/ws',
    appId: 'my_app',
    token: token,
    preferBinary: true,
  ),
  historyCapacity: 500,
);
```

Check `LevitMonitor.isAttached` and `LevitMonitor.webSocketConnections` to verify local attachment and socket readiness. Always `await LevitMonitor.detach()` when inspection ends.

---

## Custom Events & Task Telemetry

Emit dependency-neutral domain events into the same filter, redaction, and transport pipeline:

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

- Pass `sensitive: true` to redact the full payload and error details.
- Values serialize safely with cycle, 32-level nesting (`'<max depth>'`), and non-finite number guards (`LevitLogEvent` also expands `toJson()` and redacts sensitive reactives within it).
- Apps using `levit_dart` / `levit` / `levit_flutter` can forward task transitions and isolate steps with `LevitTaskTelemetry.attach(emit: LevitMonitor.emitCustomEvent)` (from `tasks.dart`).

---

## Privacy, Retention & Error Isolation

- **Privacy first:** Mark private reactives at construction (`LxVar(token, isSensitive: true)` or `.lxVar(isSensitive: true)`) so initial creation events are redacted before buffering or export. Derived `LxComputed` values automatically inherit sensitivity, and enabling sensitivity later scrubs retained snapshots and queued events.
- **Non-intrusive observation:** Attaching `LevitMonitor` never changes the auto-linking setting and never hides reactive listener errors from application code. Filter callback errors drop the event safely and surface on the next awaited `flush()` or `detach()` inside `LevitMonitorException`.
- **Bounded defaults:** History (`historyCapacity: 0`) and worker statistics (`enableWorkerStatistics: false`) default off; `maxPendingEvents` defaults to `1024`, and `LevitWebSocketTransport` buffers up to `256` events with explicit drop accounting (`droppedEvents`).
- **Production usage:** Unfiltered high-frequency reactive telemetry adds overhead; use `LevitMonitor.setFilter(...)` in production to forward only low-volume lifecycle, error, or domain events.

---

## Snapshots & Diagnostics

`LevitMonitor.snapshot` returns an immutable redacted map of active scopes, registrations, reactive metadata/previews (bounded to 8 levels, 64 items, and 1,024 string code units), ownership attribution (`ownerId` and direct `cleanupOwnerId`), dependency edges, and active isolate starts.

Both [`levit_devtools`](https://pub.dev/packages/levit_devtools) and [`levit_mcp`](https://pub.dev/packages/levit_mcp) consume this protocol to power live state exploration, conditional watches, deterministic anomaly checks, and before/after baseline lifecycle comparisons. See `package:levit_monitor/levit_monitor_protocol.dart` for exact wire schemas.
