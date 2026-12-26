import 'dart:async';

import 'package:levit/levit.dart';
import 'package:levit_monitor/levit_monitor.dart';
import 'package:levit_monitor/spi.dart';
import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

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

class _TestTransport extends LevitTransport {
  final StreamController<void> _controller = StreamController<void>.broadcast();
  final List<LevitMonitorEvent> _events = [];

  @override
  Stream<void> get onConnect => _controller.stream;

  @override
  void send(LevitMonitorEvent event) {
    _events.add(event);
  }

  @override
  Future<void> close() async {
    await _controller.close();
  }

  void connect() {
    if (!_controller.isClosed) {
      _controller.add(null);
    }
  }

  int get snapshotCount =>
      _events.where((event) => event.toJson()['type'] == 'snapshot').length;

  void clear() => _events.clear();
}

class _SlowCloseTransport extends LevitTransport {
  final Completer<void> closeStarted = Completer<void>();
  final Completer<void> allowClose = Completer<void>();
  final List<LevitMonitorEvent> sent = [];

  @override
  FutureOr<void> send(LevitMonitorEvent event) {
    sent.add(event);
  }

  @override
  Future<void> close() async {
    if (!closeStarted.isCompleted) closeStarted.complete();
    await allowClose.future;
  }
}

class _MemoryTransport extends LevitTransport {
  final List<LevitMonitorEvent> sent = [];

  @override
  FutureOr<void> send(LevitMonitorEvent event) {
    sent.add(event);
  }
}

void main() {
  group('middleware sync on connect', () {
    group('LevitMonitorMiddleware', () {
      test(
          'non-task traffic rolls off the timeline without erasing task history',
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

      test(
          'a selected execution has a bounded history during other task traffic',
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
        addTearDown(value.dispose);
        await LevitMonitor.flush();
        transport.onConnectController.add(null);
        value.isSensitive = true;
        await LevitMonitor.flush();
        final state = transport.sentEvents
            .lastWhere((e) => e.toJson()['type'] == 'snapshot')
            .toJson()['state'];
        final model = (state['variables'] as List)
            .singleWhere((v) => v['id'] == value.id);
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
  });

  group('monitor onconnect cleanup', () {
    test('onConnect does not emit after disable', () async {
      final transport = _TestTransport();
      final middleware = LevitMonitorMiddleware(transport: transport);
      middleware.enable();

      transport.connect();
      await Future<void>.delayed(Duration.zero);
      expect(transport.snapshotCount, 1);

      transport.clear();
      middleware.disable();

      transport.connect();
      await Future<void>.delayed(Duration.zero);
      expect(transport.snapshotCount, 0);

      await middleware.close();
    });

    test('updateTransport swaps onConnect subscription', () async {
      final transport1 = _TestTransport();
      final middleware = LevitMonitorMiddleware(transport: transport1);
      middleware.enable();

      final transport2 = _TestTransport();
      await middleware.updateTransport(transport: transport2);

      transport2.clear();
      transport2.connect();
      await Future<void>.delayed(Duration.zero);
      expect(transport2.snapshotCount, 1);

      await middleware.close();
    });
  });

  group('flush during transport update', () {
    test('flush completes cleanly when overlapping with updateTransport',
        () async {
      final oldTransport = _SlowCloseTransport();
      final newTransport = _MemoryTransport();
      final middleware = LevitMonitorMiddleware(transport: oldTransport);
      middleware.enable();

      final counter = 0.lx;
      counter.value = 1;

      final updating = middleware.updateTransport(transport: newTransport);
      await oldTransport.closeStarted.future;

      // Emit an event while transport replacement has paused pumping, then flush.
      counter.value = 2;
      final flushing = middleware.flush();

      // Yield to ensure flush does not starve the event loop before releasing close.
      await Future<void>.delayed(const Duration(milliseconds: 20));
      oldTransport.allowClose.complete();

      await Future.wait([updating, flushing])
          .timeout(const Duration(seconds: 2));
      expect(newTransport.sent, isNotEmpty);

      await middleware.close();
      await counter.dispose();
    });
  });
}
