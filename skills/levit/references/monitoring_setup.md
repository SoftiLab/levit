# Connect a Levit inspector

For an already connected producer, go directly to [runtime investigations](monitoring_and_mcp.md).
Use the application's existing bootstrap when possible. Attaching a new monitor
replaces the current transport. Monitoring preserves the auto-linking setting.

## MCP relay

Use the project's configured server or activate `levit_mcp` with
`dart pub global activate levit_mcp` (Dart 3.7+). Configure the MCP client to
launch one stdio server. Supply a private `LEVIT_MCP_TOKEN` through its local
environment. Keep it out of source control, logs, user reports and release builds.

```json
{
  "mcpServers": {
    "levit": {"command": "levit_mcp", "args": ["--port", "9200"]}
  }
}
```

The server binds to IPv4 loopback. If no token is set, it generates one on
startup and prints it on stderr. For Flutter Web, add `--allow-web-origin`
and the exact origin (such as `http://localhost:8080`) to the same server's
arguments. Check the host and port from the app's network environment.

## Debug app

Supply the same token as a Dart compile-time define in the local debug
configuration. Call this helper before creating the monitored scopes.
For Dart use `package:levit/tasks.dart` and the application's debug guard.
Enable worker statistics only when investigating worker activity.

```dart
import 'package:flutter/foundation.dart';
import 'package:levit_flutter/tasks.dart';
import 'package:levit_monitor/levit_monitor.dart';

Future<void> startInspection() async {
  const token = String.fromEnvironment('LEVIT_MCP_TOKEN');
  if (!kDebugMode || token.isEmpty) return;
  await LevitMonitor.attach(
    transport: LevitWebSocketTransport.connect(
      const String.fromEnvironment('LEVIT_MCP_URL',
          defaultValue: 'ws://127.0.0.1:9200/ws'),
      appId: 'my_app',
      token: token,
    ),
    historyCapacity: 500,
  );
  LevitTaskTelemetry.attach(emit: LevitMonitor.emitCustomEvent);
}

Future<void> stopInspection() async {
  LevitTaskTelemetry.detach();
  await LevitMonitor.detach();
}
```

For bursts of scalar updates, set `preferBinary: true` on
`LevitWebSocketTransport.connect` with acknowledgements enabled. The relay
negotiates support on each connection. Older relays continue using JSON.
Attach the socket directly for grouped delivery. With multiple destinations
each event is still delivered separately.

The task bridge reports execution metadata across engines in this isolate.
Set `LevitTaskMetadata(sensitive: true)` on private tasks. Reattach the bridge
when the user changes to rotate opaque identifiers. Mark sensitive reactives
at construction with `isSensitive: true`. Log data is redacted inside `toJson()`
results too. Names remain visible. The monitor
records listener errors without hiding them from the app. `LevitFileTransport`
stops at 50 MiB unless you set `maxBytes`.

If `list_sessions` is empty, check `LevitMonitor.isAttached` first, then
`LevitMonitor.webSocketConnections`. An empty list means no built-in socket
was configured. A false entry indicates that destination is not ready.
Check matching token configuration, port and web origin locally. If task
data alone is missing, check the bridge, event filters and history capacity
on both sides before reproducing again.

## Flutter DevTools

For VM Service inspection alone, import `package:levit_devtools/levit_devtools.dart`
and await `LevitDevTools.attach()`. For simultaneous MCP inspection pass the
WebSocket transport in `extraTransports` to that call. Use a single attachment
and the same task bridge. Await `LevitDevTools.detach()` at shutdown.
DevTools and MCP keep independent watch lists.
