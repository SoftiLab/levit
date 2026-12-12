/// Read-only Flutter DevTools extension host and Dart VM Service transport for
/// live Levit runtime inspection.
///
/// Add `levit_devtools` to a Dart or Flutter application and call
/// [LevitDevTools.attach] during bootstrap (automatically a no-op in release
/// builds) to expose redacted scopes, reactive state, event history, and
/// diagnostics over `dart:developer`. For task inspection, also call
/// `LevitTaskTelemetry.attach(emit: LevitMonitor.emitCustomEvent)` during
/// debug bootstrap, before scheduling work. The Tasks tab then shows the
/// execution, its progress transitions, and its outcome.
///
/// Diagnostics can compare a local metadata baseline with a later observation
/// in the same session. The inspector computes lifecycle findings on demand
/// without changing the monitored app or enabling additional event capture.
///
/// ## Key Components
///
/// - [LevitDevTools]: High-level bootstrap facade (`attach` / `detach` /
///   `status`).
/// - [LevitVmServiceTransport]: `LevitTransport` backed by `dart:developer`
///   service extensions and `postEvent`.
/// - [LevitDevToolsProtocol]: Stable VM Service extension names, event kind,
///   and protocol version constants.
/// - [LevitVmServicePostEvent] & [LevitVmServiceRegisterExtension]: Function
///   typedefs for injecting `dart:developer` hooks in tests.
///
/// @docImport 'src/vm_service_transport.dart';
library;

export 'src/vm_service_transport.dart'
    show
        LevitDevTools,
        LevitDevToolsProtocol,
        LevitVmServicePostEvent,
        LevitVmServiceRegisterExtension,
        LevitVmServiceTransport;
