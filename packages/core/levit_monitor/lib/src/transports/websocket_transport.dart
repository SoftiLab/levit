part of '../monitor_library.dart';

/// Bounded WebSocket delivery to a local MCP relay or inspector.
///
/// Only one frame is in flight at a time. When [requireAcknowledgement] is
/// `true`, the transport waits for a relay `{"ack": seq}` frame within
/// [acknowledgementTimeout]; a missing ack disconnects the socket, drops all
/// in-flight and queued events (recording them in [droppedEvents]), and
/// reconnects with exponential backoff (`1s` up to `32s`). Queue overflow
/// evicts the oldest queued event (or drops the incoming event when
/// the in-flight frame fills [capacity]). Calls to [send] while
/// disconnected drop immediately and resolve normally; upon reconnect,
/// [onConnect] fires so the monitor transmits a fresh snapshot without
/// claiming complete history.
///
/// ```dart
/// await LevitMonitor.attach(
///   transport: LevitWebSocketTransport.connect(
///     'ws://127.0.0.1:9200/ws',
///     appId: 'my-app',
///     token: 'dev-local-token',
///   ),
/// );
/// ```
///
/// {@category Middleware & Monitoring}
class LevitWebSocketTransport extends LevitTransport {
  LevitWebSocketConnection? _connection;
  StreamSubscription<Object?>? _subscription;
  final String? _url;
  final String? _appId;
  final String? _token;
  final LevitWebSocketConnection Function(Uri)? _connectionBuilder;
  final void Function(LevitWebSocketTransport)? _onReady;
  final void Function(Object)? _onError;

  /// Maximum number of queued and in-flight events retained before dropping.
  final int capacity;

  /// Deadline for connection readiness and per-frame relay acknowledgements.
  final Duration acknowledgementTimeout;

  /// Whether each frame waits for a relay `{"ack": seq}` before pumping next.
  final bool requireAcknowledgement;

  /// Requests compact, grouped scalar updates. Defaults to false.
  ///
  /// Requires [requireAcknowledgement], a [LevitBinaryWebSocketConnection]
  /// and a compatible relay acknowledgement. Until negotiated on each
  /// connection, all events use JSON. Each group contains at most 64 events
  /// and waits for the last sequence number. Unsupported events use JSON.
  final bool preferBinary;
  int _binaryBytes = 0;

  bool get _requestBinary => preferBinary && requireAcknowledgement;

  /// Whether cleartext `ws://` connections to non-loopback hosts are permitted.
  final bool allowInsecureRemote;

  /// Base delay for WebSocket reconnect exponential backoff (`1x` to `32x`).
  ///
  /// Exposed through `package:levit_monitor/spi.dart` for deterministic testing
  /// without waiting real seconds. Defaults to `1s`.
  static Duration _reconnectBaseDelay = const Duration(seconds: 1);

  final _onConnectController = StreamController<void>.broadcast();
  final ListQueue<_SocketDelivery> _queue = ListQueue();
  _SocketDelivery? _inFlight;
  Timer? _ackTimer;
  Timer? _reconnectTimer;
  Future<void>? _closeFuture;
  final Set<Future<void>> _cleanup = {};
  final List<AsyncError> _cleanupErrors = [];
  bool _ready = false;
  bool _closing = false;
  int _retryAttempts = 0;
  int _dropped = 0;

  /// Creates a [LevitWebSocketTransport] wrapping an existing
  /// [LevitWebSocketConnection].
  ///
  /// Because no server URL is configured, transports created with this
  /// constructor never auto-reconnect after disconnection.
  /// For [preferBinary], the supplied connection must request version 1
  /// from its peer and support binary sends. Otherwise JSON is used.
  ///
  /// Throws [RangeError] if [capacity] is less than `1`, or [ArgumentError] if
  /// [acknowledgementTimeout] is `<= Duration.zero`.
  LevitWebSocketTransport(
    LevitWebSocketConnection connection, {
    this.capacity = 256,
    this.acknowledgementTimeout = const Duration(seconds: 5),
    this.requireAcknowledgement = true,
    this.preferBinary = false,
  })  : _url = null,
        _appId = null,
        _token = null,
        _connectionBuilder = null,
        _onReady = null,
        _onError = null,
        allowInsecureRemote = false {
    _validate();
    _adopt(connection);
  }

