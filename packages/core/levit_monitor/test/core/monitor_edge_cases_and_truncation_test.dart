import 'dart:async';

import 'package:levit_monitor/levit_monitor.dart';
import 'package:levit_monitor/spi.dart';
import 'package:levit_monitor/src/iso_timestamp.dart';
import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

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
      final listPreview =
          ((listEvent.envelope.data['structuredValue'] as Map)['value'] as List)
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
      await lazy.close();
      await src.close();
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
      await reactive.close();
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
}
