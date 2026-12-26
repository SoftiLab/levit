## 0.5.0

See the [0.5.0 upgrade guide](https://github.com/softilab/levit/blob/main/docs/using/UPGRADING.md#upgrading-to-levit-050) for migration notes.

### Changed

- Align with `Lx.enableWorkerStats`, `alias` scope registration source, and
  `dispose()` reactive cleanup across `levit_reactive`, `levit_scope`, and
  `levit_dart_core`.

Requires `levit_reactive`, `levit_scope` and `levit_dart_core` at `^0.5.0`.

## 0.4.0

The planned 0.3.1 release was skipped. Its changes are included here. See the
[0.4.0 upgrade guide](https://github.com/softilab/levit/blob/main/docs/using/UPGRADING.md#upgrading-to-levit-040)
for migration notes.

### Breaking

- Attaching the monitor no longer keeps listener errors from the code that wrote
  the value. Your own `onReactiveError` middleware still handles them.
- `LevitFileTransport` stops at 50 MiB by default. Set `maxBytes` to change the
  limit, or pass `null` if something else rotates the file.
- `LevitLogEvent.toJson()` expands objects that have a `toJson()` method and
  redacts sensitive reactives in the result. It used to return the object.

### Fixed

- Drop and count an event when the filter throws, and report the error from the
  next `flush` or `detach`, instead of breaking the application write.
- Record a write only if it was applied.
- Report a message that the relay finds too large to `onError`, and keep slowing
  down retries until the relay acknowledges an event.

Requires `levit_reactive`, `levit_scope` and `levit_dart_core` at `^0.4.0`.

## 0.3.0

- Reuse JSON across transports, streamline scalar encoding and write each
  UTF-8 file record once.
- Add opt-in `preferBinary` WebSocket delivery for grouped scalar updates
  with a compatible relay. JSON remains the default.
- Require `levit_reactive`, `levit_scope`, and `levit_dart_core` at `^0.3.0`.

## 0.2.0

- Add an inspector SPI for comparing lifecycle metadata within one session, with bounded evidence and no retained application values.
- Report synchronous dependency setup failures separately from readiness. Include pending registration work in scope diagnostics and share timeline paging across inspectors.
- Remove aliases from live and replayed snapshots when eager registration fails.

## 0.1.1

- Preserve task sensitivity and observed cleanup registrations in live and retained data. Expose local attachment and built-in WebSocket readiness.

## 0.1.0

- **Breaking:** Requires Dart 3.4+.
- **Breaking:** Await `attach`, `flush`, `detach`, `updateTransport`, and transport `close`; aggregate delivery and cleanup failures in `LevitMonitorException`.
- **Breaking:** Keep browser imports free of `dart:io`; move `LevitFileTransport` to `package:levit_monitor/levit_monitor_io.dart`.
- Reduce monitoring overhead per state change by about half: format event timestamps from a per-second cache (same ISO-8601 text), cache value type names, and look up scalar event fields without hashing.
- Freeze redacted envelopes before bounded queues/history; default history (`historyCapacity: 0`) and worker statistics off.
- Add reconnect snapshots (`historyComplete: false`), delivery acknowledgements, and drop accounting (`droppedEvents`).
- Add `scope_progress` wire events, reactive metadata observation, optional write stack traces, and an application task-bridge example.
- Remove `package:logger` and `package:web_socket_channel` runtime dependencies (built-in console formatter + `dart:io` / `dart:js_interop` `LevitWebSocketConnection`), making `levit_monitor` free of third-party runtime dependencies.
- Harden `LevitStateSnapshot` with eager `scope_progress` validation, atomic snapshot restore, `scope_dispose` variable pruning, and bounded `maxVariables`.
- Add optional `token` authentication parameter to `LevitWebSocketTransport.connect`.
- Updated internal package constraints to `^0.1.0`.

## 0.0.12

- **Breaking:** attaching monitoring no longer enables auto-linking implicitly.
- Verify monitoring preserves explicit bootstrap configuration.
- Updated internal runtime constraints to `^0.0.12`.

## 0.0.11

- Add dependency-neutral `CustomMonitorEvent` and
  `LevitMonitor.emitCustomEvent` for application-layer adapters.
- Add stable namespaces/names, severity levels, safe structured serialization,
  complete sensitive-payload redaction, and custom-event transport formatting.
- Keep `levit_monitor` independent of higher-level kits such as `levit_dart`;
  task events are bridged by applications that import both.
- Updated internal package constraints to `^0.0.11`.

## 0.0.10
- Coordinated release version bump.
- Updated internal package constraints to `^0.0.10`.

## 0.0.9
- Coordinated release version bump.
- Updated internal package constraints to `^0.0.9`.

## 0.0.8
- Routed multi-transport failure diagnostics through structured debug logging.
- Coordinated release version bump.
- Updated internal package constraints to `^0.0.8`.

## 0.0.7

### Fixes
- **FIX**: Safely surfaced websocket connection errors via `onReady` and `onError` callbacks in `WebSocketTransport`.

## 0.0.6

### Breaking Changes
- Renamed `DependencyType.state` to `DependencyType.store`.

### New Features
- Added `LevitMonitor.setObfuscator` and `obfuscate` API to handle sensitive data in snapshots and events.
- Updated snapshot and event models to support `isSensitive` property.

## 0.0.5
- Production-ready documentation (Effective Dart compliance)
- Added `topics` to pubspec for improved discoverability
- Performance and stability improvements

## 0.0.4

- Added WebSocket transport for real-time DevTools communication.
- New `LevitReactiveMiddleware` for tracking reactive changes.
- Isolate-based transports for non-blocking monitoring.
- Enhanced event serialization for the DevTools.

## 0.0.1

- Initial release with WebSocket transport for DevTools communication.
