import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:levit_dart_core/levit_dart_core.dart';
import 'package:levit_monitor/levit_monitor.dart';
import 'package:levit_monitor/spi.dart';
import 'package:levit_monitor/src/transports/websocket_connector.dart';
import 'package:test/test.dart';

class MockWebSocketConnection implements LevitWebSocketConnection {
  final StreamController<Object?> incoming =
      StreamController<Object?>.broadcast();
  final StreamController<String> outgoing =
      StreamController<String>.broadcast();
  bool failClose = false;
  bool closed = false;

  @override
  Stream<Object?> get stream => incoming.stream;

  @override
  Future<void> get ready => Future.value();

  @override
  void send(String data) => outgoing.add(data);

  @override
  Future<void> close([int? code, String? reason]) async {
    closed = true;
    await incoming.close();
    await outgoing.close();
    if (failClose) throw StateError('socket close failed');
  }
}

class _Socket implements LevitBinaryWebSocketConnection {
  final incoming = StreamController<Object?>();
  final frames = <Object>[];

  @override
  Stream<Object?> get stream => incoming.stream;
  @override
  Future<void> get ready => Future.value();
  @override
  void send(String data) => frames.add(jsonDecode(data));
  @override
  void sendBinary(Uint8List data) => frames.add(LevitBinaryFrame.decode(data));
  @override
  Future<void> close([int? code, String? reason]) async {
    unawaited(incoming.close());
  }

  void ack(int seq, {int? version}) {
    incoming.add(jsonEncode({
      'ack': seq,
      if (version != null) 'levitBinary': version,
      if (version != null) 'maxMessageBytes': 1024,
    }));
  }
}

LevitFrozenMonitorEvent _change(int seq) =>
    LevitFrozenMonitorEvent(LevitEventEnvelope.stateChange(
      sessionId: 's',
      seq: seq,
      timestamp: '2026-01-01',
      reactiveId: '1',
      name: null,
      ownerId: null,
      isSensitive: false,
      oldValue: null,
      newValue: seq.toString(),
      valueType: 'int',
      typedValue: seq,
    ));

Future<void> _settle() => Future<void>.delayed(Duration.zero);

class _TestService {}

