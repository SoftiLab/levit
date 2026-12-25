import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:levit_dart_core/levit_dart_core.dart';
import 'package:levit_monitor/levit_monitor_io.dart';
import 'package:levit_monitor/spi.dart';
import 'package:test/test.dart';

class MockTransport extends LevitTransport {
  final List<LevitMonitorEvent> sentEvents = [];
  bool isClosed = false;
  final StreamController<void> _connectController =
      StreamController<void>.broadcast();

  @override
  void send(LevitMonitorEvent event) {
    if (isClosed) throw StateError('Transport is closed');
    sentEvents.add(event);
  }

  @override
  Future<void> close() async {
    isClosed = true;
    await _connectController.close();
  }

  @override
  Stream<void> get onConnect => _connectController.stream;

  void simulateConnect() {
    _connectController.add(null);
  }
}

class FailingTransport extends LevitTransport {
  @override
  void send(LevitMonitorEvent event) {
    throw Exception('Send failed');
  }

  @override
  Future<void> close() async => throw Exception('Close failed');

  @override
  Stream<void> get onConnect => const Stream.empty();
}

final class _FakeConnection implements LevitWebSocketConnection {
  final StreamController<Object?> incoming =
      StreamController<Object?>.broadcast();
  final StreamController<String> outgoing =
      StreamController<String>.broadcast();

  @override
  Stream<Object?> get stream => incoming.stream;

  @override
  Future<void> get ready => Future<void>.value();

  @override
  void send(String data) => outgoing.add(data);

  @override
  Future<void> close([int? code, String? reason]) async {
    await incoming.close();
    await outgoing.close();
  }
}

LevitCustomMonitorEvent _event({
  LevitLogLevel level = LevitLogLevel.info,
  Object? error,
}) {
  return LevitCustomMonitorEvent(
    sessionId: 'session',
    namespace: 'levit.task',
    name: 'finished',
    level: level,
    attributes: const <String, Object?>{'category': 'sync'},
    error: error,
  );
}

class StubTransport extends LevitTransport {
  @override
  void send(LevitMonitorEvent event) {}
}

