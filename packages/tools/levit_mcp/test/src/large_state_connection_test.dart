import 'package:levit_mcp/levit_mcp.dart';
import 'package:levit_monitor/levit_monitor.dart';
import 'package:levit_monitor/spi.dart';
import 'package:test/test.dart';

void main() {
  Future<LevitWebSocketRelay> bind(
    LevitSessionStore store, {
    int? maxMessageBytes,
  }) async {
    final relay = await LevitWebSocketRelay.bind(
      config:
          maxMessageBytes == null
              ? LevitMcpConfig(port: 0, token: 'large')
              : LevitMcpConfig(
                port: 0,
                token: 'large',
                maxMessageBytes: maxMessageBytes,
              ),
      store: store,
    );
    addTearDown(relay.close);
    return relay;
  }

  test(
    'an app with thousands of reactives connects after it started',
    () async {
      final app = LevitStateSnapshot();
      for (var i = 0; i < 3000; i++) {
        app.applyEnvelope(
          LevitEventEnvelope({
            'seq': i,
            'type': 'reactive_init',
            'reactiveId': '$i',
            'name': 'counter_$i',
            'ownerId': '3:ProductController',
            'initialValue': '$i',
            'valueType': 'int',
          }),
        );
      }
      final store = LevitSessionStore();
      final relay = await bind(store);
      final transport = LevitWebSocketTransport.connect(
        relay.wsUri.toString(),
        token: 'large',
      );
      await transport.onConnect.first;
      final event = LevitSnapshotEvent(sessionId: 'large', state: app.toJson());
      expect(event.freeze().encode().length, greaterThan(256 * 1024));

      await transport.send(event);

      expect(transport.droppedEvents, 0);
      expect(store['large']!.snapshot.variables, hasLength(3000));
      await transport.close();
    },
  );
}
