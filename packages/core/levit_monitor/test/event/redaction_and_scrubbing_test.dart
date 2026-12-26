import 'dart:async';
import 'dart:convert';

import 'package:levit_dart_core/levit_dart_core.dart';
import 'package:levit_monitor/levit_monitor.dart';
import 'package:levit_monitor/spi.dart';
import 'package:test/test.dart';

class _RecordingTransport extends LevitTransport {
  final List<LevitMonitorEvent> events = [];

  @override
  void send(LevitMonitorEvent event) => events.add(event);
}

class _Session {
  final tokens = LxMap<String, String>(
      initial: {'access': 'secret-map'}, isSensitive: true);
  final codes = LxList<String>(initial: ['secret-list'], isSensitive: true);

  Object toJson() => {'user': 'Ada', 'tokens': tokens, 'codes': codes};
}

class _Wrapper {
  final session = _Session();
  Object toJson() => {'session': session};
}

class _Broken {
  Object toJson() => throw StateError('unavailable');

  @override
  String toString() => 'broken';
}

class _CountedValue {
  int reads = 0;

  @override
  String toString() => 'read ${++reads}';
}

class _BlockingSendTransport extends LevitTransport {
  final Completer<void> sendStarted = Completer<void>();
  final Completer<void> releaseSend = Completer<void>();
  final List<LevitMonitorEvent> events = [];

  @override
  Future<void> send(LevitMonitorEvent event) async {
    events.add(event);
    if (!sendStarted.isCompleted) sendStarted.complete();
    await releaseSend.future;
  }
}

class MockTransport extends LevitTransport {
  final List<LevitMonitorEvent> events = [];

  @override
  void send(LevitMonitorEvent event) {
    events.add(event);
  }

  @override
  Future<void> close() async {}

  @override
  Stream<void> get onConnect => const Stream.empty();
}