void main() {
  group('file transport', () {
    group('LevitFileTransport', () {
      late Directory tempDir;
      late String filePath;

      setUp(() async {
        tempDir = await Directory.systemTemp.createTemp('file_transport_test');
        filePath = '${tempDir.path}/log.jsonl';
      });

      tearDown(() async {
        await tempDir.delete(recursive: true);
      });

      test('writes LevitDependencyRegisterEvent to file with category',
          () async {
        final transport = LevitFileTransport(filePath);
        final info = LevitDependency(builder: () => 42);
        final event = LevitDependencyRegisterEvent(
          sessionId: 's1',
          scopeId: 1,
          scopeName: 'root',
          key: 'Service',
          info: info,
          source: 'test',
        );

        transport.send(event);
        await Future.delayed(Duration(milliseconds: 100)); // Allow flush
        await transport.close();

        final file = File(filePath);
        expect(file.existsSync(), isTrue);
        final lines = await file.readAsLines();
        expect(lines, hasLength(1));

        final json = jsonDecode(lines.first);
        expect(json['category'], 'di');
        expect(json['type'], 'di_register');
        expect(json['scopeName'], 'root');
      });

      test('writes LevitReactiveChangeEvent to file with category', () async {
        final transport = LevitFileTransport(filePath);
        final reactive = 10.lx.named('rx');
        final change = LevitReactiveChange(
          timestamp: DateTime.now(),
          valueType: int,
          oldValue: 10,
          newValue: 11,
        );
        final event = LevitReactiveChangeEvent(
          sessionId: 's1',
          reactive: reactive,
          change: change,
        );

        transport.send(event);
        await Future.delayed(Duration(milliseconds: 100)); // Allow flush
        await transport.close();

        final file = File(filePath);
        expect(file.existsSync(), isTrue);
        final lines = await file.readAsLines();
        expect(lines, hasLength(1));

        final json = jsonDecode(lines.first);
        expect(json['category'], 'state');
        expect(json['type'], 'state_change');
        expect(json['newValue'], '11');
      });

      test('writes LevitLogEvent to file with correct category', () async {
        final transport = LevitFileTransport(filePath);
        final event = LevitLogEvent(
          sessionId: 's1',
          level: LevitLogLevel.info,
          data: 'test log',
        );

        transport.send(event);
        await Future.delayed(Duration(milliseconds: 100)); // Allow flush
        await transport.close();

        final file = File(filePath);
        expect(file.existsSync(), isTrue);
        final lines = await file.readAsLines();
        expect(lines, hasLength(1));

        final json = jsonDecode(lines.first);
        expect(json['category'], 'log');
        expect(json['type'], 'log');
        expect(json['level'], 'info');
        expect(json['data'], 'test log');
      });

      test('close releases resources', () async {
        final transport = LevitFileTransport(filePath);
        await transport.close();
      });

      test(
        'failed IO is reported after idempotent close attempts cleanup',
        () async {
          final transport = LevitFileTransport(
            tempDir.path,
          ); // A directory cannot be opened as a file.
          transport.send(
            LevitLogEvent(
              sessionId: 'io',
              level: LevitLogLevel.info,
              data: 'write',
            ),
          );
          await expectLater(
            transport.flush(),
            throwsA(isA<LevitMonitorException>()),
          );
          final closing = transport.close();
          expect(identical(closing, transport.close()), isTrue);
          await expectLater(closing, throwsA(isA<LevitMonitorException>()));
          expect(
            () => transport.send(
              LevitLogEvent(
                sessionId: 'io',
                level: LevitLogLevel.info,
                data: 'late',
              ),
            ),
            throwsStateError,
          );
        },
      );
    });
  });

  group('multi transport', () {
    LevitMonitorEvent createEvent() => LevitScopeCreateEvent(
          sessionId: 's1',
          scopeId: 1,
          scopeName: 'test',
          parentScopeId: null,
        );

    group('LevitMultiTransport', () {
      test('broadcasts events to all transports', () async {
        final t1 = MockTransport();
        final t2 = MockTransport();
        final multi = LevitMultiTransport([t1, t2]);
        final event = createEvent();

        await multi.send(event);

        expect(t1.sentEvents.map((event) => event.seq), contains(event.seq));
        expect(t2.sentEvents.map((event) => event.seq), contains(event.seq));
      });

      test('reports errors after attempting every transport', () async {
        final t1 = MockTransport();
        final t2 = FailingTransport(); // Should fail
        final t3 = MockTransport();
        final multi = LevitMultiTransport([t1, t2, t3]);
        final event = createEvent();

        // Should not throw
        await expectLater(
          multi.send(event),
          throwsA(isA<LevitMonitorException>()),
        );

        expect(t1.sentEvents.map((event) => event.seq), contains(event.seq));
        expect(t3.sentEvents.map((event) => event.seq), contains(event.seq));
      });

      test('closes all transports', () async {
        final t1 = MockTransport();
        final t2 = MockTransport();
        final multi = LevitMultiTransport([t1, t2]);

        await multi.close();

        expect(t1.isClosed, isTrue);
        expect(t2.isClosed, isTrue);
      });

      test('re-emits onConnect from any transport', () async {
        final t1 = MockTransport();
        final t2 = MockTransport();
        final multi = LevitMultiTransport([t1, t2]);

        bool connected = false;
        final sub = multi.onConnect.listen((_) => connected = true);

        t2.simulateConnect();
        await Future.delayed(Duration.zero);

        expect(connected, isTrue);
        await sub.cancel();
      });
    });
  });

  group('custom event transport', () {
    test('console maps every custom level and formats errors', () {
      final messages = <String>[];
      final transport = LevitConsoleTransport(
        minLevel: LevitLogLevel.all,
        formatter: (_, message) => message,
        output: messages.add,
      );

      expect(
        () => transport.send(_event(level: LevitLogLevel.off)),
        throwsArgumentError,
      );
      for (final level in <LevitLogLevel>[
        LevitLogLevel.fatal,
        LevitLogLevel.error,
        LevitLogLevel.warning,
        LevitLogLevel.info,
        LevitLogLevel.debug,
        LevitLogLevel.trace,
      ]) {
        transport.send(_event(level: level));
      }
      expect(
        () => transport.send(_event(level: LevitLogLevel.all)),
        throwsArgumentError,
      );
      transport.send(
        _event(level: LevitLogLevel.error, error: StateError('failed')),
      );

      expect(messages, contains(contains('CUSTOM levit.task:finished')));
      expect(messages.last, contains('Error: Bad state: failed'));
    });

    test('file transport categorizes custom events', () async {
      final directory = await Directory.systemTemp.createTemp('levit_custom');
      addTearDown(() => directory.delete(recursive: true));
      final file = File('${directory.path}/events.jsonl');
      final transport = LevitFileTransport(file.path);

      transport.send(_event());
      await transport.close();

      final payload =
          jsonDecode((await file.readAsLines()).single) as Map<String, dynamic>;
      expect(payload['category'], 'custom');
      expect(payload['type'], 'custom');
    });

    test('websocket transport categorizes custom events', () async {
      final connection = _FakeConnection();
      final transport = LevitWebSocketTransport(
        connection,
        requireAcknowledgement: false,
      );
      addTearDown(() async {
        await transport.close();
        await connection.incoming.close();
        await connection.outgoing.close();
      });
      final sent = connection.outgoing.stream.first;

      transport.send(_event());

      final payload = jsonDecode(await sent) as Map<String, dynamic>;
      expect(payload['category'], 'custom');
      expect(payload['type'], 'custom');
    });
  });

  group('transport default onconnect', () {
    test('LevitTransport default onConnect', () {
      final t = StubTransport();
      expect(t.onConnect, isNotNull);
    });
  });
}
