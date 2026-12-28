import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:levit_monitor/spi.dart';

import 'config.dart';
import 'security.dart';
import 'session_store.dart';

/// Authenticated loopback WebSocket relay receiving `levit_monitor` telemetry.
///
/// {@category Relay & Security}
final class LevitWebSocketRelay {
  /// Relay port, authentication token, origin allowlist, and frame limits.
  final LevitMcpConfig config;

  /// Bounded session store updated as producer envelopes arrive.
  final LevitSessionStore store;
  final HttpServer _server;
  final Map<Object, Future<void> Function([int? code])> _activeConnections = {};
  final Set<StreamSubscription<dynamic>> _subscriptions = {};
  int _upgradingConnections = 0;
  bool _closed = false;
  Future<void>? _closeFuture;
  int _fallbackSessionCounter = 0;

  LevitWebSocketRelay._(this.config, this.store, this._server) {
    _server.listen((request) => unawaited(_serve(request)), onError: (_) {});
  }

  /// Starts listening on `127.0.0.1` at [LevitMcpConfig.port].
  ///
  /// Incoming HTTP requests on `/ws` are validated in order:
  /// 1. `Host` header via [LevitRelaySecurity.isValidLoopbackHost] (`403` on
  ///    failure).
  /// 2. Path equals `/ws` (`404` otherwise).
  /// 3. `Origin` header via [LevitRelaySecurity.isAllowedOrigin] (`403` on
  ///    failure).
  /// 4. Authentication token via [LevitRelaySecurity.isAuthorized] (`401` on
  ///    failure).
  /// 5. Active plus in-flight upgrading connections below
  ///    [LevitMcpConfig.maxConnections] (`503` when full).
  /// 6. Valid WebSocket upgrade request (`400` otherwise).
  ///
  /// A request that cannot be parsed, such as one with an invalid query
  /// encoding, is answered with `400` and never stops the relay.
  ///
  /// Upgraded sockets reserve a connection slot during handshake, enable a 30s
  /// WebSocket keep-alive ping interval, and forward any `?appId=` query
  /// parameter to [attachProducerStream].
  static Future<LevitWebSocketRelay> bind({
    required LevitMcpConfig config,
    required LevitSessionStore store,
  }) async {
    final server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      config.port,
    );
    return LevitWebSocketRelay._(config, store, server);
  }

  /// Bound TCP port on `127.0.0.1`.
  int get port => _server.port;

  /// Loopback WebSocket endpoint URI (without authentication query parameter).
  Uri get wsUri =>
      Uri(scheme: 'ws', host: '127.0.0.1', port: port, path: '/ws');

  /// Number of currently connected producer WebSockets.
  int get activeConnections => _activeConnections.length;

  // An error that escapes a request handler would end the whole process.
  Future<void> _serve(HttpRequest request) async {
    try {
      await _handleRequest(request);
    } catch (_) {
      await _reject(request.response, HttpStatus.badRequest, 'Bad request.');
    }
  }

  Future<void> _handleRequest(HttpRequest request) async {
    final response = request.response;
    response.headers.set('Cache-Control', 'no-store');

    if (!LevitRelaySecurity.isValidLoopbackHost(
      request.headers[HttpHeaders.hostHeader],
      port,
    )) {
      await _reject(response, HttpStatus.forbidden, 'Invalid Host header.');
      return;
    }

    if (request.uri.path != '/ws') {
      await _reject(response, HttpStatus.notFound, 'Not found.');
      return;
    }

    if (!LevitRelaySecurity.isAllowedOrigin(
      request.headers['origin'],
      config.allowWebOrigins,
    )) {
      await _reject(response, HttpStatus.forbidden, 'Origin not allowed.');
      return;
    }

    if (!LevitRelaySecurity.isAuthorized(
      authorizationHeaders: request.headers[HttpHeaders.authorizationHeader],
      queryToken: request.uri.queryParameters['token'],
      expectedToken: config.token,
    )) {
      await _reject(response, HttpStatus.unauthorized, 'Unauthorized.');
      return;
    }

    if (_activeConnections.length + _upgradingConnections >=
        config.maxConnections) {
      await _reject(
        response,
        HttpStatus.serviceUnavailable,
        'Connection capacity reached.',
      );
      return;
    }

    if (!WebSocketTransformer.isUpgradeRequest(request)) {
      await _reject(
        response,
        HttpStatus.badRequest,
        'WebSocket upgrade required.',
      );
      return;
    }

    final appId = request.uri.queryParameters['appId'];
    _upgradingConnections++;
    final WebSocket socket;
    try {
      socket = await WebSocketTransformer.upgrade(request);
    } finally {
      _upgradingConnections--;
    }
    socket.pingInterval = const Duration(seconds: 30);

    attachProducerStream(
      stream: socket,
      send: socket.add,
      closeConnection: ([code]) {
        // A pending keep-alive timer outlives the socket.
        socket.pingInterval = null;
        return socket.close(code);
      },
      appId: appId,
      binary:
          request.uri.queryParameters['levitBinary'] ==
          '${LevitBinaryFrame.version}',
    );
  }

  /// Attaches a decoded message stream as a monitored producer connection.
  ///
  /// Exposed for testing and custom transports; normal traffic arrives via
  /// WebSocket upgrades on `/ws`.
  ///
  /// Wire-protocol handling for each incoming frame:
  /// - Calling [attachProducerStream] after [close] immediately closes the
  ///   stream with `WebSocketStatus.goingAway` (`1001`).
  /// - [binary] defaults to false. When requested via `levitBinary=1`, the
  ///   first JSON acknowledgement advertises the version and byte limit.
  ///   Only then are compact scalar frames accepted. The relay validates
  ///   the entire frame and acknowledges its last sequence after applying
  ///   all records in order. Unsupported frames close with
  ///   `WebSocketStatus.unsupportedData` (`1003`).
  /// - Binary or UTF-8 payloads exceeding [LevitMcpConfig.maxMessageBytes] close with
  ///   `WebSocketStatus.messageTooBig` (`1009`).
  /// - Malformed frames, non-object envelopes, session-capacity errors, or
  ///   attempts to switch `sessionId` mid-connection (each connection is pinned
  ///   to its first `sessionId`) close with
  ///   `WebSocketStatus.policyViolation` (`1008`).
  /// - Envelopes without a non-empty `sessionId` are assigned a fallback
  ///   `session-<N>` identifier for the lifetime of the connection.
  /// - Envelopes carrying an integer `seq` trigger an `{"ack": seq}` reply via
  ///   [send].
  /// - Stream completion or error marks the bound session disconnected in
  ///   [store].
  void attachProducerStream({
    required Stream<dynamic> stream,
    required void Function(String payload) send,
    required Future<void> Function([int? code]) closeConnection,
    String? appId,
    bool binary = false,
  }) {
    if (_closed) {
      _safeClose(closeConnection, WebSocketStatus.goingAway);
      return;
    }
    final connectionKey = Object();
    _activeConnections[connectionKey] = closeConnection;
    String? boundSessionId;
    var released = false;
    var negotiated = false;

    late final StreamSubscription<dynamic> sub;
    void release([int? code]) {
      if (released) return;
      released = true;
      _activeConnections.remove(connectionKey);
      _subscriptions.remove(sub);
      if (boundSessionId != null) {
        store.markDisconnected(boundSessionId!, connectionToken: connectionKey);
      }
      unawaited(sub.cancel().catchError((_) {}));
      _safeClose(closeConnection, code);
    }

    sub = stream.listen(
      (message) {
        if (released) return;
        if (message is! String && !(negotiated && message is Uint8List)) {
          release(WebSocketStatus.unsupportedData);
          return;
        }
        if (message.length > config.maxMessageBytes ||
            (message is String &&
                utf8.encode(message).length > config.maxMessageBytes)) {
          release(WebSocketStatus.messageTooBig);
          return;
        }
        try {
          if (message is Uint8List) {
            final events = LevitBinaryFrame.decode(message);
            // The decoder checks that all records share one session.
            final id = events.first.sessionId;
            if (id != boundSessionId) {
              throw const FormatException(
                'Connection cannot switch sessionId.',
              );
            }
            for (final event in events) {
              store.applyEnvelope(
                id,
                event,
                appId: appId,
                connectionToken: connectionKey,
              );
            }
            _safeSend(
              send,
              closeConnection,
              jsonEncode({'ack': events.last.seq}),
            );
            return;
          }
          final decoded = jsonDecode(message as String);
          if (decoded is! Map<String, dynamic>) {
            throw const FormatException('Envelope must be a JSON object.');
          }
          final envelope = LevitEventEnvelope(decoded);
          final incomingSessionId = envelope.data['sessionId'];
          final String resolvedId;
          if (incomingSessionId is String && incomingSessionId.isNotEmpty) {
            if (boundSessionId != null && boundSessionId != incomingSessionId) {
              throw const FormatException(
                'Connection cannot switch sessionId.',
              );
            }
            resolvedId = incomingSessionId;
          } else {
            resolvedId =
                boundSessionId ??= 'session-${++_fallbackSessionCounter}';
          }
          store.applyEnvelope(
            resolvedId,
            envelope,
            appId: appId,
            connectionToken: connectionKey,
          );
          boundSessionId = resolvedId;

          final seq = envelope.data['seq'];
          if (seq is int) {
            final offer = binary && !negotiated;
            negotiated = binary;
            _safeSend(
              send,
              closeConnection,
              jsonEncode({
                'ack': seq,
                if (offer) 'levitBinary': LevitBinaryFrame.version,
                if (offer) 'maxMessageBytes': config.maxMessageBytes,
              }),
            );
          }
        } catch (_) {
          release(WebSocketStatus.policyViolation);
        }
      },
      onError: (_) => release(),
      onDone: release,
      cancelOnError: false,
    );
    _subscriptions.add(sub);
  }

  static Future<void> _reject(
    HttpResponse response,
    int statusCode,
    String body,
  ) async {
    try {
      response.statusCode = statusCode;
      response.write(body);
      await response.close();
    } catch (_) {
      // Ignore socket disconnects while rejecting HTTP handshakes.
    }
  }

  static void _safeSend(
    void Function(String) send,
    Future<void> Function([int? code]) closeConnection,
    String payload,
  ) {
    try {
      send(payload);
    } catch (_) {
      _safeClose(closeConnection);
    }
  }

  static void _safeClose(
    Future<void> Function([int? code]) closeConnection, [
    int? code,
  ]) {
    try {
      unawaited(closeConnection(code).catchError((_) {}));
    } catch (_) {
      // Ignore close failures on already-broken sockets.
    }
  }

  /// Closes the loopback HTTP listener and all active producer sockets.
  ///
  /// Idempotent: concurrent or subsequent calls return the same shutdown
  /// future and await completion of the ongoing close. Active producer
  /// connections are closed with `WebSocketStatus.goingAway` (`1001`) before
  /// cancelling subscriptions and closing the underlying `HttpServer`.
  Future<void> close() {
    if (_closeFuture != null) return _closeFuture!;
    _closed = true;
    return _closeFuture = () async {
      final closers = _activeConnections.values.toList();
      _activeConnections.clear();
      for (final closeConnection in closers) {
        _safeClose(closeConnection, WebSocketStatus.goingAway);
      }
      final subs = _subscriptions.toList();
      _subscriptions.clear();
      for (final sub in subs) {
        await sub.cancel();
      }
      await _server.close(force: true);
    }();
  }
}
