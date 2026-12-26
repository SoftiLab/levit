import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:levit_dart_core/levit_dart_core.dart';
import 'package:levit_monitor/levit_monitor_io.dart';
import 'package:levit_monitor/spi.dart';
import 'package:test/test.dart';

class _Unprintable {
  @override
  String toString() => throw UnimplementedError('Cannot print me');
}

class _JsonValue {
  final Object? value;
  int calls = 0;
  _JsonValue(this.value);
  Object? toJson() {
    calls++;
    return value;
  }
}

LevitEventEnvelope _change(
  Object? value, {
  bool sensitive = false,
  String? stack,
}) =>
    LevitEventEnvelope.stateChange(
      seq: 42,
      timestamp: '2026-01-02T03:04:05.123456Z',
      sessionId: 'session',
      reactiveId: '123',
      name: 'name"\n',
      ownerId: null,
      isSensitive: sensitive,
      oldValue: null,
      newValue: sensitive ? '***' : value?.toString(),
      valueType: 'Object?',
      typedValue: value,
      stackTrace: stack,
    );

LevitEventEnvelope _update(
  Object? value, {
  int seq = 1,
  String session = 'session',
  String? name,
  bool sensitive = false,
  String? stack,
  String? display,
}) =>
    LevitEventEnvelope.stateChange(
      sessionId: session,
      seq: seq,
      timestamp: '2026-01-02T03:04:05.123456Z',
      reactiveId: '42',
      name: name,
      ownerId: 'owner',
      isSensitive: sensitive,
      oldValue: null,
      newValue: sensitive ? '***' : display ?? value?.toString(),
      typedValue: value,
      valueType: 'Object?',
      stackTrace: stack,
    );

Uint8List _pack(List<LevitEventEnvelope> events) =>
    LevitBinaryFrame.encode(events, maxBytes: 65536)!.bytes;

