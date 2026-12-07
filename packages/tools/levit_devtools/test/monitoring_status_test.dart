import 'dart:async';

import 'package:levit_devtools/levit_devtools.dart';
import 'package:levit_monitor/levit_monitor.dart';
import 'package:test/test.dart';

class _Connection implements LevitWebSocketConnection {
  final handshake = Completer<void>();
  final incoming = StreamController<Object?>.broadcast();
  @override
  Stream<Object?> get stream => incoming.stream;
  @override
  Future<void> get ready => handshake.future;
  @override
  void send(String data) {}
  @override
  Future<void> close([int? code, String? reason]) => incoming.close();
}

void main() {
  test('status separates release opt-in, local monitoring and relay readiness',
      () async {
    const product = bool.fromEnvironment('dart.vm.product');
    addTearDown(LevitDevTools.detach);
    await LevitDevTools.attach();
    expect((await LevitDevTools.status()).monitoring, !product);
    await LevitDevTools.detach();
    await LevitDevTools.attach(allowInRelease: true);
    final local = await LevitDevTools.status();
    expect(local.monitoring, isTrue);
    expect(local.webSocketConnections, isEmpty);
    if (product) expect(local.vmServiceAvailable, isFalse);
    await LevitDevTools.detach();
    final socket = _Connection();
    await LevitDevTools.attach(allowInRelease: true, extraTransports: [
      LevitWebSocketTransport(socket, requireAcknowledgement: false)
    ]);
    expect((await LevitDevTools.status()).webSocketConnections, [false]);
    socket.handshake.complete();
    await Future<void>.delayed(Duration.zero);
    expect((await LevitDevTools.status()).webSocketConnections, [true]);
    await LevitDevTools.detach();
    final off = await LevitDevTools.status();
    expect(off.monitoring, isFalse);
    expect(off.webSocketConnections, isEmpty);
  });
}
