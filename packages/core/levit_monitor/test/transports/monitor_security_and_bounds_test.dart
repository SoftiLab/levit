import 'dart:async';
import 'dart:io';

import 'package:levit_monitor/levit_monitor_io.dart';
import 'package:levit_monitor/spi.dart';
import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

void main() {
  test(
    'LevitConsoleTransport redacts sensitive log payloads, errors, stacks, and sensitive listener contexts',
    () async {
      final lines = <String>[];
      final transport = LevitConsoleTransport(
        output: lines.add,
        minLevel: LevitLogLevel.debug,
      );
      final secret = LxVar('super-secret', name: 'token', isSensitive: true);
      final logEvent = LevitLogEvent(
        sessionId: 's1',
        level: LevitLogLevel.info,
        data: 'bearer-secret-token',
        error: StateError('secret-error-value'),
        stackTrace: StackTrace.fromString('secret-frame'),
        sensitive: true,
      );
      final addEvent = LevitReactiveListenerAddedEvent(
        sessionId: 's1',
        reactive: secret,
        context: const LxListenerContext(type: 'SecretWidget', id: 7),
      );
      final removeEvent = LevitReactiveListenerRemovedEvent(
        sessionId: 's1',
        reactive: secret,
        context: const LxListenerContext(type: 'SecretWidget', id: 7),
      );

      transport.send(logEvent);
      transport.send(addEvent);
      transport.send(removeEvent);

      final combined = lines.join('\n');
      expect(combined, isNot(contains('bearer-secret-token')));
      expect(combined, isNot(contains('secret-error-value')));
      expect(combined, isNot(contains('secret-frame')));
      expect(combined, isNot(contains('SecretWidget')));

      await secret.dispose();
    },
  );

  test(
    'LevitEventEnvelope rejects excessive nesting depth and serialization guards cycles and non-finite numbers',
    () {
      Map<String, dynamic> deep = {'leaf': 1};
      for (var i = 0; i < 70; i++) {
        deep = {'nested': deep};
      }
      expect(
        () => LevitEventEnvelope({'type': 'custom', 'seq': 1, 'data': deep}),
        throwsFormatException,
      );

      final cyclicList = <Object?>[];
      cyclicList.add(cyclicList);
      final custom = LevitCustomMonitorEvent(
        sessionId: 's1',
        namespace: 'app',
        name: 'cyclic',
        attributes: {
          'cycle': cyclicList,
          'nan': double.nan,
          'inf': double.infinity,
        },
      );
      final frozen = custom.freeze();
      expect(frozen.envelope.data['attributes']['nan'], 'NaN');
      expect(frozen.envelope.data['attributes']['inf'], 'Infinity');
      expect(frozen.envelope.data['attributes']['cycle'], ['<cycle>']);

      final logNan = LevitLogEvent(
        sessionId: 's1',
        level: LevitLogLevel.info,
        data: double.nan,
      ).freeze();
      expect(logNan.envelope.data['data'], 'NaN');

      // Deep nested sensitive reactive fails closed instead of exposing raw value.
      final secret = LxVar('hidden', isSensitive: true);
      Object nested = secret;
      for (var i = 0; i < 18; i++) {
        nested = [nested];
      }
      final logDeep = LevitLogEvent(
        sessionId: 's1',
        level: LevitLogLevel.info,
        data: nested,
      ).freeze();
      expect(logDeep.envelope.encode(), isNot(contains('hidden')));
      expect(logDeep.envelope.encode(), contains('<max depth>'));
    },
  );

  test(
    'LevitStateSnapshot does not advance lastSeq on malformed envelope and enforces collection bounds',
    () {
      final snapshot = LevitStateSnapshot(
        maxScopes: 2,
        maxDependencies: 2,
        maxActiveIsolates: 2,
        maxVariableRefs: 2,
      );

      expect(
        () => snapshot.applyEnvelope(
          LevitEventEnvelope({
            'type': 'scope_create',
            'seq': 999999,
          }),
        ),
        throwsA(anything),
      );
      expect(snapshot.lastSeq, -1);

      for (var i = 1; i <= 3; i++) {
        snapshot.applyEnvelope(
          LevitEventEnvelope({
            'type': 'scope_create',
            'seq': i,
            'scopeId': i,
            'scopeName': 's$i',
          }),
        );
        snapshot.applyEnvelope(
          LevitEventEnvelope({
            'type': 'di_register',
            'seq': 10 + i,
            'scopeId': i,
            'scopeName': 's$i',
            'key': 'k$i',
            'isLazy': false,
            'isFactory': false,
            'isAsync': false,
          }),
        );
        snapshot.applyEnvelope(
          LevitEventEnvelope({
            'type': 'custom',
            'seq': 20 + i,
            'namespace': 'levit.tasks',
            'name': 'transition',
            'attributes': {
              'isolateActivityVersion': 1,
              'executionId': 'exec-$i',
              'transition': 'isolateStarted',
              'phase': 'running',
            },
          }),
        );
      }

      expect(snapshot.scopes.length, 2);
      expect(snapshot.dependencies.length, 2);
      expect(snapshot.activeIsolates.length, 2);
      expect(snapshot.lastSeq, 23);
    },
  );

  test(
    'LevitFileTransport rejects symlink targets and enforces maxBytes limit',
    () async {
      final dir = Directory.systemTemp.createTempSync('levit_file_sec_');
      addTearDown(() => dir.deleteSync(recursive: true));

      final realFile = File('${dir.path}/real.ndjson')..writeAsStringSync('');
      final linkPath = '${dir.path}/link.ndjson';
      Link(linkPath).createSync(realFile.path);

      expect(
        () => LevitFileTransport(linkPath),
        throwsA(isA<FileSystemException>()),
      );
      expect(
        () => LevitFileTransport('${dir.path}/bad.ndjson', maxBytes: 0),
        throwsRangeError,
      );

      final defaultPath = '${dir.path}/default.ndjson';
      File(defaultPath).openSync(mode: FileMode.write)
        ..truncateSync(LevitFileTransport.defaultMaxBytes - 1)
        ..closeSync();
      final byDefault = LevitFileTransport(defaultPath);
      byDefault.send(LevitLogEvent(
          sessionId: 's1', level: LevitLogLevel.info, data: 'too much'));
      expect(byDefault.maxBytes, LevitFileTransport.defaultMaxBytes);
      expect(byDefault.droppedEvents, 1);
      await byDefault.close();

      final boundedPath = '${dir.path}/bounded.ndjson';
      File(boundedPath).writeAsStringSync('existing\n');
      final transport = LevitFileTransport(boundedPath, maxBytes: 220);
      final e1 = LevitLogEvent(
        sessionId: 's1',
        level: LevitLogLevel.info,
        data: 'a' * 20,
      );
      final e2 = LevitLogEvent(
        sessionId: 's1',
        level: LevitLogLevel.info,
        data: 'b' * 200,
      );
      transport.send(e1);
      transport.send(e2);
      expect(transport.droppedEvents, 1);
      await transport.close();
    },
  );

  test(
    'sanitizes custom toJson returning NaN, forwards multi-transport onConnect errors, and bounds snapshot restore/listener views',
    () async {
      final nanEvent = LevitLogEvent(
        sessionId: 's1',
        level: LevitLogLevel.info,
        data: _NanJsonPayload(),
      );
      expect(nanEvent.toJson()['data'], {'score': 'NaN'});

      final failingConnect = _ErrorOnConnectTransport();
      final multi = LevitMultiTransport([failingConnect]);
      final seenErrors = <Object>[];
      final sub = multi.onConnect.listen((_) {}, onError: seenErrors.add);
      failingConnect.controller.addError(StateError('connect boom'));
      await Future<void>.delayed(Duration.zero);
      expect(seenErrors, hasLength(1));
      await sub.cancel();
      await multi.close();

      expect(() => LevitStateSnapshot(maxDependencies: 0), throwsRangeError);
      expect(() => LevitStateSnapshot(maxActiveIsolates: 0), throwsRangeError);
      expect(() => LevitStateSnapshot(maxVariableRefs: 0), throwsRangeError);

      final snap = LevitStateSnapshot(
        maxScopes: 1,
        maxDependencies: 1,
        maxActiveIsolates: 1,
        maxVariableRefs: 1,
      );
      snap.applyEnvelope(
        LevitEventEnvelope({
          'seq': 1,
          'type': 'reactive_init',
          'category': 'state',
          'timestamp': '2026-01-01T00:00:00Z',
          'reactiveId': 1,
          'name': 'counter',
          'value': 0,
        }),
      );
      for (var viewId = 1; viewId <= 2; viewId++) {
        snap.applyEnvelope(
          LevitEventEnvelope({
            'seq': 1 + viewId,
            'type': 'listener_add',
            'category': 'state',
            'timestamp': '2026-01-01T00:00:00Z',
            'reactiveId': 1,
            'context': {
              'id': viewId,
              'type': 'Widget',
              'data': {'kind': 'view', 'label': 'View$viewId'},
            },
          }),
        );
      }
      expect(snap.variables[1]?.views.length, 1);

      snap.applyEnvelope(
        LevitEventEnvelope({
          'seq': 10,
          'type': 'snapshot',
          'category': 'system',
          'timestamp': '2026-01-01T00:00:00Z',
          'state': {
            'scopes': [
              {'id': 1, 'name': 's1'},
              {'id': 2, 'name': 's2'},
            ],
            'dependencies': [
              {
                'scopeId': 1,
                'key': 'A',
                'isLazy': false,
                'isFactory': false,
                'isAsync': false,
                'status': 'active',
              },
              {
                'scopeId': 1,
                'key': 'B',
                'isLazy': false,
                'isFactory': false,
                'isAsync': false,
                'status': 'active',
              },
            ],
            'activeIsolates': [
              {
                'seq': 1,
                'type': 'custom',
                'attributes': {'executionId': 'e1'},
              },
              {
                'seq': 2,
                'type': 'custom',
                'attributes': {'executionId': 'e2'},
              },
            ],
          },
        }),
      );
      expect(snap.scopes.length, 1);
      expect(snap.dependencies.length, 1);
      expect(snap.activeIsolates.length, 1);
    },
  );

  test(
    'dart:io WebSocket connector sends Authorization Bearer header and completes ready cleanly on early close',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      final authHeader = Completer<String?>();
      final queryToken = Completer<String?>();
      server.listen((request) async {
        authHeader
            .complete(request.headers.value(HttpHeaders.authorizationHeader));
        queryToken.complete(request.uri.queryParameters['token']);
        final socket = await WebSocketTransformer.upgrade(request);
        await socket.close();
      });

      final transport = LevitWebSocketTransport.connect(
        'ws://127.0.0.1:${server.port}/ws',
        token: 'io-secret',
      );
      expect(await authHeader.future, 'Bearer io-secret');
      expect(await queryToken.future, isNull);
      await transport.close();

      // Early close before ready completes cleanly without lingering timeout.
      final hangingServer = await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      addTearDown(hangingServer.close);
      final early = LevitWebSocketTransport.connect(
        'ws://127.0.0.1:${hangingServer.port}/ws',
        acknowledgementTimeout: const Duration(seconds: 5),
      );
      await early.close();
    },
  );
}

class _NanJsonPayload {
  Map<String, Object?> toJson() => {'score': double.nan};
}

class _ErrorOnConnectTransport extends LevitTransport {
  final controller = StreamController<void>.broadcast();

  @override
  Stream<void> get onConnect => controller.stream;

  @override
  void send(LevitMonitorEvent event) {}

  @override
  Future<void> close() => controller.close();
}