  LevitWebSocketTransport._(
    this._url,
    this._appId,
    this._token,
    this._connectionBuilder,
    this._onReady,
    this._onError,
    this.capacity,
    this.acknowledgementTimeout,
    this.requireAcknowledgement,
    this.allowInsecureRemote,
    this.preferBinary,
  ) {
    _validate();
    _connect();
  }

  void _validate() {
    if (capacity < 1) throw RangeError.value(capacity, 'capacity');
    if (acknowledgementTimeout <= Duration.zero) {
      throw ArgumentError.value(
        acknowledgementTimeout,
        'acknowledgementTimeout',
      );
    }
    if (_url case final rawUrl?) {
      final uri = Uri.parse(rawUrl);
      if (uri.scheme != 'ws' && uri.scheme != 'wss') {
        throw ArgumentError.value(
          rawUrl,
          'serverUrl',
          'WebSocket URL scheme must be ws or wss.',
        );
      }
      if (uri.scheme == 'ws' &&
          !allowInsecureRemote &&
          !_isLoopbackHost(uri.host)) {
        throw ArgumentError.value(
          rawUrl,
          'serverUrl',
          'Cleartext ws:// to non-loopback hosts requires allowInsecureRemote: true.',
        );
      }
    }
  }

  static bool _isLoopbackHost(String host) {
    final normalized = host.toLowerCase();
    return normalized == 'localhost' ||
        normalized == '127.0.0.1' ||
        normalized == '::1' ||
        normalized == '[::1]';
  }

  /// Connects to [serverUrl] using the platform WebSocket implementation (or
  /// [connectionBuilder] when supplied) with automatic exponential backoff
  /// (`1s` to `32s` cap). The delay starts over once the relay acknowledges an
  /// event.
  ///
  /// [onError] receives connection failures, including a relay that rejects a
  /// message as too large. The complete state is sent as one message on every
  /// connection, so raise the limit of the relay in that case.
  ///
  /// **Authentication & query parameters:**
  /// - On `dart:io` platforms (without a custom [connectionBuilder]), [token]
  ///   is sent in the HTTP `Authorization: Bearer <token>` handshake header.
  /// - On web (`dart:js_interop`) or when a custom [connectionBuilder] is
  ///   supplied, [token] is appended as a `?token=<token>` URL query parameter.
  /// - [appId] (when non-empty) is always appended as `?appId=<appId>`.
  /// - [preferBinary] defaults to false. When enabled with acknowledgements,
  ///   requests `levitBinary=1` and waits for relay confirmation before using
  ///   compact frames. Older relays continue to receive JSON.
  /// - On unsupported stub platforms (neither `dart:io` nor `dart:js_interop`),
  ///   connecting without [connectionBuilder] throws [UnsupportedError].
  ///
  /// **Validation:**
  /// - Throws [RangeError] if [capacity] `< 1`.
  /// - Throws [FormatException] if [serverUrl] is not a valid URI.
  /// - Throws [ArgumentError] if [acknowledgementTimeout] `<= Duration.zero`,
  ///   the URI scheme is not `ws`/`wss`, or `ws://` targets a non-loopback host
  ///   without `allowInsecureRemote: true`.
  static LevitWebSocketTransport connect(
    String serverUrl, {
    String? appId,
    String? token,
    LevitWebSocketConnection Function(Uri)? connectionBuilder,
    void Function(LevitWebSocketTransport)? onReady,
    void Function(Object)? onError,
    int capacity = 256,
    Duration acknowledgementTimeout = const Duration(seconds: 5),
    bool requireAcknowledgement = true,
    bool allowInsecureRemote = false,
    bool preferBinary = false,
  }) =>
      LevitWebSocketTransport._(
        serverUrl,
        appId,
        token,
        connectionBuilder,
        onReady,
        onError,
        capacity,
        acknowledgementTimeout,
        requireAcknowledgement,
        allowInsecureRemote,
        preferBinary,
      );

  @override
  int get droppedEvents => _dropped;

  @override
  Stream<void> get onConnect => _onConnectController.stream;

  void _connect() {
    if (_closing) return;
    try {
      var uri = Uri.parse(_url!);
      final includeQueryToken =
          _connectionBuilder != null && _token != null && _token.isNotEmpty;
      if (_appId != null || includeQueryToken || _requestBinary) {
        uri = uri.replace(
          queryParameters: {
            ...uri.queryParameters,
            if (_appId != null) 'appId': _appId,
            if (includeQueryToken) 'token': _token,
            if (_requestBinary) 'levitBinary': '${LevitBinaryFrame.version}',
          },
        );
      }
      _adopt(
        _connectionBuilder?.call(uri) ?? connectWebSocket(uri, token: _token),
      );
    } catch (error) {
      _onError?.call(error);
      _scheduleReconnect();
    }
  }

