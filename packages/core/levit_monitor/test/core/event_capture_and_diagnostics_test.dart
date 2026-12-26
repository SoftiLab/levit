import 'dart:convert';

import 'package:levit_dart_core/levit_dart_core.dart';
import 'package:levit_monitor/levit_monitor.dart';
import 'package:levit_monitor/spi.dart';
import 'package:test/test.dart';

class _WireTimestamp extends LevitLogEvent {
  _WireTimestamp() : super(sessionId: 'custom', level: LevitLogLevel.info);
  @override
  Map<String, dynamic> toJson() => super.toJson()
    ..['timestamp'] = '2026-01-02T03:04:05.123456Z'
    ..['category'] = 'overridden';
}

class _CustomChange extends LevitReactiveChangeEvent {
  _CustomChange({required super.reactive, required super.change})
      : super(sessionId: 'custom');
  @override
  Map<String, dynamic> toJson() => super.toJson()
    ..['timestamp'] = '2026-01-02T03:04:05.123456Z'
    ..['extra'] = 'preserved';
}

void main() {
  group('event capture hot path', () {
    test('scalar capture preserves wire data, redaction and custom events', () {
      for (final sensitive in [false, true]) {
        final source = 'secret'.lx..isSensitive = sensitive;
        for (final stack in [null, StackTrace.fromString('private stack')]) {
          final change = LevitReactiveChange<String?>(
            timestamp: DateTime.now(),
            valueType: String,
            oldValue: null,
            newValue: 'secret "quoted"',
          );
          final event = LevitReactiveChangeEvent(
            sessionId: 'session',
            reactive: source,
            change: change,
            stackTrace: stack,
          );
          final captured = event.freeze();
          final expected = event.toJson()..['category'] = 'state';
          expect(captured.toJson(), expected);
          expect(jsonDecode(captured.envelope.encode()), expected);
          expect(captured.toJson().length, expected.length);
          expect(captured.toJson().keys.toSet(), expected.keys.toSet());
          expect(captured.toJson().containsKey('oldValue'), isTrue);
          expect(captured.toJson().containsKey('stackTrace'), stack != null);
          expect(captured.toJson()['unknown'], isNull);
          expect(captured.toJson().containsKey('unknown'), isFalse);
          expect(
            () => captured.toJson()['newValue'] = 'changed',
            throwsUnsupportedError,
          );
          if (sensitive) {
            expect(captured.envelope.encode(), isNot(contains('secret')));
            expect(
                captured.envelope.encode(), isNot(contains('private stack')));
          }
          final custom =
              _CustomChange(reactive: source, change: change).freeze();
          expect(custom.toJson()['extra'], 'preserved');
          expect(custom.timestamp, DateTime.utc(2026, 1, 2, 3, 4, 5, 123, 456));
        }
        source.dispose();
      }
    });

    test('long scalar changes keep the typed string and bound its preview', () {
      final value = 'x' * 2000;
      final event = LevitEventEnvelope.stateChange(
          sessionId: 'test',
          seq: 1,
          timestamp: '2026-01-01',
          reactiveId: '1',
          name: 'message',
          ownerId: null,
          isSensitive: false,
          oldValue: null,
          newValue: value,
          valueType: 'String',
          typedValue: value);
      expect(event.data['typedValue'], value);
      expect(event.data['structuredValue'], {
        'value':
            '${'x' * LevitEventEnvelope.maxPreviewStringLength}<truncated>',
        'truncated': true,
      });
    });

    test('scope and dependency capture preserve wire order and nullable fields',
        () {
      final info = LevitDependency<int>(instance: 42);
      for (final event in <LevitMonitorEvent>[
        LevitScopeCreateEvent(
            sessionId: 's', scopeId: 1, scopeName: 'app', parentScopeId: null),
        LevitDependencyInstanceCreateEvent(
            sessionId: 's',
            scopeId: 1,
            scopeName: 'app',
            key: 'int',
            info: info),
        LevitDependencyRegisterEvent(
            sessionId: 's',
            scopeId: 1,
            scopeName: 'app',
            key: 'int',
            info: info,
            source: 'put'),
        LevitDependencyInstanceReadyEvent(
            sessionId: 's',
            scopeId: 1,
            scopeName: 'app',
            key: 'int',
            info: info,
            instance: 42),
        LevitDependencyResolveEvent(
            sessionId: 's',
            scopeId: 1,
            scopeName: 'app',
            key: 'int',
            info: info,
            source: 'find'),
        LevitDependencyDeleteEvent(
            sessionId: 's',
            scopeId: 1,
            scopeName: 'app',
            key: 'int',
            info: info,
            source: 'dispose'),
        LevitScopeDisposeEvent(sessionId: 's', scopeId: 1, scopeName: 'app'),
      ]) {
        final expected = event.toJson()..['category'] = 'di';
        final frozen = event.freeze();
        final data = frozen.toJson();
        expect(frozen.encode(), jsonEncode(expected));
        expect(data.keys, orderedEquals(expected.keys));
        expect(data.length, expected.length);
        for (final key in expected.keys) {
          expect(data.containsKey(key), isTrue);
          expect(data[key], expected[key]);
        }
        expect(data.containsKey('missing'), isFalse);
        expect(data['missing'], isNull);
        expect(() => data['key'] = 'changed', throwsUnsupportedError);
      }
    });

    test(
        'custom DI capture preserves edits, live keys and detached nested data',
        () {
      final nested = <int>[1];
      final custom = LevitEventEnvelope.capture((fields) {
        fields['seq'] = 1;
        fields['timestamp'] = 'start';
        fields['sessionId'] = 's';
        fields['type'] = 'scope_progress';
        fields['version'] = 1;
        fields['type'] = 'custom';
        fields['values'] = nested;
        nested.add(2);
        return fields;
      }, category: 'di');
      expect(custom.type, 'custom');
      expect(custom.data['version'], 1);
      expect(custom.data['values'], [1]);
      expect(
          () => (custom.data['values'] as List).add(3), throwsUnsupportedError);
      final edited = LevitEventEnvelope.capture((fields) {
        fields['seq'] = 1;
        final keys = fields.keys;
        expect(fields.remove('seq'), 1);
        fields['category'] = 'override';
        expect(keys, ['category']);
        return fields;
      }, category: 'di');
      expect(edited.data, {'category': 'override'});
    });

    test('capture builder seals retained fields and freezes at assignment', () {
      late Map<String, dynamic> retained;
      final nested = <int>[1];
      final envelope = LevitEventEnvelope.capture((fields) {
        retained = fields;
        fields['discard'] = true;
        expect(fields.remove('discard'), isTrue);
        fields['temporary'] = 1;
        fields.clear();
        fields['nested'] = nested;
        nested.add(2);
        return fields;
      }, category: 'custom');
      expect(envelope.data['nested'], [1]);
      expect(envelope.data.keys, containsAll(['nested', 'category']));
      expect(envelope.data.length, 2);
      expect(() => retained['late'] = 1, throwsUnsupportedError);
      expect(() => retained.remove('nested'), throwsUnsupportedError);
      expect(retained.clear, throwsUnsupportedError);
      expect(() => (retained['nested'] as List).add(3), throwsUnsupportedError);
      final copied = LevitEventEnvelope.capture((fields) {
        fields['abandoned'] = false;
        return {'category': 'explicit', 'data': nested};
      }, category: 'custom');
      nested.add(3);
      expect(copied.category, 'explicit');
      expect(copied.data['data'], [1, 2]);
      expect(
        () => LevitEventEnvelope.capture((fields) {
          retained = fields;
          throw StateError('builder failed');
        }),
        throwsStateError,
      );
      expect(() => retained['late'] = true, throwsUnsupportedError);
    });

    test('captured timestamps retain precision and custom serialization', () {
      final ordinary = LevitLogEvent(
        sessionId: 'ordinary',
        level: LevitLogLevel.info,
      );
      final frozen = ordinary.freeze();
      expect(frozen.timestamp, same(ordinary.timestamp));
      expect(
        frozen.envelope.data['timestamp'],
        ordinary.timestamp.toIso8601String(),
      );
      expect(frozen.freeze(), same(frozen));
      final overridden = _WireTimestamp().freeze();
      expect(overridden.timestamp, DateTime.utc(2026, 1, 2, 3, 4, 5, 123, 456));
      expect(overridden.envelope.category, 'overridden');
    });

    test(
      'default envelope categories preserve explicit fields and detached data',
      () {
        final input = <String, dynamic>{
          'values': <int>[1],
        };
        final captured = LevitEventEnvelope(input, category: 'state');
        expect(captured.category, 'state');
        expect(input.containsKey('category'), isFalse);
        (input['values'] as List).add(2);
        expect(captured.data['values'], [1]);
        expect(() => captured.data.clear(), throwsUnsupportedError);
        expect(
          LevitEventEnvelope({'category': 'custom'}, category: 'state')
              .category,
          'custom',
        );
      },
    );
  });

  group('snapshot diagnostics', () {
    group('LevitSnapshotDiagnostics', () {
      test('detects all six runtime anomaly categories from snapshot state',
          () {
        final snapshot = LevitStateSnapshot(maxEvents: 1, maxVariables: 2);

        snapshot.applyEnvelope(
          LevitEventEnvelope({
            'sessionId': 's1',
            'seq': 1,
            'timestamp': '2026-11-26T00:00:00Z',
            'type': 'scope_progress',
            'category': 'di',
            'version': 1,
            'scope': [1, 'session', 1, 2, [], [], []],
          }),
        );
        snapshot.applyEnvelope(
          LevitEventEnvelope({
            'sessionId': 's1',
            'seq': 2,
            'timestamp': '2026-11-26T00:00:01Z',
            'type': 'state_init',
            'category': 'state',
            'reactiveId': '10',
            'name': 'orphan',
            'ownerId': null,
            'isSensitive': false,
            'initialValue': '0',
            'valueType': 'int',
          }),
        );
        snapshot.variables[10]!.listenerCount = 60;

        // Force variable and history eviction.
        for (final id in ['11', '12']) {
          snapshot.applyEnvelope(
            LevitEventEnvelope({
              'sessionId': 's1',
              'seq': int.parse(id),
              'timestamp': '2026-11-26T00:00:02Z',
              'type': 'state_init',
              'category': 'state',
              'reactiveId': id,
              'name': 'v$id',
              'ownerId': '1:ctrl',
              'isSensitive': false,
              'initialValue': '1',
              'valueType': 'int',
            }),
          );
        }

        final errorEnvelope = LevitEventEnvelope({
          'sessionId': 's1',
          'seq': 20,
          'timestamp': '2026-11-26T00:00:03Z',
          'type': 'reactive_error',
          'category': 'error',
          'reactiveId': '12',
          'name': 'v12',
          'ownerId': '1:ctrl',
          'error': 'boom',
        });
        final summary = LevitSnapshotDiagnostics.extractErrorSummary(
          errorEnvelope,
        );
        expect(summary, isNotNull);
        expect(summary!['error'], 'boom');

        // Re-add orphan with high listener count after eviction.
        snapshot.variables[10] = LevitReactiveModel(id: 10, name: 'orphan')
          ..listenerCount = 60;

        final findings = LevitSnapshotDiagnostics.analyze(
          snapshot,
          recentErrors: [summary],
        );
        final codes = findings.map((f) => f.code).toSet();
        expect(
          codes,
          containsAll([
            'unowned_reactives',
            'closing_scopes',
            'pending_initializations',
            'high_listener_count',
            'recent_errors',
            'dropped_telemetry',
          ]),
        );
      });

      test('extractErrorSummary handles error logs and ignores info logs', () {
        final errorLog = LevitEventEnvelope({
          'sessionId': 's1',
          'seq': 1,
          'timestamp': '2026-11-26T00:00:00Z',
          'type': 'log',
          'category': 'log',
          'level': 'fatal',
          'data': 'crash',
          'error': 'StateError',
        });
        final infoLog = LevitEventEnvelope({
          'sessionId': 's1',
          'seq': 2,
          'timestamp': '2026-11-26T00:00:01Z',
          'type': 'log',
          'category': 'log',
          'level': 'info',
          'data': 'ok',
        });

        expect(
          LevitSnapshotDiagnostics.extractErrorSummary(errorLog)?['level'],
          'fatal',
        );
        expect(LevitSnapshotDiagnostics.extractErrorSummary(infoLog), isNull);
      });
    });
  });
}
