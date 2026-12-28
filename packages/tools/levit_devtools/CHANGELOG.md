## 0.5.0

See the [0.5.0 upgrade guide](https://github.com/softilab/levit/blob/main/docs/using/UPGRADING.md#upgrading-to-levit-050) for migration notes.

### Changed

- Update the bundled DevTools extension to `0.5.0` and require
  `levit_monitor` at `^0.5.0`.

## 0.4.0

Neither 0.3.1 nor 0.4.0 was published to pub.dev. Their changes ship in 0.5.0.

- Update the bundled DevTools extension to `0.4.0` and require
  `levit_monitor` at `^0.4.0`.

## 0.3.0

- Require `levit_monitor` at `^0.3.0`.
- Update the DevTools extension to `0.3.0`.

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