  void _adopt(LevitWebSocketConnection connection) {
    _connection = connection;
    _subscription = connection.stream.listen(
      (message) {
        if (!identical(_connection, connection)) return;
        if (message is String) {
          try {
            final data = jsonDecode(message);
            final inFlight = _inFlight;
            if (inFlight != null &&
                data is Map &&
                data['ack'] == inFlight.ack) {
              final limit = data['maxMessageBytes'];
              if (_requestBinary &&
                  connection is LevitBinaryWebSocketConnection &&
                  data['levitBinary'] == LevitBinaryFrame.version &&
                  limit is int &&
                  limit >= 1024) {
                _binaryBytes = limit;
              }
              _acknowledge();
            }
          } catch (_) {
            /* Ignore unrelated consumer messages. */
          }
        }
      },
      onDone: () => _disconnect(connection),
      onError: (Object error) {
        _onError?.call(error);
        _disconnect(connection);
      },
      // _disconnect owns and awaits cancellation. Automatic stream cancellation
      // would send a failed cancellation Future to the zone before we can drain it.
      cancelOnError: false,
    );
    connection.ready.timeout(acknowledgementTimeout).then(
      (_) {
        if (!identical(_connection, connection) || _closing) return;
        _ready = true;
        // A relay can accept the socket and still reject every message.
        if (!requireAcknowledgement) _retryAttempts = 0;
        _onConnectController.add(null);
        _onReady?.call(this);
        _pump();
      },
      onError: (Object error, StackTrace stack) {
        if (_closing || !identical(_connection, connection)) return;
        _onError?.call(error);
        _disconnect(connection);
      },
    );
  }

  void _acknowledge() {
    _retryAttempts = 0;
    _ackTimer?.cancel();
    _ackTimer = null;
    _inFlight?.complete.complete();
    _inFlight = null;
    _pump();
  }

  void _disconnect(LevitWebSocketConnection connection) {
    if (!identical(_connection, connection)) return;
    _connection = null;
    _ready = false;
    _binaryBytes = 0;
    _ackTimer?.cancel();
    final subscription = _subscription;
    _subscription = null;
    late Future<void> cleanup;
    cleanup = () async {
      for (final release in [
        () async => subscription?.cancel(),
        () async => connection.close(),
      ]) {
        try {
          await release();
        } catch (error, stack) {
          if (_cleanupErrors.length < 32) {
            _cleanupErrors.add(AsyncError(error, stack));
          }
        }
      }
    }()
        .whenComplete(() => _cleanup.remove(cleanup));
    _cleanup.add(cleanup);
    _dropPending();
    _scheduleReconnect();
  }

  void _dropPending() {
    final inFlight = _inFlight;
    _inFlight = null;
    if (inFlight != null) {
      _dropped += inFlight.count;
      inFlight.complete.complete();
    }
    while (_queue.isNotEmpty) {
      _dropped++;
      _queue.removeFirst().complete.complete();
    }
  }

  void _scheduleReconnect() {
    if (_closing || _url == null || (_reconnectTimer?.isActive ?? false)) {
      return;
    }
    final factor = (1 << _retryAttempts.clamp(0, 5)).clamp(1, 32);
    _retryAttempts++;
    _reconnectTimer = Timer(_reconnectBaseDelay * factor, _connect);
  }

  @override
  Future<void> send(LevitMonitorEvent event) => _send(event);

  Future<void> _send(LevitMonitorEvent event,
      [ListQueue<LevitFrozenMonitorEvent>? pending]) {
    if (_closing) return Future.value();
    final frozen = event.freeze();
    if (_connection == null) {
      _dropped++;
      return Future.value();
    }
    if (_queue.length + (_inFlight?.count ?? 0) >= capacity) {
      _dropped++;
      if (_queue.isEmpty) return Future.value();
      _queue.removeFirst().complete.complete();
    }
    final delivery = _SocketDelivery(frozen);
    _queue.add(delivery);
    _pump(pending);
    return delivery.complete.future;
  }