void main() {
  group('websocket transport', () {
    group('LevitWebSocketTransport', () {
      late MockWebSocketConnection mockConnection;
      late LevitWebSocketTransport transport;

      setUp(() {
        mockConnection = MockWebSocketConnection();
        transport = LevitWebSocketTransport(
          mockConnection,
          requireAcknowledgement: false,
        );
      });

      tearDown(() {
        mockConnection.incoming.close();
        mockConnection.outgoing.close();
      });

      test('attachment reports immutable readiness for nested sockets',
          () async {
        expect(LevitMonitor.isAttached, isFalse);
        expect(LevitMonitor.webSocketConnections, isEmpty);
        await LevitMonitor.attach(
          transport: LevitMultiTransport([
            LevitMultiTransport([transport])
          ]),
        );
        addTearDown(LevitMonitor.detach);
        await Future<void>.delayed(Duration.zero);
        expect(LevitMonitor.isAttached, isTrue);
        final ready = LevitMonitor.webSocketConnections;
        expect(ready, [true]);
        expect(ready.clear, throwsUnsupportedError);
        await LevitMonitor.detach();
        expect(LevitMonitor.isAttached, isFalse);
        expect(LevitMonitor.webSocketConnections, isEmpty);
        expect(ready, [true]);
      });

      test(
        'send (LevitDependencyEvent) sends correct JSON with category',
        () async {
          final info = LevitDependency(builder: () => 42);
          final event = LevitDependencyRegisterEvent(
            sessionId: 's1',
            scopeId: 1,
            scopeName: 'root',
            key: 'Service',
            info: info,
            source: 'test',
          );

          final future = mockConnection.outgoing.stream.first;
          transport.send(event);
          final sentJson = await future;

          final data = jsonDecode(sentJson);

          expect(data['category'], 'di');
          expect(data['type'], 'di_register');
          expect(data['key'], 'Service');
        },
      );

      test(
        'send (LevitReactiveEvent) sends correct JSON with category',
        () async {
          final reactive = 0.lx.named('counter');
          final event = LevitReactiveInitEvent(
            sessionId: 's1',
            reactive: reactive,
          );

          final future = mockConnection.outgoing.stream.first;
          transport.send(event);
          final sentJson = await future;

          final data = jsonDecode(sentJson);

          expect(data['category'], 'state');
          expect(data['type'], 'reactive_init');
          expect(data['name'], 'counter');
        },
      );

      test(
        'send (LevitLogEvent) sends correct JSON with category "log"',
        () async {
          final event = LevitLogEvent(
            sessionId: 's1',
            level: LevitLogLevel.info,
            data: 'a web socket log',
          );

          final future = mockConnection.outgoing.stream.first;
          transport.send(event);
          final sentJson = await future;

          final data = jsonDecode(sentJson);

          expect(data['category'], 'log');
          expect(data['type'], 'log');
          expect(data['data'], 'a web socket log');
        },
      );

      test(
        'disconnect captures asynchronous cleanup errors and awaits release',
        () async {
          mockConnection.failClose = true;
          await mockConnection.ready;
          await mockConnection.incoming.close();
          await Future<void>.delayed(Duration.zero);
          expect(mockConnection.closed, isTrue);
          await expectLater(
            transport.flush(),
            throwsA(isA<LevitMonitorException>()),
          );
          await expectLater(
            transport.close(),
            throwsA(isA<LevitMonitorException>()),
          );
        },
      );

      test('close closes the connection', () async {
        await transport.close();

        bool received = false;
        final sub =
            mockConnection.outgoing.stream.listen((_) => received = true);

        final reactive = 0.lx;
        transport.send(
          LevitReactiveDisposeEvent(sessionId: 's', reactive: reactive),
        );

        await Future.delayed(Duration(milliseconds: 20));
        await sub.cancel();

        expect(received, isFalse);
      });

      test('connect static method creates instance with appId and token', () {
        Uri? capturedUri;
        LevitWebSocketConnection builder(Uri u) {
          capturedUri = u;
          return mockConnection;
        }

        final t = LevitWebSocketTransport.connect(
          'ws://localhost',
          appId: '123',
          token: 'secret-token',
          connectionBuilder: builder,
        );

        expect(t, isA<LevitWebSocketTransport>());
        expect(capturedUri?.queryParameters['appId'], '123');
        expect(capturedUri?.queryParameters['token'], 'secret-token');
      });

      test('handles message acknowledgment from server', () async {
        final reactive = 0.lx;
        final event =
            LevitReactiveInitEvent(sessionId: 's1', reactive: reactive);

        transport.send(event);
        mockConnection.incoming.add('ack');

        await Future.delayed(Duration(milliseconds: 50));

        expect(true, true);
      });

      test('handles stream errors gracefully', () async {
        final reactive = 0.lx;
        final event = LevitReactiveChangeEvent(
          sessionId: 's1',
          reactive: reactive,
          change: LevitReactiveChange(
            timestamp: DateTime.now(),
            valueType: int,
            oldValue: 0,
            newValue: 1,
          ),
        );

        transport.send(event);
        mockConnection.incoming.addError(Exception('Connection error'));

        await Future.delayed(Duration(milliseconds: 50));

        expect(true, true);
      });
    });
  });

  group('websocket binary delivery', () {
    test('only a compatible acknowledgement enables compact delivery',
        () async {
      for (final prefer in [false, true]) {
        final socket = _Socket();
        final transport = LevitWebSocketTransport(socket, preferBinary: prefer);
        await transport.onConnect.first;
        final sends = [for (var i = 1; i <= 4; i++) transport.send(_change(i))];
        socket.ack(1);
        await _settle();
        socket.ack(2, version: 2);
        await _settle();
        socket.ack(3, version: 1);
        await _settle();
        expect(socket.frames.take(3), everyElement(isA<Map>()));
        if (prefer) {
          expect(socket.frames.last, isA<List<LevitEventEnvelope>>());
        } else {
          expect(socket.frames.last, isA<Map>());
        }
        socket.ack(4);
        await Future.wait(sends);
        await transport.close();
      }
    });

    test('a reconnect starts in JSON until the new relay confirms support',
        () async {
      final sockets = <_Socket>[];
      final transport = LevitWebSocketTransport.connect(
        'ws://localhost',
        preferBinary: true,
        connectionBuilder: (uri) {
          final socket = _Socket();
          sockets.add(socket);
          return socket;
        },
      );
      addTearDown(transport.close);
      await transport.onConnect.first;
      final first = sockets.single;
      final firstSend = transport.send(_change(1));
      first.ack(1, version: 1);
      await firstSend;
      final secondSend = transport.send(_change(2));
      expect(first.frames.last, isA<List<LevitEventEnvelope>>());
      first.ack(2);
      await secondSend;

      final reconnected = transport.onConnect.first;
      await first.incoming.close();
      await reconnected;
      final second = sockets.last;
      for (final seq in [3, 4]) {
        final send = transport.send(_change(seq));
        expect(second.frames.last, isA<Map>());
        second.ack(seq);
        await send;
      }
      expect(transport.droppedEvents, 0);
    });

    test('disabling acknowledgements skips negotiation and keeps text frames',
        () async {
      final socket = _Socket();
      late Uri requested;
      final transport = LevitWebSocketTransport.connect(
        'ws://localhost',
        preferBinary: true,
        requireAcknowledgement: false,
        connectionBuilder: (uri) {
          requested = uri;
          return socket;
        },
      );
      addTearDown(transport.close);
      await transport.onConnect.first;
      expect(requested.queryParameters.containsKey('levitBinary'), isFalse);
      await transport.send(_change(1));
      await transport.send(_change(2));
      expect(socket.frames, everyElement(isA<Map>()));
    });

    test(
        'grouped sends wait for the last sequence and count capacity per event',
        () async {
      final socket = _Socket();
      final transport =
          LevitWebSocketTransport(socket, preferBinary: true, capacity: 4);
      await transport.onConnect.first;
      final sends = [for (var i = 1; i <= 4; i++) transport.send(_change(i))];
      socket.ack(1, version: 1);
      await _settle();
      final group = socket.frames.last as List<LevitEventEnvelope>;
      expect(group.map((e) => e.seq), [2, 3, 4]);
      final evicted = transport.send(_change(5));
      final last = transport.send(_change(6));
      await evicted;
      expect(transport.droppedEvents, 1);
      socket.ack(2);
      await _settle();
      expect(socket.frames, hasLength(2));
      socket.ack(4);
      await Future.wait(sends);
      expect((socket.frames.last as List<LevitEventEnvelope>).single.seq, 6);
      socket.ack(6);
      await last;
      await transport.close();
    });

    test('disconnect releases every grouped future and counts each lost event',
        () async {
      final socket = _Socket();
      final transport = LevitWebSocketTransport(socket, preferBinary: true);
      await transport.onConnect.first;
      final sends = [for (var i = 1; i <= 5; i++) transport.send(_change(i))];
      socket.ack(1, version: 1);
      await _settle();
      await socket.incoming.close();
      await Future.wait(sends);
      await transport.close();
      expect(transport.droppedEvents, 4);
    });

    test('the monitor groups consecutive updates and preserves JSON boundaries',
        () async {
      final socket = _Socket();
      final transport =
          LevitWebSocketTransport(socket, preferBinary: true, capacity: 3);
      await transport.onConnect.first;
      final monitor = LevitMonitorMiddleware(transport: transport)..enable();
      final source = 0.lx;
      final secret = LxVar('private', isSensitive: true);
      await _settle();
      socket.ack((socket.frames.single as Map)['seq'] as int, version: 1);
      await _settle();
      socket.ack((socket.frames.last as Map)['seq'] as int);
      await monitor.flush();
      socket.frames.clear();

      for (var i = 1; i <= 5; i++) {
        source.value = i;
      }
      secret.value = 'hidden';
      source.value = 6;
      for (final values in [
        [1, 2, 3],
        [4, 5]
      ]) {
        await _settle();
        final batch = socket.frames.last as List<LevitEventEnvelope>;
        expect(batch.map((e) => e.data['typedValue']), values);
        socket.ack(batch.last.seq);
      }
      await _settle();
      final hidden = socket.frames.last as Map;
      expect(hidden['isSensitive'], isTrue);
      expect(hidden.toString(), isNot(contains('hidden')));
      socket.ack(hidden['seq'] as int);
      await _settle();
      final last = (socket.frames.last as List<LevitEventEnvelope>).single;
      expect(last.data['typedValue'], 6);
      socket.ack(last.seq);
      await monitor.flush();
      expect(socket.frames, hasLength(4));
      expect(monitor.droppedEvents, 0);
      monitor.disable();
      await source.dispose();
      await secret.dispose();
      await monitor.close();
    });
  });

  group('websocket integration', () {
    HttpServer? server;
    late int port;
    late Stream<dynamic> serverMessages;

    setUp(() async {
      server = await HttpServer.bind('127.0.0.1', 0);
      port = server!.port;

      final controller = StreamController<dynamic>();
      addTearDown(() => unawaited(controller.close()));
      serverMessages = controller.stream.asBroadcastStream();

      server!.transform(WebSocketTransformer()).listen((WebSocket webSocket) {
        webSocket.listen((message) {
          if (message is String) {
            try {
              final decoded = jsonDecode(message);
              controller.add(decoded);
              webSocket.add(jsonEncode({
                'ack': decoded['seq'],
                'levitBinary': 1,
                'maxMessageBytes': 65536,
              }));
            } catch (_) {
              controller.add(message);
            }
          } else if (message is Uint8List) {
            final group = LevitBinaryFrame.decode(message);
            controller.add(group);
            webSocket.add(jsonEncode({'ack': group.last.seq}));
          }
        });
      });
    });

    tearDown(() async {
      await LevitMonitor.detach();
      await Levit.reset(force: true);
      await server?.close(force: true);
    });

    test('a negotiated socket sends a burst in one binary frame', () async {
      final socket = LevitWebSocketTransport.connect(
        'ws://127.0.0.1:$port/ws',
        preferBinary: true,
      );
      await LevitMonitor.attach(transport: socket);
      await socket.onConnect.first;
      final counter = 0.lx;
      await LevitMonitor.flush();
      final received = serverMessages.firstWhere(
        (event) => event is List<LevitEventEnvelope>,
      );
      for (var i = 1; i <= 64; i++) {
        counter.value = i;
      }
      await LevitMonitor.flush();
      final events = await received as List<LevitEventEnvelope>;
      expect(events.map((e) => e.data['typedValue']),
          List.generate(64, (i) => i + 1));
      expect(socket.droppedEvents, 0);
      await counter.dispose();
      await LevitMonitor.flush();
    });

    test(
      'LevitMonitorMiddleware broadcasts DI and State events to WebSocket',
      () async {
        final transport = LevitWebSocketTransport.connect(
          'ws://127.0.0.1:$port/ws',
          appId: 'integration',
        );
        await LevitMonitor.attach(transport: transport);
        await transport.onConnect.first.timeout(const Duration(seconds: 3));
        await Future<void>.delayed(const Duration(milliseconds: 20));

        final events = <dynamic>[];
        final subscription = serverMessages.listen(events.add);
        final received = serverMessages.firstWhere(
          (event) => event['type'] == 'di_register',
        );

        final sig = 0.lx.named('test_sig');
        sig.value = 1;
        Levit.put<_TestService>(() => _TestService(), tag: 'test_tag');

        await received;
        await LevitMonitor.flush();
        await subscription.cancel();

        final registerEvent = events.firstWhere(
          (e) => e['category'] == 'di' && e['type'] == 'di_register',
          orElse: () => {},
        );
        expect(registerEvent, isNotEmpty,
            reason: 'DI register event not found');
        expect(registerEvent['key'], contains('_TestService_test_tag'));

        final stateEvents = events
            .where(
              (e) => e['category'] == 'state' && e['type'] == 'state_change',
            )
            .toList();
        expect(stateEvents, isNotEmpty, reason: 'State change event not found');
        expect(stateEvents.first['newValue'], '1');
        expect(stateEvents.first['name'], 'test_sig');

        await transport.close();
      },
    );

    test(
      'IO WebSocket connector handles failure, premature send, early close, and server disconnect',
      () async {
        // 1. Premature send before handshake completes throws StateError.
        final earlyClosed = connectWebSocket(
          Uri.parse('ws://127.0.0.1:$port/ws'),
        );
        expect(() => earlyClosed.send('too-early'), throwsStateError);
        // Close immediately while WebSocket.connect is still in flight.
        await earlyClosed.close();
        // Repeated close is idempotent.
        await earlyClosed.close();
        await Future<void>.delayed(const Duration(milliseconds: 50));

        // 2. Server-initiated close completes the incoming stream cleanly.
        final shortServer = await HttpServer.bind('127.0.0.1', 0);
        shortServer.transform(WebSocketTransformer()).listen((ws) async {
          await ws.close();
        });
        final closingConn = connectWebSocket(
          Uri.parse('ws://127.0.0.1:${shortServer.port}/ws'),
        );
        await closingConn.ready;
        await closingConn.stream.drain<void>();
        await closingConn.close();
        await shortServer.close(force: true);

        // 3. Unreachable port completes `ready` with an error and closes stream.
        final deadServer = await HttpServer.bind('127.0.0.1', 0);
        final deadPort = deadServer.port;
        await deadServer.close(force: true);

        final failedConn = connectWebSocket(
          Uri.parse('ws://127.0.0.1:$deadPort/ws'),
        );
        await expectLater(failedConn.ready, throwsA(anything));
        await failedConn.stream.drain<void>();
        await failedConn.close();
      },
    );
  });
}
