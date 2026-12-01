import 'dart:async';
import 'package:levit/levit.dart';
import 'package:levit_monitor/levit_monitor.dart';
import 'package:test/test.dart';
import 'package:levit_monitor/spi.dart';

void main() {
  group('LevitMonitorMiddleware', () {
    test('non-task traffic rolls off the timeline without erasing task history',
        () async {
      final transport = MockTransport();
      await LevitMonitor.attach(transport: transport, historyCapacity: 2);
      addTearDown(LevitMonitor.detach);
      for (final phase in ['queued', 'finished']) {
        LevitMonitor.emitCustomEvent(
            namespace: 'levit.tasks',
            name: 'transition',
            attributes: {'transition': phase, 'executionId': 'upload'});
      }
      for (var i = 0; i < 3; i++) {
        LevitMonitor.log('update $i');
      }
      await LevitMonitor.flush();
      expect(LevitMonitor.history.map((e) => e.type), ['log', 'log']);
      final reader = LevitStateSnapshot(maxEvents: 2);
      reader.applyEnvelope(LevitEventEnvelope(
          {'type': 'snapshot', 'state': LevitMonitor.snapshot}));
      final sequences = reader.taskHistory.events.map((e) => e.seq).toList();
      expect(sequences, hasLength(2));
      expect(reader.events, isEmpty);
      transport.onConnectController.add(null);
      await LevitMonitor.flush();
      reader.applyEvent(transport.sentEvents.last);
      expect(reader.taskHistory.events.map((e) => e.seq), sequences);
      expect(reader.events, isEmpty);
      expect(reader.droppedHistoryEvents, 3);
    });

    test('a selected execution has a bounded history during other task traffic',
        () {
      final state = LevitStateSnapshot(maxEvents: 2);
      LevitEventEnvelope change(int seq, String id) => LevitEventEnvelope({
            'sessionId': 's',
            'type': 'custom',
            'seq': seq,
            'namespace': 'levit.tasks',
            'name': 'transition',
            'attributes': {'executionId': id},
          });
      state.retainHistory(change(1, 'a'));
      state.taskHistory.select('a');
      for (final seq in [3, 2, 3]) {
        state.taskHistory.retain(change(seq, 'a'));
      }
      state.taskHistory.retain(change(4, 'b'));
      state.taskHistory.retain(change(5, 'b'));
      expect(state.taskHistory.events.map((e) => e.seq), [2, 3, 4, 5]);
      state.taskHistory.select(null);
      expect(state.taskHistory.events.map((e) => e.seq), [4, 5]);
      final disabled = LevitStateSnapshot()..retainHistory(change(1, 'a'));
      expect(disabled.taskHistory.events, isEmpty);
    });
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