  // The monitor normally awaits each send. Borrow its next contiguous
  // updates only when they can be sent immediately in this frame. Inspect
  // the queue lazily so a JSON fallback only visits the first event.
  bool _sendBinary(
    LevitBinaryWebSocketConnection connection,
    _SocketDelivery delivery,
    ListQueue<LevitFrozenMonitorEvent>? pending,
  ) {
    final fromMonitor = pending != null && _queue.isEmpty;
    final rest = fromMonitor
        ? pending.map((event) => event.envelope)
        : _queue.map((next) => next.event.envelope);
    final frame = LevitBinaryFrame.encode(
      [delivery.event.envelope].followedBy(rest),
      maxBytes: _binaryBytes,
      maxCount: min(capacity, rest.length + 1),
    );
    if (frame == null) return false;
    delivery.count = frame.count;
    delivery.ack = frame.lastSeq;
    for (var i = 1; i < frame.count; i++) {
      if (fromMonitor) {
        pending.removeFirst();
      } else {
        _queue.removeFirst().complete.complete(delivery.complete.future);
      }
    }
    connection.sendBinary(frame.bytes);
    return true;
  }

  void _pump([ListQueue<LevitFrozenMonitorEvent>? pending]) {
    if (!_ready || _inFlight != null || _queue.isEmpty) return;
    final delivery = _queue.removeFirst();
    _inFlight = delivery;
    try {
      final connection = _connection!;
      final sentBinary = _binaryBytes > 0 &&
          connection is LevitBinaryWebSocketConnection &&
          _sendBinary(connection, delivery, pending);
      if (!sentBinary) connection.send(delivery.event.encode());
      if (!identical(_inFlight, delivery)) return;
      if (!requireAcknowledgement) {
        scheduleMicrotask(() {
          if (identical(_inFlight, delivery)) _acknowledge();
        });
      } else {
        _ackTimer = Timer(acknowledgementTimeout, () {
          final connection = _connection;
          if (connection != null) _disconnect(connection);
        });
      }
    } catch (error) {
      _onError?.call(error);
      final connection = _connection;
      if (connection != null) _disconnect(connection);
    }
  }

  @override
  Future<void> flush() async {
    while (_queue.isNotEmpty || _inFlight != null) {
      final pending = [
        if (_inFlight != null) _inFlight!.complete.future,
        ..._queue.map((entry) => entry.complete.future),
      ];
      await Future.wait(pending);
    }
    while (_cleanup.isNotEmpty) {
      await Future.wait(_cleanup.toList());
    }
    if (_cleanupErrors.isNotEmpty) {
      throw LevitMonitorException(_cleanupErrors);
    }
  }

  @override
  Future<void> close() {
    if (_closeFuture != null) return _closeFuture!;
    _closing = true;
    _reconnectTimer?.cancel();
    // Pending connection setup has no delivered work. Closing its connection is
    // awaited below; such queued events are counted as dropped.
    if (!_ready) _dropPending();
    return _closeFuture = () async {
      final errors = <AsyncError>[];
      try {
        await flush();
      } on LevitMonitorException catch (error) {
        errors.addAll(error.failures);
      }
      final connection = _connection;
      _connection = null;
      try {
        await _subscription?.cancel();
      } catch (error, stack) {
        errors.add(AsyncError(error, stack));
      }
      try {
        await connection?.close();
      } catch (error, stack) {
        errors.add(AsyncError(error, stack));
      }
      await _onConnectController.close();
      if (errors.isNotEmpty) throw LevitMonitorException(errors);
    }();
  }
}

final class _SocketDelivery {
  final LevitFrozenMonitorEvent event;
  final complete = Completer<void>();
  int count = 1;
  int ack;
  _SocketDelivery(this.event) : ack = event.seq;
}

/// Internal SPI configuration hooks for `levit_monitor` transports.
///
/// This API is internal and unstable; use only from transport tooling or tests.
///
/// {@category SPI}
abstract final class LevitMonitorTransportSpi {
  /// Base reconnect backoff delay used by [LevitWebSocketTransport].
  ///
  /// Defaults to `1s`. Restoring the default after customising it avoids
  /// affecting unrelated transports in the same isolate.
  static Duration get webSocketReconnectBaseDelay =>
      LevitWebSocketTransport._reconnectBaseDelay;

  /// Sets the base reconnect backoff delay used by [LevitWebSocketTransport].
  static set webSocketReconnectBaseDelay(Duration value) {
    LevitWebSocketTransport._reconnectBaseDelay = value;
  }
}
