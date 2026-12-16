import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:levit_mcp/levit_mcp.dart';
import 'package:levit_monitor/levit_monitor.dart';
import 'package:levit_monitor/spi.dart';
import 'package:test/test.dart';

LevitEventEnvelope _update(int seq, {String session = 'one'}) =>
    LevitEventEnvelope.stateChange(
      sessionId: session,
      seq: seq,
      timestamp: '2026-01-01T00:00:00.000Z',
      reactiveId: '12',
      name: 'count',
      ownerId: null,
      isSensitive: false,
      oldValue: (seq - 1).toString(),
      newValue: seq.toString(),
      typedValue: seq,
      valueType: 'int',
    );

Uint8List _frame(List<LevitEventEnvelope> events) =>
    LevitBinaryFrame.encode(events, maxBytes: 65536)!.bytes;

void main() {
  late LevitSessionStore store;
  late LevitWebSocketRelay relay;
  setUp(() async {
    store = LevitSessionStore(historyCapacity: 150);
    relay = await LevitWebSocketRelay.bind(
      config: LevitMcpConfig(port: 0, token: 'local', maxMessageBytes: 1024),
      store: store,
    );
    addTearDown(relay.close);
  });

  test(
    'the native producer and relay deliver every update within the byte limit',
    () async {
      final transport = LevitWebSocketTransport.connect(
        relay.wsUri.toString(),
        token: 'local',
        appId: 'example',
        preferBinary: true,
      );
      addTearDown(transport.close);
      await transport.onConnect.first.timeout(const Duration(seconds: 5));
      await Future.wait([
        for (var i = 1; i <= 130; i++)
          transport.send(LevitFrozenMonitorEvent(_update(i))),
      ]);
      await transport.flush();
      final session = store['one'] ?? fail('No producer session');
      expect(session.appId, 'example');
      expect(session.eventCount, 130);
      expect(
        session.snapshot.events.map((event) => event.data['typedValue']),
        List.generate(130, (i) => i + 1),
      );
      expect(session.snapshot.variables[12]!.value, '130');
      expect(transport.droppedEvents, 0);
    },
  );

  Future<(WebSocket, StreamIterator<dynamic>)> connect() async {
    final ws = await WebSocket.connect(
      '${relay.wsUri}?token=local&levitBinary=1',
    );
    final replies = StreamIterator(ws);
    addTearDown(() async {
      await replies.cancel();
      await ws.close();
    });
    ws.add(_update(1).encode());
    expect(await replies.moveNext(), isTrue);
    expect(jsonDecode(replies.current as String), {
      'ack': 1,
      'levitBinary': 1,
      'maxMessageBytes': 1024,
    });
    return (ws, replies);
  }

  test(
    'one acknowledgement follows all updates and JSON can follow binary',
    () async {
      final (ws, replies) = await connect();
      ws.add(_frame([_update(2), _update(3)]));
      expect(await replies.moveNext(), isTrue);
      expect(jsonDecode(replies.current as String), {'ack': 3});
      expect(store['one']!.eventCount, 3);
      ws.add(_update(4).encode());
      expect(await replies.moveNext(), isTrue);
      expect(jsonDecode(replies.current as String), {'ack': 4});
      expect(store['one']!.eventCount, 4);
    },
  );

  test('compact messages require a previous version acknowledgement', () async {
    final ws = await WebSocket.connect(
      '${relay.wsUri}?token=local&levitBinary=1',
    );
    ws.add(_frame([_update(1)]));
    await ws.drain<void>();
    expect(ws.closeCode, WebSocketStatus.unsupportedData);
    expect(store['one'], isNull);
    await ws.close();
  });

  final pair = _frame([_update(2), _update(3)]);
  for (final (name, data, code) in [
    (
      'truncated',
      pair.sublist(0, pair.length - 1),
      WebSocketStatus.policyViolation,
    ),
    ('oversized', Uint8List(1025), WebSocketStatus.messageTooBig),
    (
      'different session',
      _frame([_update(2, session: 'two')]),
      WebSocketStatus.policyViolation,
    ),
  ]) {
    test('rejects a frame ($name) without applying records', () async {
      final (ws, replies) = await connect();
      ws.add(data);
      expect(await replies.moveNext(), isFalse);
      expect(ws.closeCode, code);
      expect(store['one']!.eventCount, 1);
      expect(store['two'], isNull);
    });
  }
}
