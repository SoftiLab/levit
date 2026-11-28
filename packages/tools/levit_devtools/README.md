# levit_devtools

[![Pub Version](https://img.shields.io/pub/v/levit_devtools)](https://pub.dev/packages/levit_devtools)
[![Platforms](https://img.shields.io/badge/platforms-flutter%20%7C%20dart-blue)](https://pub.dev/packages/levit_devtools)
[![License: MIT](https://img.shields.io/badge/license-MIT-purple.svg)](https://opensource.org/licenses/MIT)

Read-only Flutter DevTools extension and Dart VM Service transport for live
Levit runtime inspection. Requires Dart 3.4+.

## Features

- **Zero-server connection:** Uses the Dart VM Service protocol
  (`dart:developer` `registerExtension` and `postEvent`)—works automatically on
  iOS, Android, macOS, Windows, Linux, emulators, and Flutter Web without ports,
  tokens, or CORS configuration.
- **Strictly read-only & privacy-safe:** Respects `levit_monitor` redaction for
  `isSensitive: true` reactives and never mutates application state.
- **Inspector tabs:**
  - **Scopes** — Live DI scope hierarchy, registrations, aliases, and closing state.
  - **Reactives** — Filterable redacted reactive variables, listener counts, and computed dependency edges.
  - **Tasks** — Active task groups bridged via `levit.tasks/tree` custom events.
  - **Timeline** — Live searchable, pausable event stream with JSON detail view.
  - **Dependencies** — Search for a scope, registration, reactive, or subscribed view. Select a row to see incoming and outgoing ownership, computed reads, and mounted view subscriptions. Follow any neighbor to inspect its relationships.
  - **Watches** — Select a reactive in Dependencies, choose **Add watch**, and enter a JSON scalar such as `0.5` or `"ready"`. Each match retains the change and up to five preceding event summaries. The inspector keeps the latest 50 hits and counts evictions. Watches keep recording while the timeline is paused and end when the reactive is disposed. Each inspector owns its watches independently.
  - **Diagnostics** — Live deterministic anomaly checks shared with `levit_mcp` (`unowned_reactives`, `closing_scopes`, `pending_initializations`, `high_listener_count`, `recent_errors`, `dropped_telemetry`).

## Quick Start

Add `levit_devtools` to your app:

```yaml
dependencies:
  levit_flutter: ^0.1.0
  levit_devtools: ^0.1.0
```

Attach in `main()` before `runApp` (automatically a no-op in `--release` builds):

```dart
import 'package:flutter/material.dart';
import 'package:levit_devtools/levit_devtools.dart';
import 'package:levit_flutter/levit_flutter.dart';

Future<void> main() async {
  Levit.enableAutoLinking();
  await LevitDevTools.attach();
  runApp(const MyApp());
}
```

Then open **Flutter DevTools** and select the **levit_devtools** tab.

## Composing with Other Transports

Pass additional transports (such as `LevitConsoleTransport` or
`LevitWebSocketTransport` for `levit_mcp`) to `LevitDevTools.attach`:

```dart
await LevitDevTools.attach(
  extraTransports: [LevitConsoleTransport()],
  historyCapacity: 500,
);
```

Or wire `LevitVmServiceTransport` directly into `LevitMonitor.attach(...)`.
