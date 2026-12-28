import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:levit_dart_core/levit_dart_core.dart';
import 'package:levit_monitor/levit_monitor.dart';
import 'package:levit_monitor/spi.dart';
import 'package:test/test.dart';

import '../core/monitor_errors_and_truncation_test.dart' show envelope;

class _MockConnection implements LevitWebSocketConnection {
  bool closed = false;
  final List<String> sent = [];
  final StreamController<Object?> _controller = StreamController<Object?>();

  @override
  Stream<Object?> get stream => _controller.stream;

  @override
  Future<void> get ready => Future.value();

  @override
  void send(String data) {
    if (closed) throw 'Sink closed';
    sent.add(data);
  }

  @override
  Future<void> close([int? code, String? reason]) async {
    closed = true;
    unawaited(_controller.close());
  }
}

class _MockConnectionWithReadyError extends _MockConnection {
  @override
  Future<void> get ready => Future.error('Intentional ready error');
}

Future<HttpServer> _rejectingRelay(int closeCode) =>
    HttpServer.bind('127.0.0.1', 0).then((server) {
      server.transform(WebSocketTransformer()).listen((socket) {
        socket.listen((_) => socket.close(closeCode));
      });
      addTearDown(() => server.close(force: true));
      return server;
    });

class FakeConnection implements LevitWebSocketConnection {
  FakeConnection({this.cancelError, this.cancelGate});
  final Object? cancelError;
  final Completer<void>? cancelGate;
  final connected = Completer<void>();
  Object? closeError;
  final sent = <String>[];
  bool closed = false;
  late final input = StreamController<Object?>(
    onCancel: () async {
      await cancelGate?.future;
      if (cancelError != null) throw cancelError!;
    },
  );
  @override
  Stream<Object?> get stream => input.stream;
  @override
  Future<void> get ready => connected.future;
  @override
  void send(String data) => sent.add(data);
  @override
  Future<void> close([int? code, String? reason]) async {
    closed = true;
    unawaited(input.close());
    if (closeError != null) throw closeError!;
  }
}

