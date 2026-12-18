/// @docImport '../../levit_monitor.dart';
library;

import 'dart:typed_data';

/// Platform-neutral WebSocket connection interface used by
/// [LevitWebSocketTransport].
///
/// Built-in connectors use `dart:io` on VM/mobile/desktop and `dart:js_interop`
/// on web/Wasm without external package dependencies. Implement this interface
/// to inject a custom socket or test double via
/// [LevitWebSocketTransport.connect] (`connectionBuilder:`).
///
/// {@category Middleware & Monitoring}
abstract interface class LevitWebSocketConnection {
  /// Stream of incoming frames (typically JSON acknowledgement strings).
  Stream<Object?> get stream;

  /// Completes once the underlying WebSocket handshake succeeds, or completes
  /// with an error if the connection fails.
  Future<void> get ready;

  /// Sends a single text frame over the open connection.
  void send(String data);

  /// Closes the underlying connection and releases its resources.
  Future<void> close([int? code, String? reason]);
}

/// Optional extension for connections that can also send binary frames.
///
/// [LevitWebSocketTransport] uses this capability only after the relay
/// confirms support. Text-only connection implementations remain valid.
///
/// {@category Middleware & Monitoring}
abstract interface class LevitBinaryWebSocketConnection
    implements LevitWebSocketConnection {
  /// Sends one complete frame. Throws [StateError] if the socket is closed.
  void sendBinary(Uint8List data);
}
