# levit_devtools

[![Pub Version](https://img.shields.io/pub/v/levit_devtools)](https://pub.dev/packages/levit_devtools)
[![Platforms](https://img.shields.io/badge/platforms-flutter%20%7C%20dart-blue)](https://pub.dev/packages/levit_devtools)
[![License: MIT](https://img.shields.io/badge/license-MIT-purple.svg)](https://opensource.org/licenses/MIT)
[![codecov](https://codecov.io/gh/softilab/levit/graph/badge.svg?token=O8WLU54V7O&flags=levit_devtools)](https://codecov.io/gh/softilab/levit)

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
| **Diagnostics** | Compare lifecycle snapshots, filter live findings by severity, adjust the listener threshold and follow evidence to the affected objects. |
| **Timeline** | Search retained events and expand their redacted payloads. Choose **Logs** for application logs or **Task transitions** for individual attempts. |

The **Pending initializations** filter includes work tracked on registrations,
such as a failed factory's cleanup. Select the registration to check its
pending count and owned instances. A synchronous initialization or attachment
failure appears in **Diagnostics** and **Timeline** as `di_instance_init_failed`.
During refresh, the inspector merges new errors with the snapshot by sequence.
It keeps up to 50 error summaries. The recent errors finding shows the
newest ten in chronological order.

For VM Service clients, `ext.levit.getHistory` returns the latest matches by
default. Pass `sinceSeq` for forward pages and reuse `nextSinceSeq` while
`hasMore` is true. `scopeId` matches compact progress records and `reactiveId`
includes whole matching batches once. `truncated` indicates a page limit.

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

## Compare a route before and after teardown

1. With the live session running, open **Diagnostics** and choose **Capture baseline** before opening the route.
2. Open the route, exercise the feature, leave it and wait for cleanup. Choose **Compare**. The report shows both sequence numbers, totals, signed deltas and samples of up to ten records per group.
3. Expand a lifecycle finding to inspect a scope, reactive or execution that is still available. Check **Changed records** even when totals match. Replacing one reactive with another changes IDs without changing the count.
4. Repeat the flow and compare against the same baseline. **Copy JSON** includes the most recent report with its own sequence numbers alongside the current snapshot. Choose **Clear baseline** to release both observations.

The report stays fixed until you compare again. Pausing or refreshing disables
capture and comparison. A new session clears the baseline. DevTools and MCP
keep independent baselines. The report excludes values and previews.
Live severity filters and listener thresholds apply to runtime findings only.

Check for a growing listener count on the same reactive, a factory retaining
more instances, a cleanup registration disappearing while listeners remain,
or work still pending after teardown. A route animation or a longer-lived
owner can explain the observation. Confirm the expected lifetime in a test.

## Inspect a Flutter task

Use a debug Flutter app with these three direct dependencies.

```yaml
dependencies:
  flutter:
    sdk: flutter
  levit_flutter: ^0.2.1
  levit_devtools: ^0.2.1
  levit_monitor: ^0.2.1
```

Use this as `lib/main.dart`. The VM Service connection supplies the inspector, and the task bridge sends progress and completion events to it. Attach both before creating controllers.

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
  runApp(MaterialApp(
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
  ));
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

Run the app in debug mode and tap **Prepare report**. Open Flutter DevTools using the link printed by Flutter. In **DevTools Extensions**, enable **levit_devtools** if prompted. Open its **Tasks** tab, select the group containing **prepare-report**, and select that execution. The row reads **prepare-report succeeded · 100%**. Expand the two progress events in **Task history** to see the reported values of 0.5 and 1. You can open the tab after the task finishes while the app is still running.

For a Dart VM session, run `dart --enable-vm-service example/example.dart` from this package in a terminal. The Dart example runs the same task and keeps the session open until you press Enter. At shutdown it detaches the task bridge before detaching the monitor.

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

## Monitoring status and field labels

Use `await LevitDevTools.status()` to check local monitoring, DevTools
transport attachment, native VM service availability and built-in WebSocket
readiness. An empty list means no built-in socket is configured. A false
entry means its handshake is pending or it is disconnected. Custom
transports are opaque. No addresses, credentials or business data are returned.

The native release example in `example/release_status.dart` keeps monitoring
off by default. An internal build can opt in with
`--define=INTERNAL_MONITORING=true` for Dart or
`--dart-define=INTERNAL_MONITORING=true` for Flutter. A native Flutter
release has no DevTools VM service. Local snapshots and explicitly configured
transports can still work. Never distribute an embedded MCP token.

For experimental field labels, launch a native debug build with
`--dart-define=LEVIT_INFER_NAMES=true` (Dart uses
`-DLEVIT_INFER_NAMES=true`) and refresh the inspector. This permits the VM
debugger to inspect stored controller fields, which can contain private data.
Use only on a trusted debugger. It never invokes getters or lazy initializers.
The inspector matches identity hashes within each observed owner, skips
known collisions and sensitive targets, and prefers explicit names.
Hashes can collide and references can expire. Inspection is bounded to
64 owners and 500 ms per refresh. Inferred names are local display hints,
never identifiers, privacy policy or exported telemetry. Web and unsupported
runtimes can fall back to the owner, reactive kind and ID.
