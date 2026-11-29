import 'dart:async';
import 'package:levit/levit.dart';
import 'package:levit_monitor/levit_monitor.dart';
import 'package:test/test.dart';
import 'package:levit_monitor/spi.dart';

void main() {
  group('LevitMonitorMiddleware', () {
    test(
        'reconnecting recovers only retained transitions and reports evictions',
        () async {
      final transport = MockTransport();
      await LevitMonitor.attach(transport: transport, historyCapacity: 2);
      addTearDown(LevitMonitor.detach);
      for (final phase in ['queued', 'started', 'finished']) {
        LevitMonitor.emitCustomEvent(
            namespace: 'levit.tasks',
            name: 'transition',
            attributes: {'transition': phase, 'executionId': 'test-run'});
      }
      await LevitMonitor.flush();
      final reader = LevitStateSnapshot(maxEvents: 5);
      for (var i = 0; i < 2; i++) {
        transport.onConnectController.add(null);
        await LevitMonitor.flush();
        final frame = transport.sentEvents.last;
        reader.applyEvent(frame);
        expect(frame.toJson()['state']['historyComplete'], false);
        expect(reader.droppedHistoryEvents, 1);
        expect(reader.events.map((e) => e.data['attributes']['transition']),
            ['started', 'finished']);
      }
    });

    test('sensitivity scrubs previews in a queued reconnect snapshot',
        () async {
      final transport = MockTransport();
      await LevitMonitor.attach(transport: transport);
      addTearDown(LevitMonitor.detach);
      final value = LxVar({'sample': 'private-value'});
      addTearDown(value.close);
      await LevitMonitor.flush();
      transport.onConnectController.add(null);
      value.isSensitive = true;
      await LevitMonitor.flush();
      final state = transport.sentEvents
          .lastWhere((e) => e.toJson()['type'] == 'snapshot')
          .toJson()['state'];
      final model =
          (state['variables'] as List).singleWhere((v) => v['id'] == value.id);
      expect(model, containsPair('isSensitive', true));
      expect(model.containsKey('structuredValue'), false);
      expect(model['value'], '***');
    });
    test('snapshot sync on connect', () async {
      final transport = MockTransport();
      final middleware = LevitMonitorMiddleware(transport: transport);

      middleware.enable();
      transport.onConnectController.add(null);

      await Future.delayed(Duration(milliseconds: 10));
      expect(
        transport.sentEvents.any((e) => e.toJson()['type'] == 'snapshot'),
        isTrue,
      );

      middleware.disable();
      await middleware.close();
    });
  });
}

class MockTransport extends LevitTransport {
  final sentEvents = <LevitMonitorEvent>[];
  final onConnectController = StreamController<void>.broadcast(sync: true);

  @override
  void send(LevitMonitorEvent event) => sentEvents.add(event);

  @override
  Stream<void> get onConnect => onConnectController.stream;

  @override
  Future<void> close() async {
    await onConnectController.close();
  }
}