void main() {
  group('event', () {
    group('LevitMonitorEvent Hierarchy', () {
      test('LevitReactiveChangeEvent serializes common and specific fields',
          () {
        final reactive = 0.lx.named('counter');
        final change = LevitReactiveChange<int>(
          timestamp: DateTime.now(),
          valueType: int,
          oldValue: 0,
          newValue: 1,
        );

        final event = LevitReactiveChangeEvent(
          sessionId: 'test-session',
          reactive: reactive,
          change: change,
        );

        final json = event.toJson();
        expect(json['type'], 'state_change');
        expect(json['sessionId'], 'test-session');
        expect(json['name'], 'counter');
        expect(json['oldValue'], '0');
        expect(json['newValue'], '1');
        expect(json['isBatch'], false);
      });

      test('LevitReactiveBatchEvent serializes all entries', () {
        final r1 = 0.lx.named('r1');
        final r2 = 10.lx.named('r2');

        final batchChange = LevitReactiveBatch([
          (
            r1,
            LevitReactiveChange(
              timestamp: DateTime.now(),
              valueType: int,
              oldValue: 0,
              newValue: 1,
            ),
          ),
          (
            r2,
            LevitReactiveChange(
              timestamp: DateTime.now(),
              valueType: int,
              oldValue: 10,
              newValue: 11,
            ),
          ),
        ], batchId: 123);

        final event = LevitReactiveBatchEvent(
          sessionId: 'test-session',
          change: batchChange,
        );
        final json = event.toJson();

        expect(json['type'], 'batch');
        expect(json['batchId'], 123);
        expect(json['count'], 2);
        expect(json['entries'], hasLength(2));
        expect(json['entries'][0]['name'], 'r1');
        expect(json['entries'][1]['name'], 'r2');
      });

      test('LevitDependencyRegisterEvent serializes DI metadata', () {
        final info = LevitDependency(
          builder: () => 42,
          isLazy: true,
          permanent: true,
        );

        final event = LevitDependencyRegisterEvent(
          sessionId: 'test-session',
          scopeId: 1,
          scopeName: 'root',
          key: 'int',
          info: info,
          source: 'test-code',
        );

        final json = event.toJson();
        expect(json['type'], 'di_register');
        expect(json['scopeName'], 'root');
        expect(json['isLazy'], true);
        expect(json['permanent'], true);
        expect(json['source'], 'test-code');
      });

      test('_stringify handles null and unprintable objects', () {
        final event = LevitReactiveInitEvent(
          sessionId: 's',
          reactive: _Unprintable().lx.named('bad'),
        );

        final json = event.toJson();
        expect(json['initialValue'], '<unprintable>');
      });

      test('LevitReactiveInitEvent with null value', () {
        final reactive = null.lxNullable.named('nullable');
        final event = LevitReactiveInitEvent(
          sessionId: 'test',
          reactive: reactive,
        );

        final json = event.toJson();
        expect(json['type'], 'reactive_init');
        expect(json['name'], 'nullable');
        expect(json['initialValue'], isNull);
      });

      test('LevitReactiveDisposeEvent serialization', () {
        final reactive = 0.lx.named('disposed');
        final event = LevitReactiveDisposeEvent(
          sessionId: 'test',
          reactive: reactive,
        );

        final json = event.toJson();
        expect(json['type'], 'reactive_dispose');
        expect(json['name'], 'disposed');
      });

      test('LevitReactiveGraphChangeEvent serialization', () {
        final dep1 = 0.lx.named('dep1');
        final dep2 = 1.lx.named('dep2');
        final computed = LxComputed(() => dep1.value + dep2.value).named('sum');

        final event = LevitReactiveGraphChangeEvent(
          sessionId: 'test',
          reactive: computed,
          dependencies: [dep1, dep2],
        );

        final json = event.toJson();
        expect(json['type'], 'graph_change');
        expect(json['dependencies'], hasLength(2));
        expect(json['dependencies'][0]['name'], 'dep1');
        expect(json['dependencies'][1]['name'], 'dep2');
      });

      test('LevitDependencyResolveEvent with instance serialization', () {
        final info = LevitDependency(
          instance: 'resolved_value',
          permanent: false,
        );

        final event = LevitDependencyResolveEvent(
          sessionId: 'test',
          scopeId: 1,
          scopeName: 'root',
          key: 'String_test',
          info: info,
          source: 'find',
        );

        final json = event.toJson();
        expect(json['type'], 'di_resolve');
        expect(json['instance'], '<String>');
        expect(json['instanceType'], 'String');
        expect(json['source'], 'find');
      });

      test('LevitDependencyDeleteEvent serialization', () {
        final info = LevitDependency(instance: 'deleted', permanent: false);

        final event = LevitDependencyDeleteEvent(
          sessionId: 'test',
          scopeId: 1,
          scopeName: 'root',
          key: 'String_deleted',
          info: info,
          source: 'delete',
        );

        final json = event.toJson();
        expect(json['type'], 'di_delete');
        expect(json['source'], 'delete');
      });

      test('LevitDependencyInstanceCreateEvent serialization', () {
        final info = LevitDependency(
          builder: () => 'created',
          isLazy: false,
          permanent: false,
        );

        final event = LevitDependencyInstanceCreateEvent(
          sessionId: 'test',
          scopeId: 1,
          scopeName: 'root',
          key: 'String_created',
          info: info,
        );

        final json = event.toJson();
        expect(json['type'], 'di_instance_create');
        expect(json['isLazy'], false);
      });

      test('LevitDependencyInstanceReadyEvent serialization', () {
        final info = LevitDependency(instance: 'initialized', permanent: false);

        final event = LevitDependencyInstanceReadyEvent(
          sessionId: 'test',
          scopeId: 1,
          scopeName: 'root',
          key: 'String_init',
          info: info,
          instance: 'initialized',
        );

        final json = event.toJson();
        expect(json['type'], 'di_instance_init');
        expect(json['instance'], '<String>');
        expect(json['instanceType'], 'String');
      });

      test('Event sequence numbers increment', () {
        final r1 = 0.lx;
        final event1 = LevitReactiveInitEvent(sessionId: 'test', reactive: r1);
        final event2 = LevitReactiveInitEvent(sessionId: 'test', reactive: r1);

        expect(event2.seq, greaterThan(event1.seq));
      });

      test('Event includes timestamp', () {
        final reactive = 0.lx;
        final event = LevitReactiveInitEvent(
          sessionId: 'test',
          reactive: reactive,
        );
        final json = event.toJson();

        expect(json['timestamp'], isA<String>());
        expect(DateTime.parse(json['timestamp']), isA<DateTime>());
      });
    });
  });

  group('envelope copy contract', () {
    test(
      'envelopes detach and freeze nested JSON without changing wire data',
      () {
        final shared = <Object?>[null, true, 7, 1.5, 'text'];
        final input = <String, dynamic>{
          'sessionId': 'session',
          'seq': 1,
          'type': 'custom',
          'category': 'custom',
          'nested': <String, dynamic>{'first': shared, 'second': shared},
        };
        final expected = jsonEncode(input);
        final envelope = LevitEventEnvelope(input);
        shared.add('later');
        input['seq'] = 2;
        expect(envelope.encode(), expected);
        expect(envelope.sessionId, 'session');
        expect(envelope.seq, 1);
        expect(envelope.type, 'custom');
        expect(envelope.category, 'custom');
        expect(() => envelope.data['seq'] = 3, throwsUnsupportedError);
        final nested = envelope.data['nested'] as Map;
        expect(() => nested['first'] = null, throwsUnsupportedError);
        expect(
          () => (nested['first'] as List).add('mutation'),
          throwsUnsupportedError,
        );
      },
    );

    test('custom JSON conversion and dynamically typed maps stay compatible',
        () {
      final items = <Object?>[3];
      final custom = _JsonValue(<String, dynamic>{'items': items});
      final envelope = LevitEventEnvelope({
        'custom': custom,
        'dynamicMap': <dynamic, dynamic>{'key': false},
      });
      expect(custom.calls, 1);
      items.add(4);
      expect(jsonDecode(envelope.encode()), {
        'custom': {
          'items': [3],
        },
        'dynamicMap': {'key': false},
      });
    });

    test(
      'cycles fail at capture while repeated noncyclic containers are valid',
      () {
        final list = <Object?>[];
        list.add(list);
        final map = <String, dynamic>{};
        map['self'] = map;
        for (final value in [list, map]) {
          expect(
            () => LevitEventEnvelope({'value': value}),
            throwsA(isA<JsonCyclicError>()),
          );
        }
        final shared = <Object?>[];
        expect(LevitEventEnvelope({'a': shared, 'b': shared}).data, {
          'a': [],
          'b': [],
        });
      },
    );

    test('unsupported objects, keys and nonfinite numbers fail at capture', () {
      for (final value in [
        Object(),
        double.nan,
        double.infinity,
        <int, String>{1: 'x'},
      ]) {
        expect(
          () => LevitEventEnvelope({'value': value}),
          throwsA(isA<JsonUnsupportedObjectError>()),
        );
      }
    });
  });

  group('scalar json encoding', () {
    test('scalar layouts produce the same bytes as the JSON encoder', () {
      for (final value in [
        null,
        false,
        true,
        -3,
        -0.0,
        1.25e-12,
        1.0e40,
        'plain',
        'Montréal',
        '🚀',
        'a"b\\c',
        // Unpaired high and low surrogates must match the SDK's escaping.
        String.fromCharCode(0xd800),
        String.fromCharCode(0xdfff),
        String.fromCharCodes(List.generate(32, (index) => index)),
        'x' * 1023 + '🚀',
      ]) {
        for (final stack in [null, 'a\nb']) {
          for (final sensitive in [true, false]) {
            final event = _change(value, sensitive: sensitive, stack: stack);
            expect(event.encode(), jsonEncode(event.data));
          }
        }
      }
    });

    test('file limits count the exact UTF-8 bytes including each newline',
        () async {
      final dir = await Directory.systemTemp.createTemp('levit_scalar_json');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/events.ndjson');
      final expected = _change('🚀');
      final bytes = utf8.encode('${jsonEncode(expected.data)}\n');
      final sink = LevitFileTransport(file.path, maxBytes: bytes.length);
      try {
        sink.send(LevitFrozenMonitorEvent(_change('🚀🚀')));
        sink.send(LevitFrozenMonitorEvent(expected));
        sink.send(LevitFrozenMonitorEvent(_change('')));
      } finally {
        await sink.close();
      }
      expect(sink.droppedEvents, 2);
      expect(await file.readAsBytes(), bytes);
    });
  });

  group('binary frame', () {
    test('compact frames round trip the complete scalar envelope in order', () {
      final events = [
        for (final value in [
          null,
          true,
          false,
          -2147483648,
          2147483647,
          1.25,
          -0.0,
          '',
          'hello"\n'
        ])
          _update(value, seq: 0xffffffff, name: 'field'),
      ];
      final frame = _pack(events);
      final decoded = LevitBinaryFrame.decode(frame);
      expect(decoded.map((e) => e.encode()),
          events.map((e) => jsonEncode(e.data)));
      expect(frame.length,
          lessThan(events.fold<int>(0, (n, e) => n + e.encode().length)));
      frame.fillRange(0, frame.length, 0);
      expect(decoded.last.data, events.last.data);
    });

    test('the first unsupported update ends the group without dropping data',
        () {
      final first = _update(1);
      for (final event in [
        _update(2, sensitive: true),
        _update(2, stack: 'stack'),
        _update('x' * 1200),
        _update(2, session: ''),
        _update('été'),
        _update('text', display: 'different'),
        _update(2147483648),
        _update(-2147483649),
        _update(2, seq: -1),
        _update(2, seq: 0x100000000),
        _update(2, name: 'x' * 256),
        LevitEventEnvelope({...first.data, 'extra': 2}),
      ]) {
        expect(LevitBinaryFrame.encode([event], maxBytes: 1024), isNull);
        expect(
            LevitBinaryFrame.decode(_pack([first, event, first])).single.data,
            first.data);
      }
      expect(
          LevitBinaryFrame.decode(_pack([first, _update(2, session: 'other')])),
          hasLength(1));
    });

    test('frames respect record count and exact byte boundaries', () {
      final event = _update(12.5);
      final many = List.filled(100, event);
      expect(LevitBinaryFrame.decode(_pack(many)), hasLength(64));
      final length = _pack([event]).length;
      for (var limit = 0; limit < length; limit++) {
        expect(LevitBinaryFrame.encode(many, maxBytes: limit), isNull);
      }
      expect(LevitBinaryFrame.encode(many, maxBytes: length)!.count, 1);
    });

    test('encoding stops reading at the group limit or first JSON event', () {
      Iterable<LevitEventEnvelope> source(LevitEventEnvelope first) sync* {
        yield first;
        fail('Read past the frame boundary');
      }

      final group = LevitBinaryFrame.encode(
        source(_update(1, seq: 42)),
        maxBytes: 1024,
        maxCount: 1,
      );
      expect(group?.lastSeq, 42);
      expect(
        LevitBinaryFrame.encode(source(_update('été')), maxBytes: 1024),
        isNull,
      );
    });

    test('invalid frames are rejected before exposing any records', () {
      final one = _pack([_update(1.25)]);
      final two = _pack([_update(1.25), _update(2)]);
      void reject(Uint8List bytes) {
        expect(() => LevitBinaryFrame.decode(bytes), throwsFormatException);
      }

      for (var n = 0; n < two.length; n++) {
        reject(Uint8List.sublistView(two, 0, n));
      }
      reject(Uint8List.fromList([...one, 0]));
      reject(Uint8List.fromList(one)..[0] = 2);
      reject(Uint8List.fromList(one)..[1] = 0);
      reject(Uint8List.fromList(one)..[1] = 65);
      reject(Uint8List.fromList(one)..[6] = 99);
      reject(Uint8List.fromList(one)..[16] = 128);
      final invalidDouble = Uint8List.fromList(one);
      ByteData.sublistView(invalidDouble).setFloat64(7, double.nan);
      reject(invalidDouble);
      final other = _pack([_update(2, session: 'other')]);
      reject(Uint8List.fromList([...one, ...other.skip(2)])..[1] = 2);
    });
  });
}
