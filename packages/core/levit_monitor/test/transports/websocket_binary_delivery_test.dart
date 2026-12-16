import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:levit_dart_core/levit_dart_core.dart';
import 'package:levit_monitor/levit_monitor.dart';
import 'package:levit_monitor/spi.dart';
import 'package:test/test.dart';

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

void main() {
  test('only a compatible acknowledgement enables compact delivery', () async {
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

  test('grouped sends wait for the last sequence and count capacity per event',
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
    await source.close();
    await secret.close();
    await monitor.close();
  });
}
