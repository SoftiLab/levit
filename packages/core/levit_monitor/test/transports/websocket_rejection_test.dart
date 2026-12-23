import 'dart:async';
import 'dart:io';

import 'package:levit_monitor/levit_monitor.dart';
import 'package:test/test.dart';

/// Accepts sockets and closes each one with [closeCode] on its first message.
Future<HttpServer> _rejectingRelay(int closeCode, List<DateTime> connected) =>
    HttpServer.bind('127.0.0.1', 0).then((server) {
      server.transform(WebSocketTransformer()).listen((socket) {
        connected.add(DateTime.now());
        socket.listen((_) => socket.close(closeCode));
      });
      addTearDown(() => server.close(force: true));
      return server;
    });

void main() {
  test('a relay that finds a message too large is reported with a remedy',
      () async {
    final server = await _rejectingRelay(1009, []);
    final errors = <Object>[];
    final transport = LevitWebSocketTransport.connect(
      'ws://127.0.0.1:${server.port}/ws',
      onError: errors.add,
    );
    await transport.onConnect.first;
    await transport.send(LevitLogEvent(
        sessionId: 's', level: LevitLogLevel.info, data: 'state'));

    expect(errors.single.toString(), contains('--max-message-bytes'));
    expect(transport.droppedEvents, 1);
    await transport.close();
  });

  test('an ordinary close by the relay is not an error', () async {
    final server = await _rejectingRelay(1001, []);
    final errors = <Object>[];
    final transport = LevitWebSocketTransport.connect(
      'ws://127.0.0.1:${server.port}/ws',
      onError: errors.add,
    );
    await transport.onConnect.first;
    await transport.send(LevitLogEvent(
        sessionId: 's', level: LevitLogLevel.info, data: 'state'));

    expect(errors, isEmpty);
    await transport.close();
  });

  test('retries slow down while a relay accepts sockets but rejects messages',
      () async {
    final connected = <DateTime>[];
    final server = await _rejectingRelay(1009, connected);
    final transport =
        LevitWebSocketTransport.connect('ws://127.0.0.1:${server.port}/ws');
    final third = transport.onConnect.take(3).asyncMap((_) {
      return transport.send(LevitLogEvent(
          sessionId: 's', level: LevitLogLevel.info, data: 'state'));
    }).drain<void>();
    await third.timeout(const Duration(seconds: 10));

    final first = connected[1].difference(connected[0]);
    final second = connected[2].difference(connected[1]);
    expect(second.inMilliseconds, greaterThan(first.inMilliseconds + 500));
    await transport.close();
  });
}
