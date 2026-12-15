## 0.2.1

- Require `levit_monitor` ^0.2.1 and align the extension version with the
  coordinated 0.2.1 release. No feature changes.

## 0.2.0

- Capture and compare local baselines in Diagnostics. Explore lifecycle findings and include the last comparison in the redacted JSON export.
- Keep errors arriving during refresh in Diagnostics. Include registration work in pending counts and expose forward paging and scope and reactive filters over the VM Service.

## 0.1.1

- Show observed cleanup registrations separately from owner labels. Add a monitoring status query and opt-in native debug field-name inference.

## 0.1.0

- Initial release of `levit_devtools`:
  - Read-only Flutter DevTools extension (Scopes, Reactives, Tasks, Timeline, Diagnostics tabs).
  - `LevitVmServiceTransport` streaming redacted `LevitEventEnvelope` updates and serving `ext.levit.getSnapshot`, `ext.levit.getHistory`, and `ext.levit.getDiagnostics` over `dart:developer`.
  - `LevitDevTools.attach()` convenience bootstrap (automatic no-op in release builds).