void main() {
  group('filtered metadata sensitive scrub', () {
    late _RecordingTransport transport;

    setUp(() async {
      transport = _RecordingTransport();
      await LevitMonitor.attach(transport: transport, historyCapacity: 50);
    });

    tearDown(() async {
      LevitMonitor.setFilter(null);
      await LevitMonitor.detach();
      await Levit.reset(force: true);
    });

    test(
      'marking a reactive sensitive scrubs snapshot even when metadata events are filtered out',
      () async {
        final token = LxVar<String>('plaintext-secret').named('token');
        await LevitMonitor.flush();

        // Filter out metadata events (keeping only state_change events).
        LevitMonitor.setFilter(
          (event) => event.toJson()['type'] == 'state_change',
        );

        token.isSensitive = true;
        await LevitMonitor.flush();

        final snapshot = LevitMonitor.snapshot;
        expect(snapshot, isNotNull);
        if (snapshot == null) return;
        expect(snapshot.toString(), isNot(contains('plaintext-secret')));

        final variables =
            (snapshot['variables'] as List).cast<Map<String, dynamic>>();
        final entry = variables.firstWhere((v) => v['id'] == token.id);
        expect(entry['isSensitive'], isTrue);
        expect(entry['value'], '***');

        await token.dispose();
      },
    );
  });

  group('log event nested json redaction', () {
    String encode(Object? data) => jsonEncode(
        LevitLogEvent(sessionId: 's', level: LevitLogLevel.info, data: data)
            .toJson());

    test('sensitive collections returned by toJson never reach a log', () {
      for (final data in [
        _Session(),
        _Wrapper(),
        {'nested': _Session()},
        [_Wrapper()],
        LxList<_Session>(initial: [_Session()]),
      ]) {
        final encoded = encode(data);
        expect(encoded, isNot(contains('secret')));
        expect(encoded, contains('Ada'));
      }
    });

    test('a reactive holding such an object does not leak it either', () {
      expect(encode(LxVar(_Session())), isNot(contains('secret')));
      expect(encode({'session': LxVar(_Session())}), isNot(contains('secret')));
    });

    test('an object whose toJson fails is logged as text', () {
      expect(encode(_Broken()), contains('broken'));
    });
  });

  group('nested collection redaction', () {
    group('Nested collection redaction in monitor events', () {
      test('display and structured fields share a single collection preview',
          () async {
        final item = _CountedValue();
        final value = [item];
        final source = LxVar(value);
        addTearDown(source.dispose);
        final change = LevitReactiveChange(
          valueType: List,
          oldValue: const [],
          newValue: value,
        );
        final init = LevitReactiveInitEvent(sessionId: 's', reactive: source);
        final update = LevitReactiveChangeEvent(
            sessionId: 's', reactive: source, change: change);
        final batch = LevitReactiveBatchEvent(
            sessionId: 's', change: LevitReactiveBatch([(source, change)]));
        for (final event in [init, update, batch]) {
          item.reads = 0;
          final data = event.freeze().envelope.data;
          final fields =
              event == batch ? (data['entries'] as List).single : data;
          expect(
              fields[event == init ? 'initialValue' : 'newValue'], '[read 1]');
          expect(fields['structuredValue']['value'], ['read 1']);
          expect(item.reads, 1);
        }
        source.isSensitive = true;
        final hidden = update.freeze().envelope.data;
        expect(hidden['newValue'], '***');
        expect(hidden, isNot(contains('structuredValue')));
        expect(item.reads, 1);
      });

      test(
        'LevitReactiveChangeEvent formats nested maps, iterables, nulls, sensitive reactives, and deep graphs without leaking secrets',
        () async {
          final secret = LxVar('top-secret', isSensitive: true);
          final secretKey = LxVar('secret-key', isSensitive: true);
          final rx = LxVar<Object?>(null);

          dynamic deep = 'leaf';
          for (var i = 0; i < 18; i++) {
            deep = <Object?>[deep];
          }

          final payload = <Object?, Object?>{
            'empty': null,
            'items': <Object?>[1, secret, null],
            secretKey: 'value',
            'deep': deep,
          };

          final event = LevitReactiveChangeEvent(
            sessionId: 'session',
            reactive: rx,
            change: LevitReactiveChange<Object?>(
              valueType: Object,
              oldValue: null,
              newValue: payload,
              restore: (_) {},
            ),
          );

          final json = event.toJson();
          final rendered = json['newValue'] as String;
          expect(rendered, contains('empty: null'));
          expect(rendered, contains('[1, '));
          expect(rendered, contains('***'));
          expect(rendered, isNot(contains('top-secret')));
          expect(rendered, isNot(contains('secret-key')));

          // Log event serialization redacts sensitive reactive map keys too.
          final logEvent = LevitLogEvent(
            sessionId: 'session',
            level: LevitLogLevel.info,
            data: <Object?, Object?>{secretKey: 'visible'},
          );
          final logJson = logEvent.toJson();
          final serialized = logJson['data'] as Map<dynamic, dynamic>;
          expect(serialized.keys.single, isNot(contains('secret-key')));
          expect(serialized.values.single, 'visible');

          await rx.dispose();
          await secret.dispose();
          await secretKey.dispose();
        },
      );
    });
  });

  group('redaction and transport transitions', () {
    tearDown(() async {
      await LevitMonitor.detach();
      LevitMonitor.setFilter(null);
      LevitMonitor.setObfuscator(null);
      LevitMonitor.setLogLevel(LevitLogLevel.all);
      await Levit.reset(force: true);
    });

    group(
      'Sensitive redaction in nested maps, listener events, and batch history',
      () {
        test(
          'redacts sensitive reactive map keys during event serialization',
          () {
            final secretKey = LxVar('api-secret-key', isSensitive: true);
            final container = LxVar<Map<Object, Object?>>({
              secretKey: 'visible-value',
            });
            final event = LevitReactiveInitEvent(
              sessionId: 's1',
              reactive: container,
            );

            final encoded = event.toJson()['initialValue'] as String;
            expect(encoded, isNot(contains('api-secret-key')));
            expect(encoded, contains('***'));

            container.dispose();
            secretKey.dispose();
          },
        );

        test(
          'redacts listener context on LevitReactiveListenerRemovedEvent when sensitive',
          () {
            final secret = LxVar('token', isSensitive: true);
            final context = LxListenerContext(
              type: 'Widget',
              id: 1,
              data: {'token': 'secret'},
            );

            final withContext = LevitReactiveListenerRemovedEvent(
              sessionId: 's1',
              reactive: secret,
              context: context,
            ).toJson();
            expect(withContext['context'], '***');

            final withoutContext = LevitReactiveListenerRemovedEvent(
              sessionId: 's1',
              reactive: secret,
            ).toJson();
            expect(withoutContext['context'], isNull);

            secret.dispose();
          },
        );

        test(
          'redacts unredacted incoming updates for sensitive reactive models',
          () {
            final snapshot = LevitStateSnapshot(maxEvents: 10);
            snapshot.applyEnvelope(
              LevitEventEnvelope({
                'seq': 1,
                'timestamp': DateTime.now().toIso8601String(),
                'sessionId': 's1',
                'type': 'reactive_init',
                'category': 'state',
                'reactiveId': '42',
                'name': 'secret',
                'isSensitive': true,
                'initialValue': '***',
                'valueType': 'String',
              }),
            );

            snapshot.applyEnvelope(
              LevitEventEnvelope({
                'seq': 2,
                'timestamp': DateTime.now().toIso8601String(),
                'sessionId': 's1',
                'type': 'state_change',
                'category': 'state',
                'reactiveId': '42',
                'newValue': 'leaked-secret',
                'valueType': 'String',
              }),
            );

            expect(snapshot.variables[42]?.value, '***');
          },
        );

        test(
          'scrubSensitiveReactive redacts matching batch entries and preserves others',
          () {
            final snapshot = LevitStateSnapshot(maxEvents: 10);
            snapshot.applyEnvelope(
              LevitEventEnvelope({
                'seq': 1,
                'timestamp': DateTime.now().toIso8601String(),
                'sessionId': 's1',
                'type': 'batch',
                'category': 'state',
                'entries': [
                  {
                    'reactiveId': '10',
                    'isSensitive': false,
                    'oldValue': 'old-secret',
                    'newValue': 'new-secret',
                  },
                  {
                    'reactiveId': '11',
                    'isSensitive': false,
                    'oldValue': 'keep-old',
                    'newValue': 'keep-new',
                  },
                ],
              }),
            );
            snapshot.applyEnvelope(
              LevitEventEnvelope({
                'seq': 2,
                'timestamp': DateTime.now().toIso8601String(),
                'sessionId': 's1',
                'type': 'batch',
                'category': 'state',
                'entries': [
                  {'reactiveId': '99', 'oldValue': 'x', 'newValue': 'y'},
                ],
              }),
            );

            snapshot.scrubSensitiveReactive('10');

            final batchEntries = snapshot.events.first.data['entries'] as List;
            final scrubbed = batchEntries[0] as Map;
            final untouched = batchEntries[1] as Map;
            expect(scrubbed['isSensitive'], isTrue);
            expect(scrubbed['oldValue'], '***');
            expect(scrubbed['newValue'], '***');
            expect(untouched['oldValue'], 'keep-old');
            expect(untouched['newValue'], 'keep-new');
          },
        );
      },
    );

    group('WebSocket URL scheme validation and transport transitions', () {
      test('rejects non-ws and non-wss URL schemes', () {
        expect(
          () => LevitWebSocketTransport.connect('http://127.0.0.1:9200/ws'),
          throwsArgumentError,
        );
      });

      test(
        'concurrent flush waits for paused transport update transition',
        () async {
          final first = _BlockingSendTransport();
          final second = _BlockingSendTransport()..releaseSend.complete();
          final middleware = LevitMonitorMiddleware(transport: first);
          middleware.enable();

          final counter = 0.lx;
          counter.value = 1;
          await first.sendStarted.future;

          // flush() enters _flushQueue and awaits _pumping while first.send is in flight.
          final flushing = middleware.flush();
          await Future<void>.delayed(Duration.zero);

          // updateTransport pauses pumping while an extra event stays queued.
          final updating = middleware.updateTransport(transport: second);
          counter.value = 2;
          await Future<void>.delayed(Duration.zero);

          first.releaseSend.complete();
          await Future.wait([updating, flushing]);

          await middleware.close();
          await counter.dispose();
        },
      );
    });

    group('Console transport raw event level dispatch', () {
      test(
        'handles raw init, dependency register/resolve, and error events',
        () async {
          final lines = <String>[];
          final transport = LevitConsoleTransport(
            minLevel: LevitLogLevel.trace,
            levelOverrides: const LevitLogLevelConfig(
              reactiveInit: LevitLogLevel.info,
              diRegister: LevitLogLevel.debug,
              diResolve: LevitLogLevel.info,
              reactiveError: LevitLogLevel.fatal,
            ),
            formatter: (_, message) => message,
            output: lines.add,
          );
          final reactive = 1.lx.named('count');
          final dep = LevitDependency<int>(instance: 1);

          transport.send(
            LevitReactiveInitEvent(sessionId: 's1', reactive: reactive),
          );
          transport.send(
            LevitDependencyRegisterEvent(
              sessionId: 's1',
              scopeId: 1,
              scopeName: 'root',
              key: 'int',
              info: dep,
              source: 'put',
            ),
          );
          transport.send(
            LevitDependencyResolveEvent(
              sessionId: 's1',
              scopeId: 1,
              scopeName: 'root',
              key: 'int',
              info: dep,
              source: 'find',
            ),
          );
          transport.send(
            LevitReactiveErrorEvent(
              sessionId: 's1',
              reactive: reactive,
              error: StateError('boom'),
            ),
          );

          expect(lines, hasLength(4));
          await transport.close();
          await reactive.dispose();
        },
      );
    });
  });

  group('test sensitive data protection', () {
    group('Sensitive Data Protection', () {
      late MockTransport transport;

      setUp(() async {
        transport = MockTransport();
        await LevitMonitor.attach(transport: transport);
        LevitMonitor.setObfuscator(null); // Reset to default
      });

      tearDown(() async {
        await LevitMonitor.detach();
        Levit.reset(force: true);
      });

      test('default obfuscation masks sensitive data with ***', () async {
        final password = 'my-secret-password'.lxVar(
          name: 'password',
          isSensitive: true,
        );

        // Allow events to reach transport
        await Future.delayed(const Duration(milliseconds: 10));

        final initEvent = transport.events.firstWhere(
          (e) => e.toJson()['type'] == 'reactive_init',
        );
        expect(initEvent.toJson()['initialValue'], '***');
        expect(initEvent.toJson()['isSensitive'], true);

        password.value = 'new-password';

        // Allow events to reach transport
        await Future.delayed(const Duration(milliseconds: 10));

        final changeEvent = transport.events.firstWhere(
          (e) => e.toJson()['type'] == 'state_change',
        );
        expect(changeEvent.toJson()['oldValue'], '***');
        expect(changeEvent.toJson()['newValue'], '***');
      });

      test('custom obfuscator is respected', () async {
        LevitMonitor.setObfuscator((value) => 'HIDDEN(${value.length})');

        'abc-123'.lxVar(name: 'token', isSensitive: true);

        await Future.delayed(const Duration(milliseconds: 10));

        final initEvent = transport.events.firstWhere(
          (e) => e.toJson()['type'] == 'reactive_init',
        );
        expect(initEvent.toJson()['initialValue'], 'HIDDEN(7)');
      });

      test('non-sensitive data is not obfuscated', () async {
        final count = 0.lxVar(name: 'count');

        await Future.delayed(const Duration(milliseconds: 10));

        final initEvent = transport.events.firstWhere(
          (e) => e.toJson()['type'] == 'reactive_init',
        );
        expect(initEvent.toJson()['initialValue'], '0');
        expect(initEvent.toJson()['isSensitive'], false);

        count.value = 1;

        await Future.delayed(const Duration(milliseconds: 10));

        final changeEvent = transport.events.firstWhere(
          (e) => e.toJson()['type'] == 'state_change',
        );
        expect(changeEvent.toJson()['newValue'], '1');
      });

      test('batch updates respect sensitivity per variable', () async {
        final sensitive = 'secret'.lxVar(name: 'sensitive', isSensitive: true);
        final normal = 'public'.lxVar(name: 'normal');

        Levit.batch(() {
          sensitive.value = 'new-secret';
          normal.value = 'new-public';
        });

        await Future.delayed(const Duration(milliseconds: 10));

        final batchEvent = transport.events.firstWhere(
          (e) => e.toJson()['type'] == 'batch',
        );
        final entries = batchEvent.toJson()['entries'] as List;

        final sEntry = entries.firstWhere(
          (e) =>
              e['name'] == 'sensitive' ||
              e['reactiveId'] == sensitive.id.toString(),
        );
        final nEntry = entries.firstWhere(
          (e) =>
              e['name'] == 'normal' || e['reactiveId'] == normal.id.toString(),
        );

        expect(sEntry['newValue'], '***');
        expect(nEntry['newValue'], 'new-public');
      });

      test(
        'LevitStateSnapshot stores obfuscated values for sensitive variables',
        () async {
          final secret = 'ssh'.lxVar(isSensitive: true);
          secret.value = 'updated-ssh';

          // Allow events to reach transport
          await Future.delayed(const Duration(milliseconds: 10));

          final stateSnapshot = LevitStateSnapshot();
          for (final event in transport.events) {
            stateSnapshot.applyEvent(event);
          }

          final reactiveModel = stateSnapshot.variables[secret.id];
          expect(reactiveModel?.value, '***');
          expect(reactiveModel?.isSensitive, true);
        },
      );
    });
  });
}
