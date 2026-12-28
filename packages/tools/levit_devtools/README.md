# levit_devtools

[![Pub Version](https://img.shields.io/pub/v/levit_devtools)](https://pub.dev/packages/levit_devtools)
[![Platforms](https://img.shields.io/badge/platforms-flutter%20%7C%20dart-blue)](https://pub.dev/packages/levit_devtools)
[![License: MIT](https://img.shields.io/badge/license-MIT-purple.svg)](https://opensource.org/licenses/MIT)
[![codecov](https://codecov.io/gh/softilab/levit/graph/badge.svg?token=O8WLU54V7O&flags=levit_devtools)](https://codecov.io/gh/softilab/levit)

Read-only Flutter DevTools extension and Dart VM Service transport for live Levit runtime inspection. Requires **Dart 3.4+**.

- **Zero-server setup:** Connects directly over the Dart VM Service (`dart:developer`) on iOS, Android, macOS, Windows, Linux, emulators, and Flutter Web — no local ports, tokens, or CORS setup needed.
- **Read-only & privacy-safe:** Never mutates application state and respects `levit_monitor` redaction for `isSensitive: true` reactives and sensitive tasks.

---

## Inspect a Flutter task

Add `levit_devtools` and `levit_monitor` alongside `levit_flutter`, then attach in debug mode before creating your root scope (`LevitDevTools.attach()` is automatically a no-op in release builds):

```dart
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:levit_devtools/levit_devtools.dart';
import 'package:levit_flutter/levit_flutter.dart';
import 'package:levit_flutter/tasks.dart';
import 'package:levit_monitor/levit_monitor.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (kDebugMode) {
    await LevitDevTools.attach();
    LevitTaskTelemetry.attach(emit: LevitMonitor.emitCustomEvent);
  }
  runApp(
    MaterialApp(
      home: LScopedView<ReportController>.put(
        ReportController.new,
        builder: (_, controller) => Scaffold(
          body: Center(
            child: FilledButton(
              onPressed: controller.prepare,
              child: const Text('Prepare report'),
            ),
          ),
        ),
      ),
    ),
  );
}

class ReportController extends LevitController with LevitTasksMixin {
  Future<void> prepare() => runJoin<void>('prepare-report', (task) async {
    task.reportProgress(0.5);
    await Future<void>.delayed(const Duration(milliseconds: 250));
    task.throwIfCancelled();
    task.reportProgress(1);
  });
}
```

Run in debug mode, open Flutter DevTools, enable **levit_devtools** under **DevTools Extensions**, and inspect the live app. For a pure Dart VM session, run `dart --enable-vm-service example/example.dart`.

---

## Inspector Tabs & Features

| Tab | What You Can Inspect |
| :-- | :-- |
| **State Explorer** | Browse scopes, controllers, stores, and reactives; drill into collection previews; follow computed `reads`, worker `observes`, and mounted view links. |
| **Tasks** | Select task groups and follow individual executions through attempts, retries, progress, isolate steps, and outcomes (retains up to 500 task transitions independently of Timeline). |
| **Diagnostics** | Capture and compare lifecycle baselines, filter live findings by severity, adjust listener thresholds, and jump straight to affected objects. |
| **Timeline** | Search retained events and redacted payloads; filter to **Logs** or **Task transitions**. |

- **Conditional Watches:** Choose **Add watch** on any non-sensitive scalar reactive (for example `== 0.5` or `> 1`) and open the **Watches** drawer from any tab (up to 50 hits per watch, 5 preceding events per hit).
- **Shortcuts & export:** Press `/` to search in State Explorer or Timeline; use **Pause**, **Refresh**, and **Copy JSON** in the toolbar to export the redacted snapshot and latest comparison report.

---

## Compare a Route Before and After Teardown

1. Open **Diagnostics** and select **Capture baseline** before opening the route or flow.
2. Open the route, exercise it, leave it, and wait for cleanup, then select **Compare**.
3. Inspect signed deltas, **Changed records**, and lifecycle findings (growing listener counts, growing factory instances, lost cleanup registrations, or persistent pending scopes/isolates).
4. Repeat the flow against the same baseline to confirm stability, then select **Clear baseline**.

Baselines are metadata-only (no values or previews) and independent from any connected `levit_mcp` client. Confirm suspected leaks in an awaited teardown test.

---

## Composing with Other Transports (Such as `levit_mcp`)

Pass additional transports via `extraTransportsBuilder` so they are constructed only when monitoring attaches:

```dart
await LevitDevTools.attach(
  historyCapacity: 500,
  extraTransportsBuilder: () => [
    LevitConsoleTransport(),
  ],
);
```

Check attachment readiness at runtime with `await LevitDevTools.status()` (returns local/VM-service/WebSocket readiness booleans without exposing tokens or business data).

### Optional experimental field labels

In native debug builds on a trusted debugger, launch with `--dart-define=LEVIT_INFER_NAMES=true` (Dart: `-DLEVIT_INFER_NAMES=true`) to display inferred controller field names for unnamed, non-sensitive reactives. Explicit `name:` labels always take precedence and inferred labels are never exported in telemetry.
