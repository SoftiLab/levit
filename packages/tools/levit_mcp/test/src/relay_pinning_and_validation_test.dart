import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dart_mcp/client.dart';
import 'package:levit_mcp/levit_mcp.dart';
import 'package:levit_monitor/spi.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:test/test.dart';

void main() {
  group('LevitSessionStore scrubbing, validation, and connection tokens', () {
    test(
      'scrubs retained reactive error records when sensitivity is announced later',
      () {
        final store = LevitSessionStore(historyCapacity: 20);
        final session = store.openSession('s1');

        store.applyEnvelope(
          's1',
          LevitEventEnvelope({
            'seq': 1,
            'type': 'reactive_init',
            'category': 'state',
            'timestamp': '2026-01-01T00:00:00Z',
            'reactiveId': 42,
            'name': 'secretToken',
            'value': 'raw-secret',
          }),
        );
        store.applyEnvelope(
          's1',
          LevitEventEnvelope({
            'seq': 2,
            'type': 'reactive_error',
            'category': 'state',
            'timestamp': '2026-01-01T00:00:01Z',
            'reactiveId': 42,
            'name': 'secretToken',
            'error': 'bad secret raw-secret',
            'stackTrace': '#0 leak',
          }),
        );

        expect(session.recentErrors.single['error'], 'bad secret raw-secret');

        store.applyEnvelope(
          's1',
          LevitEventEnvelope({
            'seq': 3,
            'type': 'reactive_metadata',
            'category': 'state',
            'timestamp': '2026-01-01T00:00:02Z',
            'reactiveId': 42,
            'isSensitive': true,
          }),
        );

        expect(session.recentErrors.single['error'], '***');
        expect(session.recentErrors.single['stackTrace'], isNull);

        // Snapshot hydration with sensitive variable also scrubs prior errors.
        store.applyEnvelope(
          's1',
          LevitEventEnvelope({
            'seq': 4,
            'type': 'reactive_error',
            'category': 'state',
            'timestamp': '2026-01-01T00:00:03Z',
            'reactiveId': 99,
            'name': 'apiKey',
            'error': 'leaked-key',
          }),
        );
        store.applyEnvelope(
          's1',
          LevitEventEnvelope({
            'seq': 0,
            'type': 'snapshot',
            'category': 'system',
            'timestamp': '2026-01-01T00:00:04Z',
            'state': {
              'variables': [
                {
                  'id': 99,
                  'name': 'apiKey',
                  'isSensitive': true,
                  'value': '***',
                },
              ],
            },
          }),
        );

        final apiKeyErr = session.recentErrors.firstWhere(
          (e) => e['reactiveId'] == 99,
        );
        expect(apiKeyErr['error'], '***');
      },
    );

    test(
      'rejects malformed envelopes before mutating state and honors connection tokens',
      () {
        final zeroCap = LevitMcpSession(
          sessionId: 'zero-cap',
          connected: true,
          now: DateTime.utc(2026, 1, 1),
          historyCapacity: 5,
          maxVariables: 10,
          maxRecentErrors: 0,
        );
        zeroCap.recordError({'type': 'log', 'data': 'ignored by zero cap'});
        expect(zeroCap.recentErrors, isEmpty);

        final store = LevitSessionStore(maxSessions: 1, historyCapacity: 10);
        final tokenA = Object();
        final tokenB = Object();

        final s1 = store.openSession('s1', connectionToken: tokenA);
        store.applyEnvelope(
          's1',
          LevitEventEnvelope({
            'seq': 5,
            'type': 'log',
            'level': 'error',
            'category': 'log',
            'timestamp': '2026-01-01T00:00:00Z',
            'data': 'recorded',
          }),
        );
        expect(s1.recentErrors.length, 1);
        expect(s1.snapshot.lastSeq, 5);

        // Stale tokenA disconnect after tokenB took over must not disconnect s1.
        store.openSession('s1', connectionToken: tokenB);
        store.markDisconnected('s1', connectionToken: tokenA);
        expect(s1.connected, isTrue);

        // Current tokenB disconnect succeeds.
        store.markDisconnected('s1', connectionToken: tokenB);
        expect(s1.connected, isFalse);

        // Malformed envelope for a new session must not evict s1 or open s2.
        expect(
          () => store.applyEnvelope(
            's2',
            LevitEventEnvelope({'seq': 1, 'type': 'di_register'}),
          ),
          throwsA(isA<TypeError>()),
        );
        expect(store['s1'], same(s1));
        expect(store['s2'], isNull);

        // Malformed envelope for existing session must not advance lastSeq.
        expect(
          () => store.applyEnvelope(
            's1',
            LevitEventEnvelope({'seq': 99, 'type': 'di_register'}),
          ),
          throwsA(isA<TypeError>()),
        );
        expect(s1.snapshot.lastSeq, 5);

        // Duplicate/older seq on existing session updates token & activity without re-applying.
        final tokenC = Object();
        store.applyEnvelope(
          's1',
          LevitEventEnvelope({
            'seq': 3,
            'type': 'scope_create',
            'category': 'di',
            'timestamp': '2026-01-01T00:00:02Z',
            'scopeId': 99,
            'scopeName': 'stale',
          }),
          connectionToken: tokenC,
        );
        expect(s1.connected, isTrue);
        expect(s1.snapshot.scopes[99], isNull);

        // New session at capacity while s1 is connected throws StateError.
        expect(
          () => store.applyEnvelope(
            's2',
            LevitEventEnvelope({
              'seq': 1,
              'type': 'scope_create',
              'category': 'di',
              'timestamp': '2026-01-01T00:00:03Z',
              'scopeId': 1,
              'scopeName': 'root',
            }),
          ),
          throwsStateError,
        );

        // Disconnecting s1 allows a valid new session s2 to evict s1.
        store.markDisconnected('s1', connectionToken: tokenC);
        final s2 = store.applyEnvelope(
          's2',
          LevitEventEnvelope({
            'seq': 1,
            'type': 'scope_create',
            'category': 'di',
            'timestamp': '2026-01-01T00:00:04Z',
            'scopeId': 1,
            'scopeName': 'root',
          }),
        );
        expect(store['s1'], isNull);
        expect(store['s2'], same(s2));
      },
    );
  });

  group('LevitWebSocketRelay session pinning and lifecycle', () {
    test(
      'pins each producer socket to one sessionId and closes on switch attempt',
      () async {
        final store = LevitSessionStore(historyCapacity: 20);
        final relay = await LevitWebSocketRelay.bind(
          config: LevitMcpConfig(
            port: 0,
            token: 'pin-secret',
            maxConnections: 2,
          ),
          store: store,
        );
        try {
          final ws = await WebSocket.connect(
            '${relay.wsUri}?appId=demo&token=pin-secret',
          );
          try {
            final acks = <Map<String, dynamic>>[];
            final closed = Completer<void>();
            final sub = ws.listen(
              (msg) => acks.add(
                Map<String, dynamic>.from(jsonDecode(msg as String) as Map),
              ),
              onDone: () {
                if (!closed.isCompleted) closed.complete();
              },
            );

            ws.add(
              jsonEncode({
                'seq': 1,
                'sessionId': 'session-a',
                'type': 'scope_create',
                'category': 'di',
                'timestamp': '2026-01-01T00:00:00Z',
                'scopeId': 1,
                'scopeName': 'root',
              }),
            );
            await Future<void>.delayed(const Duration(milliseconds: 50));
            expect(acks, isNotEmpty);
            expect(store['session-a'], isNotNull);

            // Attempting to switch sessionId on the same socket is rejected.
            ws.add(
              jsonEncode({
                'seq': 1,
                'sessionId': 'session-b',
                'type': 'scope_create',
                'category': 'di',
                'timestamp': '2026-01-01T00:00:01Z',
                'scopeId': 2,
                'scopeName': 'hijack',
              }),
            );
            await closed.future.timeout(const Duration(seconds: 3));
            expect(ws.closeCode, WebSocketStatus.policyViolation);
            expect(store['session-b'], isNull);
            await sub.cancel();
          } finally {
            await ws.close();
          }
        } finally {
          await Future.wait([relay.close(), relay.close()]);
        }

        // Attaching a producer stream after relay close immediately closes it with goingAway.
        int? closedCode;
        relay.attachProducerStream(
          stream: const Stream<dynamic>.empty(),
          send: (_) {},
          closeConnection: ([code]) async {
            closedCode = code;
          },
        );
        expect(closedCode, WebSocketStatus.goingAway);
      },
    );

    test(
      'releases upgrade slot on malformed WebSocket upgrade and closes relay if server start throws',
      () async {
        final store = LevitSessionStore(historyCapacity: 10);
        final relay = await LevitWebSocketRelay.bind(
          config: LevitMcpConfig(
            port: 0,
            token: 'upg-secret',
            maxConnections: 1,
          ),
          store: store,
        );
        try {
          // Send malformed upgrade headers (bad Sec-WebSocket-Version) so upgrade throws.
          final rawSocket = await Socket.connect('127.0.0.1', relay.port);
          rawSocket.write(
            'GET /ws?token=upg-secret HTTP/1.1\r\n'
            'Host: 127.0.0.1:${relay.port}\r\n'
            'Connection: Upgrade\r\n'
            'Upgrade: websocket\r\n'
            'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n'
            'Sec-WebSocket-Version: 99\r\n\r\n',
          );
          await rawSocket.flush();
          await rawSocket.drain<void>().timeout(
            const Duration(seconds: 2),
            onTimeout: () {},
          );
          await rawSocket.close();
          await Future<void>.delayed(const Duration(milliseconds: 50));
          expect(relay.activeConnections, 0);
        } finally {
          await relay.close();
        }

        // LevitMcpServer.start closes the bound relay if logSink.writeln throws.
        final pipe = StreamChannelController<String>();
        await expectLater(
          LevitMcpServer.start(
            config: LevitMcpConfig(port: 0, token: 'start-secret'),
            channel: pipe.local,
            logSink: _ThrowingStringSink(),
          ),
          throwsStateError,
        );
        unawaited(pipe.foreign.stream.drain<void>());
        await pipe.foreign.sink.close();
        await pipe.local.sink.close();
      },
    );
  });

  group('LevitMcpProtocolServer argument validation and malformed URIs', () {
    late LevitSessionStore store;
    late StreamChannelController<String> pipe;
    late LevitMcpProtocolServer server;
    late MCPClient client;
    late ServerConnection connection;

    setUp(() async {
      store = LevitSessionStore(historyCapacity: 20);
      store.openSession('s1');
      store.applyEnvelope(
        's1',
        LevitEventEnvelope({
          'seq': 1,
          'type': 'scope_create',
          'category': 'di',
          'timestamp': '2026-01-01T00:00:00Z',
          'scopeId': 1,
          'scopeName': 'root',
        }),
      );
      pipe = StreamChannelController<String>();
      server = LevitMcpProtocolServer(pipe.local, store: store);
      client = MCPClient(Implementation(name: 'validator', version: '1.0.0'));
      connection = client.connectServer(pipe.foreign);
      await connection.initialize(
        InitializeRequest(
          protocolVersion: ProtocolVersion.latestSupported,
          capabilities: client.capabilities,
          clientInfo: client.implementation,
        ),
      );
      connection.notifyInitialized();
      await server.initialized;
    });

    tearDown(() async {
      await client.shutdown();
      await server.shutdown();
    });

    test(
      'returns structured errors for invalid argument types and clamps diagnosis threshold',
      () async {
        final badScopeTree = await connection.callTool(
          CallToolRequest(
            name: 'inspect_scope_tree',
            arguments: {'includeRegistrations': 'yes'},
          ),
        );
        expect(badScopeTree.isError, isTrue);

        final badReactiveGraph = await connection.callTool(
          CallToolRequest(
            name: 'inspect_reactive_graph',
            arguments: {'scopeId': 'not-an-int'},
          ),
        );
        expect(badReactiveGraph.isError, isTrue);

        final badSessionId = await connection.callTool(
          CallToolRequest(
            name: 'query_timeline',
            arguments: {'sessionId': 123},
          ),
        );
        expect(badSessionId.isError, isTrue);

        final missingWatchArg = await connection.callTool(
          CallToolRequest(
            name: 'create_watch',
            arguments: {'operator': '==', 'value': 1},
          ),
        );
        expect(missingWatchArg.isError, isTrue);

        final missingOperator = await connection.callTool(
          CallToolRequest(
            name: 'create_watch',
            arguments: {'reactiveId': 1, 'value': 1},
          ),
        );
        expect(missingOperator.isError, isTrue);

        final clampedDiag = await connection.callTool(
          CallToolRequest(
            name: 'diagnose_runtime',
            arguments: {'highListenerThreshold': 0},
          ),
        );
        expect(clampedDiag.isError, isTrue);

        // Malformed percent encoding in session resource URI does not crash.
        await expectLater(
          connection.readResource(
            ReadResourceRequest(uri: 'levit://sessions/%E0%A4%A/snapshot'),
          ),
          throwsA(anything),
        );

        // Cyclic scope graphs are still surfaced by inspect_scope_tree.
        store.applyEnvelope(
          's1',
          LevitEventEnvelope({
            'seq': 10,
            'type': 'snapshot',
            'category': 'system',
            'timestamp': '2026-01-01T00:00:05Z',
            'state': {
              'scopes': [
                {'id': 10, 'name': 'cycleA', 'parentScopeId': 11},
                {'id': 11, 'name': 'cycleB', 'parentScopeId': 10},
              ],
            },
          }),
        );
        final cyclic = await connection.callTool(
          CallToolRequest(name: 'inspect_scope_tree'),
        );
        expect(cyclic.isError, isNot(true));
        final cyclicJson = Map<String, dynamic>.from(
          jsonDecode((cyclic.content.first as TextContent).text) as Map,
        );
        expect((cyclicJson['roots'] as List), hasLength(1));

        // Invalid maxTaskTreeDepth throws RangeError on construction.
        final badPipe = StreamChannelController<String>();
        expect(
          () => LevitMcpProtocolServer(
            badPipe.local,
            store: store,
            maxTaskTreeDepth: 0,
          ),
          throwsRangeError,
        );
      },
    );
  });
}

class _ThrowingStringSink implements StringSink {
  @override
  void write(Object? object) => throw StateError('sink failed');

  @override
  void writeAll(Iterable objects, [String separator = '']) =>
      throw StateError('sink failed');

  @override
  void writeCharCode(int charCode) => throw StateError('sink failed');

  @override
  void writeln([Object? object = '']) => throw StateError('sink failed');
}
