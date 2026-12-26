## 0.5.0

See the [0.5.0 upgrade guide](https://github.com/softilab/levit/blob/main/docs/using/UPGRADING.md#upgrading-to-levit-050) for migration notes.

### Changed

- Report `0.5.0` by default in the MCP handshake.

Requires `levit_monitor` at `^0.5.0`.

## 0.4.0

The planned 0.3.1 release was skipped. Its changes are included here. See the
[0.4.0 upgrade guide](https://github.com/softilab/levit/blob/main/docs/using/UPGRADING.md#upgrading-to-levit-040)
for migration notes.

### Breaking

- Tools reject unknown arguments instead of ignoring them.
- `inspect_scope_tree` returns at most 200 scopes plus registrations, outer
  scopes first, and reports what it left out. Pass `limit` for up to 2000.
- An app that restarts with the same session ID starts clean: its watches end
  and its recent errors are cleared.

### Added

- Add `--max-message-bytes`. The default grows from 256 KiB to 16 MiB, so that
  larger apps can connect.
- Accept whole numbers written as `7.0` for integer arguments.

### Fixed

- Exit with code 69 and an explanation when the port is in use, and exit
  reliably on a signal or when the input closes.
- Answer requests with an invalid query encoding with `400` instead of ending
  the process.
- At capacity, evict the disconnected session that was inactive the longest.
- Report `0.4.0` by default in the MCP handshake.

Requires `levit_monitor` at `^0.4.0`.

## 0.3.0

- Negotiate compact scalar frames with opted-in producers and acknowledge
  each group after applying every update to the pinned session.
- Require `levit_monitor` at `^0.3.0`.
- Default the MCP handshake version to `0.3.0`.

## 0.2.0

- Add `capture_baseline`, `compare_snapshot` and `clear_baseline` for session-local lifecycle investigations with bounded samples and follow-up queries.
- Discover retained runs in `inspect_task_tree` and trace a single `executionId` with `inspect_task_execution`, including active isolate starts after timeline eviction.
- Return structured results alongside JSON text, include session and sequence context, and suggest read-only follow-ups for diagnostic findings. Support exact reactive IDs and inclusive `untilSeq` event bounds.
- Page forward with `sinceSeq`, including matching scope progress and batch events. Report connection state, pending registration work and synchronous setup failures in diagnostics.

## 0.1.1

- Report 0.1.1 in the MCP handshake by default and require levit_monitor ^0.1.1.

## 0.1.0

- Initial release of `levit_mcp`, the read-only Model Context Protocol (MCP) server for live Levit runtime inspection.
- Accepts authenticated loopback `LevitWebSocketTransport` connections from running Dart and Flutter apps.
- Exposes `list_sessions`, `inspect_scope_tree`, `inspect_reactive_graph`, `query_timeline`, `inspect_task_tree`, and `diagnose_runtime` MCP tools plus session snapshot resources.
