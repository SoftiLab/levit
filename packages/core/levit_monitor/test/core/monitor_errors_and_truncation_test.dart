import 'dart:async';

import 'package:levit/levit.dart';
import 'package:levit_dart_core/levit_dart_core.dart';
import 'package:levit_monitor/levit_monitor.dart';
import 'package:levit_monitor/spi.dart';
import 'package:levit_monitor/src/iso_timestamp.dart';
import 'package:test/test.dart';

class MockTransport extends LevitTransport {
  final List<LevitMonitorEvent> sentEvents = [];

  @override
  Stream<void> get onConnect => const Stream.empty();

  @override
  void send(LevitMonitorEvent event) {
    sentEvents.add(event);
  }

  @override
  Future<void> close() async {}
}

class _RejectingMiddleware extends LevitReactiveMiddleware {
  @override
  LevitReactiveOnSet get onSet => (next, reactive, change) => (value) {
        if (value == -1) throw ArgumentError.value(value);
        next(value);
      };
}

class _ThrowingTransport extends LevitTransport {
  @override
  Stream<void> get onConnect => const Stream<void>.empty();

  @override
  void send(LevitMonitorEvent event) {
    throw StateError('transport failed');
  }

  @override
  Future<void> close() async {}
}

class Sink extends LevitTransport {
  Sink({this.failure});
  final Object? failure;
  final events = <LevitMonitorEvent>[];
  late final connection = StreamController<void>(
    onCancel: () async {
      if (failure != null) throw failure!;
    },
  );
  @override
  Stream<void> get onConnect => connection.stream;
  @override
  int get droppedEvents => 2;
  @override
  void send(LevitMonitorEvent event) => events.add(event);
  @override
  Future<void> flush() async {
    if (failure != null) throw failure!;
  }

  @override
  Future<void> close() => connection.close();
}

class BadMetadata extends LxVar<int> {
  BadMetadata() : super(0);
  @override
  String? get name => throw StateError('metadata');
}

LevitEventEnvelope envelope(
  String type, [
  Map<String, dynamic> fields = const {},
]) =>
    LevitEventEnvelope({
      'sessionId': 'test',
      'seq': 1,
      'timestamp': DateTime(2026).toIso8601String(),
      'type': type,
      'category': 'state',
      ...fields,
    });

class _ScriptedConnection implements LevitWebSocketConnection {
  final incoming = StreamController<dynamic>.broadcast();
  final sent = <String>[];
  final readyCompleter = Completer<void>();

  @override
  Future<void> get ready => readyCompleter.future;

  @override
  Stream<dynamic> get stream => incoming.stream;

  @override
  void send(String payload) => sent.add(payload);

  @override
  Future<void> close([int? code, String? reason]) => incoming.close();
}

