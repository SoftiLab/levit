import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'websocket_close.dart';
import 'websocket_connection.dart';

/// Opens a WebSocket connection using `dart:io`, passing [token] via
/// `Authorization: Bearer` header rather than URL query parameters.
LevitWebSocketConnection connectWebSocket(Uri uri, {String? token}) =>
    _IoWebSocketConnection(uri, token: token);

final class _IoWebSocketConnection implements LevitBinaryWebSocketConnection {
  final StreamController<Object?> _incoming = StreamController<Object?>();
  final Completer<void> _ready = Completer<void>();
  WebSocket? _socket;
  StreamSubscription<dynamic>? _subscription;
  bool _closed = false;

  _IoWebSocketConnection(Uri uri, {String? token}) {
    _ready.future.ignore();
    unawaited(_connect(uri, token: token));
  }

  Future<void> _connect(Uri uri, {String? token}) async {
    try {
      final headers = (token != null && token.isNotEmpty)
          ? <String, dynamic>{'Authorization': 'Bearer $token'}
          : null;
      final socket = await WebSocket.connect(uri.toString(), headers: headers);
      if (_closed) {
        await socket.close();
        return;
      }
      _socket = socket;
      _subscription = socket.listen(
        _incoming.add,
        onError: _incoming.addError,
        onDone: () {
          if (_incoming.isClosed) return;
          final error = webSocketRejection(socket.closeCode);
          if (error != null) _incoming.addError(error);
          unawaited(_incoming.close());
        },
        cancelOnError: false,
      );
      _ready.complete();
    } catch (error, stackTrace) {
      if (!_ready.isCompleted) {
        _ready.completeError(error, stackTrace);
      }
      if (!_incoming.isClosed) {
        unawaited(_incoming.close());
      }
    }
  }

  @override
  Stream<Object?> get stream => _incoming.stream;

  @override
  Future<void> get ready => _ready.future;

  @override
  void send(String data) => _send(data);

  @override
  void sendBinary(Uint8List data) => _send(data);

  void _send(Object data) {
    final socket = _socket;
    if (_closed || socket == null) {
      throw StateError('WebSocket connection is not open.');
    }
    socket.add(data);
  }

  @override
  Future<void> close([int? code, String? reason]) async {
    if (_closed) return;
    _closed = true;
    if (!_ready.isCompleted) {
      _ready.completeError(
        StateError('WebSocket connection closed before ready.'),
      );
    }
    await _subscription?.cancel();
    await _socket?.close(code, reason);
    if (!_incoming.isClosed) {
      unawaited(_incoming.close());
    }
  }
}
