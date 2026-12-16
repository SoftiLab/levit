/// Monitoring and diagnostics runtime for Levit applications.
///
/// Captures structured events from dependency injection and reactive state
/// systems through [LevitMonitor], redacting sensitive data via
/// [LevitObfuscator] into immutable [LevitEventEnvelope]s and forwarding them
/// through configurable [LevitTransport]s ([LevitConsoleTransport],
/// [LevitWebSocketTransport], [LevitMultiTransport]; see
/// `package:levit_monitor/levit_monitor_io.dart` for `LevitFileTransport`).
///
/// Auto-linking is enabled by default in `levit_dart_core`; attaching
/// monitoring preserves the application's auto-linking preference (including
/// an explicit `Levit.disableAutoLinking()` opt-out). `levit_monitor` is
/// intentionally independent of `levit_dart` — bridge task events through
/// [LevitMonitor.emitCustomEvent] at the application boundary.
///
/// ```dart
/// await LevitMonitor.attach(
///   transport: LevitConsoleTransport(minLevel: LevitLogLevel.info),
/// );
/// ```
///
/// MCP and custom inspector models live in `package:levit_monitor/spi.dart`.
///
/// @docImport 'src/monitor_library.dart';
library;

export 'src/monitor_library.dart'
    show
        LevitBinaryWebSocketConnection,
        LevitConsoleTransport,
        LevitDependencyEvent,
        LevitEventEnvelope,
        LevitLogEvent,
        LevitLogFormatter,
        LevitLogLevel,
        LevitLogLevelConfig,
        LevitLogOutput,
        LevitMonitor,
        LevitMonitorEvent,
        LevitMonitorException,
        LevitMultiTransport,
        LevitObfuscator,
        LevitReactiveEvent,
        LevitTransport,
        LevitWebSocketConnection,
        LevitWebSocketTransport;