void main() {
  group('monitor error', () {
    group('LevitMonitor Error Tracking', () {
      late MockTransport transport;

      setUp(() async {
        transport = MockTransport();
        await LevitMonitor.attach(transport: transport);
      });

      tearDown(() async {
        await LevitMonitor.detach();
        LevitReactiveMiddleware.clear();
      });

      test('Captures LevitReactiveErrorEvent when listener throws', () async {
        final rx = 0.lx.named('fail_rx');

        rx.addListener(() {
          throw Exception('Listener Failure');
        });

        // The monitor observes the error, and the writer still receives it.
        expect(() => rx.value = 1, throwsException);

        // Wait for async StreamController in LevitMonitorMiddleware to process events
        await Future.delayed(Duration.zero);

        // Assertions
        final errorEvents = transport.sentEvents.where(
          (event) => event.toJson()['type'] == 'reactive_error',
        );
        expect(errorEvents, isNotEmpty);

        final errorEvent = errorEvents.first;
        expect(
          errorEvent.toJson()['error'].toString(),
          contains('Listener Failure'),
        );
        expect(errorEvent.toJson()['name'], equals('fail_rx'));
      });

      test('Buffer contains error event along with state change', () async {
        final rx = 0.lx;
        rx.addListener(() => throw 'Boom');

        expect(() => rx.value = 1, throwsA('Boom'));

        await Future.delayed(Duration.zero);

        expect(transport.sentEvents.length, greaterThanOrEqualTo(2));
        expect(
          transport.sentEvents.any((e) => e.toJson()['type'] == 'state_change'),
          isTrue,
        );
        expect(
          transport.sentEvents
              .any((e) => e.toJson()['type'] == 'reactive_error'),
          isTrue,
        );
      });
    });

    test('only writes that were applied are recorded when a write throws',
        () async {
      final transport = MockTransport();
      final middleware = LevitMonitorMiddleware(transport: transport)..enable();
      final rejecting = _RejectingMiddleware();
      Levit.addStateMiddleware(rejecting);
      addTearDown(() => Levit.removeStateMiddleware(rejecting));
      final rx = 0.lx;
      rx.addListener(() => throw StateError('listener'));
      expect(() => rx.value = 1, throwsStateError);
      expect(() => rx.value = -1, throwsArgumentError);
      await Future<void>.delayed(Duration.zero);
      expect(rx.value, 1);
      expect(
          transport.sentEvents
              .map((event) => event.toJson())
              .where((event) => event['type'] == 'state_change')
              .map((event) => '${event['newValue']}'),
          ['1']);
      await middleware.close();
      await rx.dispose();
    });

    test('a failed write filter omits only that change from the batch',
        () async {
      final transport = MockTransport();
      final private = 'initial'.lx;
      final other = 'before'.lx;
      final monitor = LevitMonitorMiddleware(transport: transport)..enable();
      addTearDown(() async {
        LevitMonitor.setFilter(null);
        await monitor.close().catchError((Object _) {});
        await private.dispose();
        await other.dispose();
      });
      LevitMonitor.setFilter((event) {
        if (event is LevitReactiveChangeEvent &&
            identical(event.reactive, private)) {
          throw StateError('filter');
        }
        return true;
      });
      Levit.batch(() {
        private.value = 'sensitive-marker';
        other.value = 'after';
      });
      await expectLater(monitor.flush(), throwsA(isA<LevitMonitorException>()));
      final sent = transport.sentEvents.map((event) => event.toJson()).toList();
      expect(sent.toString(), isNot(contains('sensitive-marker')));
      final batch = sent.singleWhere((event) => event['type'] == 'batch');
      expect(batch['count'], 1);
      expect((batch['entries'] as List).single['newValue'], 'after');
      expect(private(), 'sensitive-marker');
    });

    test('a throwing filter holds events back without breaking the app',
        () async {
      final transport = MockTransport();
      LevitMonitor.setFilter((_) => throw StateError('filter'));
      addTearDown(() => LevitMonitor.setFilter(null));
      final middleware = LevitMonitorMiddleware(transport: transport)..enable();
      final rx = 0.lx;
      rx.value = 1;
      Levit.batch(() => rx.value = 2);
      expect(rx.value, 2);
      expect(middleware.droppedEvents, greaterThan(0));
      await expectLater(
        middleware.flush(),
        throwsA(isA<LevitMonitorException>().having(
            (error) => error.failures.first.error, 'failure', isStateError)),
      );
      expect(transport.sentEvents, isEmpty);
      await middleware.close().catchError((Object _) {});
      await rx.dispose();
    });

    test(
      'transport failures propagate through awaited flush and cleanup',
      () async {
        final middleware =
            LevitMonitorMiddleware(transport: _ThrowingTransport())..enable();
        final rx = 0.lx;
        rx.value = 1;
        await expectLater(
          middleware.flush(),
          throwsA(isA<LevitMonitorException>()),
        );
        await expectLater(
          middleware.close(),
          throwsA(isA<LevitMonitorException>()),
        );
        await rx.dispose();
      },
    );
  });

  group('monitor failure acceptance', () {
    tearDown(() async {
      try {
        await LevitMonitor.detach();
      } catch (_) {}
    });

    test('monitor validates bounds and rejects updates after close', () async {
      expect(
          () => LevitMonitorMiddleware(maxPendingEvents: 0), throwsRangeError);
      final sink = Sink();
      final monitor = LevitMonitorMiddleware(transport: sink)..enable();
      final value = 1.lx;
      expect(monitor.pendingEvents, 1);
      await monitor.flush();
      await monitor.close();
      expect(() => monitor.enable(), throwsStateError);
      await expectLater(
        monitor.updateTransport(transport: Sink()),
        throwsStateError,
      );
      await value.dispose();
      expect(LevitMonitor.snapshot, isNull);
      expect(LevitMonitor.history, isEmpty);
      expect(LevitMonitor.droppedEvents, 0);
    });

    test(
      'serialization and transport failures remain visible after replacement',
      () async {
        final value = BadMetadata();
        final failure = StateError('transport');
        final old = Sink(failure: failure);
        final next = Sink();
        final monitor = LevitMonitorMiddleware(transport: old)..enable();
        monitor.onReactiveMetadata(value);
        expect(monitor.droppedEvents, 3);
        old.connection.addError(StateError('connection'));
        await Future<void>.delayed(Duration.zero);
        await expectLater(
          monitor.updateTransport(transport: next),
          throwsA(isA<LevitMonitorException>()),
        );
        expect(next.events.single.toJson()['type'], 'snapshot');
        await expectLater(
            monitor.close(), throwsA(isA<LevitMonitorException>()));
        expect(
          LevitMonitorException([AsyncError(failure, null)]).toString(),
          contains('1 recorded failures'),
        );
        await value.dispose();
      },
    );

    test(
      'multi-transport drop totals and disabled subscription failures are retained',
      () async {
        final sinks = [Sink(), Sink()];
        final multi = LevitMultiTransport(sinks);
        expect(multi.droppedEvents, 4);
        final failed = Sink(failure: StateError('cancel'));
        final monitor = LevitMonitorMiddleware(transport: failed)..enable();
        monitor.disable();
        await expectLater(
            monitor.close(), throwsA(isA<LevitMonitorException>()));
      },
    );

    test(
      'snapshots bound task owners, restore trees, and redact metadata transitions',
      () {
        final snapshot = LevitStateSnapshot();
        for (var i = 0; i < 257; i++) {
          snapshot.applyEnvelope(
            envelope('custom', {
              'namespace': 'levit.tasks',
              'name': 'tree',
              'attributes': {
                'ownerPath': 'owner$i',
                'tree': {'runningCount': i},
              },
            }),
          );
        }
        expect(snapshot.taskTrees.length, 256);
        expect(snapshot.taskTrees.containsKey('owner0'), isFalse);
        final restored = LevitStateSnapshot()
          ..applyEnvelope(envelope('snapshot', {'state': snapshot.toJson()}));
        expect(restored.taskTrees, snapshot.taskTrees);
        restored.applyEnvelope(
          envelope('reactive_init', {
            'reactiveId': '1',
            'initialValue': 'secret',
            'valueType': 'String',
          }),
        );
        restored.applyEnvelope(
          envelope(
              'reactive_metadata', {'reactiveId': '1', 'isSensitive': true}),
        );
        expect(restored.variables[1]!.value, isNot('secret'));
        expect(envelope('snapshot').category, 'state');
      },
    );

    test('live isolate survives history eviction and reconnect until exit', () {
      LevitEventEnvelope transition(int seq, String type,
              [String phase = 'running']) =>
          envelope('custom', {
            'seq': seq,
            'namespace': 'levit.tasks',
            'name': 'transition',
            'attributes': {
              'isolateActivityVersion': 1,
              'executionId': 'upload-1',
              'attempt': 1,
              'isolateStep': 1,
              'transition': type,
              'phase': phase,
            },
          });
      final producer = LevitStateSnapshot(maxEvents: 1);
      final start = transition(1, 'isolateStarted');
      producer.applyEnvelope(start);
      producer.applyEnvelope(envelope('log', {'seq': 2}));
      expect(producer.events.single.type, 'log');
      final consumer = LevitStateSnapshot();
      final reconnect = envelope('snapshot', {'state': producer.toJson()});
      consumer.applyEnvelope(reconnect);
      consumer.applyEnvelope(reconnect);
      expect(consumer.activeIsolates.values.single.data, start.data);
      consumer.applyEnvelope(transition(3, 'isolateFinished'));
      expect(consumer.toJson()['activeIsolates'], isEmpty);
      // A later phase also closes stale activity if delivery missed the exit.
      consumer.applyEnvelope(transition(4, 'isolateStarted'));
      consumer.applyEnvelope(transition(5, 'progress'));
      expect(consumer.activeIsolates.length, 1);
      consumer.applyEnvelope(transition(6, 'retryScheduled', 'retryWaiting'));
      expect(consumer.activeIsolates, isEmpty);
      consumer.applyEnvelope(transition(7, 'isolateStarted'));
      consumer.applyEnvelope(transition(8, 'finished', 'completed'));
      expect(consumer.activeIsolates, isEmpty);
      consumer
          .applyEnvelope(envelope('snapshot', {'state': <String, Object?>{}}));
      expect(consumer.supportsIsolateActivity, isFalse);
      expect(consumer.toJson(), isNot(contains('activeIsolates')));
    });

    test(
      'frozen events keep console severity and configured overrides',
      () async {
        final levels = <LevitLogLevel>[];
        final transport = LevitConsoleTransport(
          formatter: (level, message) {
            levels.add(level);
            return message;
          },
          output: (_) {},
        );
        final types = <String, LevitLogLevel>{
          'state_change': LevitLogLevel.trace,
          'batch': LevitLogLevel.debug,
          'reactive_init': LevitLogLevel.debug,
          'reactive_dispose': LevitLogLevel.debug,
          'graph_change': LevitLogLevel.debug,
          'di_register': LevitLogLevel.info,
          'di_resolve': LevitLogLevel.debug,
          'di_delete': LevitLogLevel.info,
          'di_instance_create': LevitLogLevel.debug,
          'di_instance_init': LevitLogLevel.debug,
          'listener_add': LevitLogLevel.debug,
          'listener_remove': LevitLogLevel.debug,
          'reactive_error': LevitLogLevel.error,
          'unknown': LevitLogLevel.debug,
        };
        for (final entry in types.entries) {
          transport.send(LevitFrozenMonitorEvent(envelope(entry.key)));
          expect(levels.last, entry.value, reason: entry.key);
        }
        transport.send(
          LevitFrozenMonitorEvent(envelope('log', {'level': 'warning'})),
        );
        expect(levels.last, LevitLogLevel.warning);
        transport.send(
          LevitFrozenMonitorEvent(envelope('log', {'level': 'future-level'})),
        );
        expect(levels.last, LevitLogLevel.info);
        await transport.close();
        final overridden = LevitConsoleTransport(
          formatter: (level, message) {
            levels.add(level);
            return message;
          },
          output: (_) {},
          levelOverrides: const LevitLogLevelConfig(
            stateChange: LevitLogLevel.error,
          ),
        );
        overridden.send(LevitFrozenMonitorEvent(envelope('state_change')));
        expect(levels.last, LevitLogLevel.error);
        await overridden.close();
      },
    );
  });

  group('monitor edge cases and truncation', () {
    tearDown(() async {
      await LevitMonitor.detach();
    });

    test(
      'formatIsoTimestamp formats local timestamps at epoch second -1 with full date prefix',
      () {
        final minusHalfSecond = DateTime.fromMicrosecondsSinceEpoch(-500000);
        final formatted = formatIsoTimestamp(minusHalfSecond);
        expect(formatted, minusHalfSecond.toIso8601String());
        expect(formatted.startsWith('.'), isFalse);
      },
    );

    test('a complete surrogate pair fits at the shared preview boundary', () {
      const emoji = '\u{1F600}';
      final prefix = 'a' * (LevitEventEnvelope.maxPreviewStringLength - 2);
      final source = LxVar([prefix, '${emoji}x']);
      addTearDown(source.dispose);
      final event = LevitReactiveInitEvent(sessionId: 's1', reactive: source);
      expect(event.freeze().envelope.data['structuredValue'], {
        'value': [prefix, '${emoji}<truncated>'],
        'truncated': true,
      });
    });

    test(
      'UTF-16 surrogate pairs are never split during scalar or structured preview truncation',
      () {
        final emoji = '\u{1F600}'; // 2 UTF-16 code units
        final scalar =
            '${'a' * (LevitEventEnvelope.maxPreviewStringLength - 1)}$emoji';
        final env = LevitEventEnvelope.stateChange(
          sessionId: 's1',
          seq: 1,
          timestamp: '2026-01-01T00:00:00Z',
          reactiveId: '1',
          name: 'emoji',
          ownerId: null,
          isSensitive: false,
          oldValue: null,
          newValue: scalar,
          valueType: 'String',
          typedValue: scalar,
        );
        final preview = (env.data['structuredValue'] as Map)['value'] as String;
        expect(preview,
            '${'a' * (LevitEventEnvelope.maxPreviewStringLength - 1)}<truncated>');

        final reactive = LxVar<List<String>>(
          ['${'b' * (LevitEventEnvelope.maxPreviewStringLength - 1)}$emoji'],
          name: 'list',
        );
        final listEvent = LevitReactiveInitEvent(
          sessionId: 's1',
          reactive: reactive,
        ).freeze();
        final listPreview = ((listEvent.envelope.data['structuredValue']
                as Map)['value'] as List)
            .first as String;
        expect(
          listPreview,
          '${'b' * (LevitEventEnvelope.maxPreviewStringLength - 1)}<truncated>',
        );
      },
    );

    test(
      'LevitConsoleTransport init formatting uses cachedValue without evaluating dirty LxComputed',
      () async {
        final src = 1.lx;
        var evaluated = 0;
        final lazy = LxComputed<int>(() {
          evaluated++;
          return src.value * 2;
        }, name: 'lazy');
        final before = evaluated;
        src.value = 2; // Marks lazy dirty; reading .value would recompute.
        final lines = <String>[];
        final transport = LevitConsoleTransport(
          output: lines.add,
          minLevel: LevitLogLevel.debug,
        );
        transport.send(LevitReactiveInitEvent(sessionId: 's1', reactive: lazy));
        expect(evaluated, before);
        expect(lines.single, contains('INIT: lazy'));
        await transport.close();
        await lazy.dispose();
        await src.dispose();
      },
    );

    test(
      'LevitMonitor.attach validates parameters before detaching an existing monitor',
      () async {
        final first = LevitConsoleTransport(output: (_) {});
        await LevitMonitor.attach(transport: first, historyCapacity: 5);
        expect(LevitMonitor.snapshot, isNotNull);

        await expectLater(
          LevitMonitor.attach(historyCapacity: -1),
          throwsRangeError,
        );
        expect(LevitMonitor.snapshot, isNotNull);
      },
    );

    test(
      'LevitReactiveErrorEvent includes ownerId and repeated middleware enable/disable prunes cleanup futures',
      () async {
        final reactive = LxVar(1, name: 'owned')..ownerId = 'scope/ctrl';
        final errEvent = LevitReactiveErrorEvent(
          sessionId: 's1',
          reactive: reactive,
          error: StateError('boom'),
        );
        expect(errEvent.toJson()['ownerId'], 'scope/ctrl');

        final transport = LevitConsoleTransport(output: (_) {});
        final middleware = LevitMonitorMiddleware(transport: transport);
        for (var i = 0; i < 5; i++) {
          middleware.enable();
          middleware.disable();
          await Future<void>.delayed(Duration.zero);
        }
        await middleware.close();
        await reactive.dispose();
      },
    );

    test(
      'LevitWebSocketTransport ignores missing-ack messages while idle and guards stale microtask acks',
      () async {
        final connections = <_ScriptedConnection>[];
        final transport = LevitWebSocketTransport.connect(
          'ws://127.0.0.1:9999/ws',
          requireAcknowledgement: false,
          connectionBuilder: (_) {
            final c = _ScriptedConnection();
            connections.add(c);
            return c;
          },
        );

        final c1 = connections.single;
        c1.readyCompleter.complete();
        await Future<void>.delayed(Duration.zero);

        // Message without 'ack' while _inFlight == null must not crash or ack.
        c1.incoming.add('{"notice":"hello"}');
        await Future<void>.delayed(Duration.zero);

        // Enqueue a delivery (schedules microtask ack), then disconnect before microtask runs.
        final f1 = transport.send(
          LevitLogEvent(sessionId: 's1', level: LevitLogLevel.info, data: 'm1'),
        );
        await c1.close();
        await f1;
        await transport.close();
      },
    );
  });
}