void main() {
  group('websocket fault', () {
    group('LevitWebSocketTransport Fault Handling', () {
      setUp(() {
        LevitMonitorTransportSpi.webSocketReconnectBaseDelay =
            const Duration(milliseconds: 10);
      });

      tearDown(() {
        LevitMonitorTransportSpi.webSocketReconnectBaseDelay =
            const Duration(seconds: 1);
      });

      test(
        'Handles invalid URL connection failure by scheduling reconnect',
        () async {
          expect(
            LevitMonitorTransportSpi.webSocketReconnectBaseDelay,
            const Duration(milliseconds: 10),
          );
          int builderCalls = 0;
          final retried = Completer<void>();

          final transport = LevitWebSocketTransport.connect(
            'ws://invalid-url',
            allowInsecureRemote: true,
            connectionBuilder: (uri) {
              builderCalls++;
              if (builderCalls >= 2 && !retried.isCompleted) retried.complete();
              throw 'Connection failed';
            },
          );

          await retried.future.timeout(const Duration(seconds: 2));
          expect(builderCalls, greaterThanOrEqualTo(2));
          await transport.close();
        },
      );

      test('Triggers onReady callback when ready future completes', () async {
        final ready = Completer<void>();
        int onReadyCalls = 0;
        final transport = LevitWebSocketTransport.connect(
          'ws://localhost',
          connectionBuilder: (uri) => _MockConnection(),
          onReady: (t) {
            onReadyCalls++;
            if (!ready.isCompleted) ready.complete();
          },
        );

        await ready.future.timeout(const Duration(seconds: 2));
        expect(onReadyCalls, 1);
        await transport.close();
      });

      test('Handles ready future error and triggers onError callback',
          () async {
        final errored = Completer<Object>();
        int onErrorCalls = 0;
        final transport = LevitWebSocketTransport.connect(
          'ws://localhost',
          connectionBuilder: (uri) => _MockConnectionWithReadyError(),
          onError: (e) {
            onErrorCalls++;
            if (!errored.isCompleted) errored.complete(e);
          },
        );

        expect(
          await errored.future.timeout(const Duration(seconds: 2)),
          equals('Intentional ready error'),
        );
        expect(onErrorCalls, greaterThanOrEqualTo(1));
        await transport.close();
      });

      test('Handling disconnect during send triggers reconnect', () async {
        final mockConnection = _MockConnection();
        int connectCount = 0;
        final reconnected = Completer<void>();

        final transport = LevitWebSocketTransport.connect(
          'ws://localhost',
          connectionBuilder: (uri) {
            connectCount++;
            if (connectCount == 1) return mockConnection;
            if (!reconnected.isCompleted) reconnected.complete();
            return _MockConnection();
          },
        );

        await transport.onConnect.first.timeout(const Duration(seconds: 2));
        mockConnection.closed = true;

        final rx = 0.lx.named('test');
        addTearDown(rx.dispose);
        unawaited(
          transport.send(LevitReactiveInitEvent(sessionId: 's', reactive: rx)),
        );

        await reconnected.future.timeout(const Duration(seconds: 2));
        expect(connectCount, greaterThanOrEqualTo(2));
        await transport.close();
      });
    });
  });

  group('websocket rejection', () {
    test('a relay that finds a message too large is reported with a remedy',
        () async {
      final server = await _rejectingRelay(1009);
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
      final server = await _rejectingRelay(1001);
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

    test(
        'retries back off after rejection and reset only after acknowledgement',
        () {
      fakeAsync((clock) {
        final attempts = <Duration>[];
        late FakeConnection socket;
        final transport = LevitWebSocketTransport.connect(
          'ws://localhost',
          connectionBuilder: (_) {
            attempts.add(clock.elapsed);
            socket = FakeConnection()..connected.complete();
            return socket;
          },
        );
        clock.flushMicrotasks();

        int sendState() {
          final event = LevitLogEvent(
              sessionId: 's', level: LevitLogLevel.info, data: 'state');
          unawaited(transport.send(event));
          expect(socket.sent, hasLength(1));
          return event.seq;
        }

        try {
          // Each handshake succeeds, but the relay rejects the first two sends.
          for (final seconds in [1, 2]) {
            sendState();
            socket.input.addError(StateError('Message too large (1009)'));
            clock.elapse(Duration(seconds: seconds));
          }
          expect(attempts, [
            Duration.zero,
            const Duration(seconds: 1),
            const Duration(seconds: 3),
          ]);
          expect(transport.droppedEvents, 2);

          final seq = sendState();
          socket.input.add(jsonEncode({'ack': seq}));
          unawaited(socket.input.close());
          clock.elapse(const Duration(seconds: 1));
          expect(attempts, hasLength(4));
          expect(attempts.last, const Duration(seconds: 4));
          expect(transport.droppedEvents, 2);
        } finally {
          unawaited(transport.close());
          clock.flushMicrotasks();
        }
      });
    });
  });

  group('websocket cleanup acceptance', () {
    test('bounds validate before connecting', () {
      expect(
        () => LevitWebSocketTransport(FakeConnection(), capacity: 0),
        throwsRangeError,
      );
      expect(
        () => LevitWebSocketTransport(
          FakeConnection(),
          acknowledgementTimeout: Duration.zero,
        ),
        throwsArgumentError,
      );
    });

    test(
      'queue overflow drops oldest pending events and flush awaits acknowledgement',
      () async {
        final connection = FakeConnection();
        final transport = LevitWebSocketTransport(connection, capacity: 2);
        final first =
            transport.send(LevitFrozenMonitorEvent(envelope('first')));
        final second = transport.send(
          LevitFrozenMonitorEvent(envelope('second')),
        );
        final third =
            transport.send(LevitFrozenMonitorEvent(envelope('third')));
        await first;
        expect(transport.droppedEvents, 1);
        connection.connected.complete();
        await Future<void>.delayed(Duration.zero);
        expect(jsonDecode(connection.sent.single)['type'], 'second');
        var flushed = false;
        final flushing = transport.flush().then((_) => flushed = true);
        connection.input.add('{unrelated');
        connection.input.add(jsonEncode({'ack': -1}));
        await Future<void>.delayed(Duration.zero);
        expect(flushed, isFalse);
        connection.input.add(jsonEncode({'ack': 1}));
        await second;
        connection.input.add(jsonEncode({'ack': 1}));
        await third;
        await flushing;
        await transport.close();
        await transport.send(LevitFrozenMonitorEvent(envelope('closed')));
        expect(connection.sent.length, 2);
        await connection.input.close();
      },
    );

    test(
      'full in-flight slot drops new events and timeout disconnects with accounting',
      () async {
        final connection = FakeConnection()..connected.complete();
        final transport = LevitWebSocketTransport(
          connection,
          capacity: 1,
          acknowledgementTimeout: const Duration(milliseconds: 20),
        );
        await Future<void>.delayed(Duration.zero);
        final first =
            transport.send(LevitFrozenMonitorEvent(envelope('first')));
        await transport.send(LevitFrozenMonitorEvent(envelope('dropped')));
        expect(transport.droppedEvents, 1);
        await first;
        expect(transport.droppedEvents, 2);
        await transport.send(LevitFrozenMonitorEvent(envelope('offline')));
        expect(transport.droppedEvents, 3);
        await transport.close();
        await connection.input.close();
      },
    );

    test('acknowledgement-free transport drains without relay support',
        () async {
      final connection = FakeConnection()..connected.complete();
      final transport = LevitWebSocketTransport(
        connection,
        requireAcknowledgement: false,
      );
      await transport.send(LevitFrozenMonitorEvent(envelope('event')));
      await transport.close();
      expect(connection.sent, hasLength(1));
      await connection.input.close();
    });

    for (final disconnect in [false, true]) {
      test(
        'cleanup drains both subscription and socket failures, disconnect=$disconnect',
        () async {
          final gate = Completer<void>();
          final connection = FakeConnection(
            cancelError: StateError('subscription'),
            cancelGate: gate,
          )..connected.complete();
          connection.closeError = StateError('socket');
          final transport = LevitWebSocketTransport(connection);
          await Future<void>.delayed(Duration.zero);
          if (disconnect) {
            connection.input.addError(StateError('lost connection'));
          }
          await Future<void>.delayed(Duration.zero);
          var done = false;
          final closing = transport.close();
          final checked = expectLater(
            closing,
            throwsA(isA<LevitMonitorException>()),
          );
          unawaited(
            closing.then<void>(
              (_) => done = true,
              onError: (Object _) {
                done = true;
              },
            ),
          );
          await Future<void>.delayed(Duration.zero);
          expect(done, isFalse);
          gate.complete();
          await checked;
          expect(connection.closed, isTrue);
          await connection.input.close();
        },
      );
    }

    test(
      'close before ready drops pending events and awaits failed connection release',
      () async {
        final connection = FakeConnection(
          cancelError: StateError('subscription'),
        );
        connection.closeError = StateError('socket');
        final transport = LevitWebSocketTransport(connection);
        final sending = transport.send(
          LevitFrozenMonitorEvent(envelope('pending')),
        );
        await expectLater(
          transport.close(),
          throwsA(
            isA<LevitMonitorException>().having(
              (e) => e.failures.length,
              'attempted both releases',
              2,
            ),
          ),
        );
        await sending;
        expect(transport.droppedEvents, 1);
        connection.connected.complete();
        await connection.input.close();
      },
    );
  });
}
