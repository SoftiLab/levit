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

## Using the inspector

| Tab | What to inspect |
| --- | --- |
| **State Explorer** | Browse scopes, controllers, stores and reactives. Expand lists, maps and sets to inspect individual entries in the captured preview. Use the breadcrumb to return to the collection. Related events on an entry show the collection's history. Follow computed reads, worker sources and mounted views through their relationship links. |
| **Tasks** | Choose a task group to see its summary and filter its executions by status. Select a run to follow its attempts, retries, progress and outcome. The details stay on that execution as siblings finish or the run leaves the active filter. An active isolate shows its step number. Its exit records the outcome and observed duration, including when the parent task continues. Apps that only publish group snapshots can still inspect their task trees. |
| **Diagnostics** | Filter findings by severity, adjust the listener threshold and follow evidence to the affected objects. |
| **Timeline** | Search retained events and expand their redacted payloads. Choose **Logs** for application logs or **Task transitions** for individual attempts. |

Tasks retains the latest 500 task transitions in the inspector. While an
execution is selected, its latest 500 transitions stay available even when
other executions fill that history. Clearing Timeline leaves Tasks intact.
Refreshing or reconnecting to the same app session merges transitions by
sequence number. A fresh inspector starts with the history the app still holds.

Choose **Add watch** on a scalar reactive and enter a JSON value such as
`0.5` or `"ready"`. Open the **Watches** drawer from any tab to see matches
and up to five preceding events for each hit. The drawer retains the latest
50 hits per watch and shows how many older hits were dropped. Watches continue
recording while paused and retain their history when the reactive is disposed.
Watches in a separate MCP client are independent.

Press `/` to focus search in **State Explorer** or **Timeline**.
The toolbar shows the connection state and provides **Pause**, **Refresh** and
**Copy JSON**. The JSON export includes the current redacted snapshot. The
inspector labels detail unavailable when an older monitor omits it.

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
