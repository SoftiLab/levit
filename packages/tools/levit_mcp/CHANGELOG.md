## 0.3.1

- Report `0.3.1` by default in the MCP handshake.
- Require `levit_monitor` at `^0.3.1`.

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
