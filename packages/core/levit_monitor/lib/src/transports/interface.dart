part of '../monitor_library.dart';

/// Interface for dispatching diagnostic events to external sinks.
///
/// [LevitTransport] defines how [LevitMonitorEvent]s are delivered to developers,
/// logs, or visualization tools. Implementations can range from simple
/// console printing to complex network-based telemetry.
///
/// ```dart
/// class MemoryTransport extends LevitTransport {
///   final List<Map<String, dynamic>> events = [];
///
///   @override
///   void send(LevitMonitorEvent event) {
///     events.add(event.freeze().toJson());
///   }
/// }
/// ```
///
/// {@category Middleware & Monitoring}
abstract class LevitTransport {
  /// Dispatches [event] to the transport destination.
  ///
  /// When driven by [LevitMonitor], [event] is always a frozen
  /// [LevitFrozenMonitorEvent] and the monitor awaits a returned [Future]
  /// before pumping the next event (backpressure).
  FutureOr<void> send(LevitMonitorEvent event);

  /// Completes when all admitted sends have reached the destination buffer.
  Future<void> flush() async {}

  /// Events dropped by this transport since creation.
  int get droppedEvents => 0;

  /// Releases resources and closes any active connections.
  ///
  /// This method should be called when the transport is no longer needed,
  /// typically during [LevitMonitor.detach].
  Future<void> close() async {}

  /// Stream that emits when a connection is established or re-established.
  ///
  /// Emitting on [onConnect] prompts [LevitMonitorMiddleware] to drop older
  /// queued delta events and send a fresh reconnect snapshot.
  Stream<void> get onConnect => const Stream<void>.empty();
}
