import 'dart:async';

import 'package:levit_monitor/levit_monitor.dart';
import 'package:levit_monitor/spi.dart';
import 'package:levit_monitor/src/iso_timestamp.dart';
import 'package:test/test.dart';

class _CaptureTransport extends LevitTransport {
  final events = <LevitMonitorEvent>[];

  @override
  Stream<void> get onConnect => const Stream<void>.empty();

  @override
  void send(LevitMonitorEvent event) => events.add(event);

  @override
  Future<void> close() async {}
}

class _Unprintable {
  @override
  String toString() => throw StateError('no string');
}

class Unprintable {
  @override
  String toString() => throw Exception('Cannot stringify');
}

class _TestSerializable {
  final String key;
  final int value;

  _TestSerializable(this.key, this.value);

  Map<String, dynamic> toJson() => {'key': key, 'value': value};
}

class _CustomObjectWithoutToJson {
  @override
  String toString() => 'custom-toString-value';
}

class _CustomObjectThatThrowsOnToJson {
  Map<String, dynamic> toJson() {
    throw Exception('Error encoding');
  }

  @override
  String toString() => 'throw-toString-value';
}

class _CustomObjectToJsonReturnsNested {
  // Returns a map but also throws when encoded initially if we didn\'t handle it correctly?
  // Our goal is to hit `(data as dynamic).toJson()`.
  // Actually, jsonEncode on a custom object directly calls its `toJson()` method.
  // Wait, if jsonEncode calls toJson() and succeeds, we never hit the catch block.
  // To hit the first catch block but succeed the second try block:
  // jsonEncode MUST fail, but `(data as dynamic).toJson()` MUST NOT fail.
  // This happens when the object has `toJson` that returns an object that jsonEncode ALSO rejects.
  // Wait, if toJson returns it, why wouldn\'t jsonEncode reject the result too?
  // Because the second try block just returns the result of `toJson()`!
  // So returning an object that can\'t be encoded from `toJson()` will hit the catch block!
  dynamic toJson() {
    return {'custom': 'valid'};
  }
}

void main() {
  group('custom monitor event', () {
    tearDown(() async {
      await LevitMonitor.detach();
      LevitMonitor.setObfuscator(null);
      LevitMonitor.setFilter(null);
    });

    test('custom event preserves safe structured attributes', () {
      final timestamp = DateTime.utc(2026, 1, 2);
      final event = LevitCustomMonitorEvent(
        sessionId: 'session',
        namespace: 'levit.task',
        name: 'finished',
        level: LevitLogLevel.debug,
        attributes: {
          'category': 'sync',
          'attempt': 2,
          'at': timestamp,
          'duration': const Duration(microseconds: 42),
          'uri': Uri.parse('https://example.test'),
          'nested': {
            7: [_Unprintable(), true],
          },
        },
      );

      final json = event.toJson();
      expect(json['type'], 'custom');
      expect(json['namespace'], 'levit.task');
      expect(json['name'], 'finished');
      expect(json['level'], 'debug');
      expect(json['isSensitive'], isFalse);
      expect(json['attributes']['at'], timestamp.toIso8601String());
      expect(json['attributes']['duration'], 42);
      expect(json['attributes']['uri'], 'https://example.test');
      expect(json['attributes']['nested']['7'][0], '<unprintable>');
    });

    test('sensitive custom event redacts attributes and errors', () {
      LevitMonitor.setObfuscator((_) => '<redacted>');
      final event = LevitCustomMonitorEvent(
        sessionId: 'session',
        namespace: 'levit.task',
        name: 'failed',
        sensitive: true,
        attributes: const {'shop': 'secret'},
        error: StateError('secret error'),
        stackTrace: StackTrace.fromString('secret stack'),
      );

      final json = event.toJson();
      expect(json['attributes'], '<redacted>');
      expect(json['error'], '<redacted>');
      expect(json['stackTrace'], '<redacted>');
      expect(json.toString(), isNot(contains('secret')));
    });

    test(
      'LevitMonitor emits custom events through the existing pipeline',
      () async {
        final transport = _CaptureTransport();
        await LevitMonitor.attach(transport: transport);
        LevitMonitor.setFilter(
          (event) =>
              event.toJson()['type'] == 'custom' &&
              event.toJson()['name'] == 'started',
        );

        LevitMonitor.emitCustomEvent(namespace: 'levit.task', name: 'ignored');
        LevitMonitor.emitCustomEvent(
          namespace: 'levit.task',
          name: 'started',
          attributes: const {'category': 'sync'},
        );
        await Future<void>.delayed(Duration.zero);

        expect(transport.events, hasLength(1));
        final event = transport.events.single;
        expect(event.toJson()['attributes'], {'category': 'sync'});
      },
    );

    test('emitting while detached is a no-op', () async {
      await LevitMonitor.detach();
      expect(
        () => LevitMonitor.emitCustomEvent(
          namespace: 'levit.task',
          name: 'started',
        ),
        returnsNormally,
      );
    });

    test('custom event validates stable names', () {
      expect(
        () => LevitCustomMonitorEvent(
          sessionId: 's',
          namespace: ' ',
          name: 'event',
        ),
        throwsArgumentError,
      );
      expect(
        () =>
            LevitCustomMonitorEvent(sessionId: 's', namespace: 'app', name: ''),
        throwsArgumentError,
      );
    });
  });

  group('event stringify fallback', () {
    test('LevitMonitorEvent stringify fallback', () {
      final unprintable = Unprintable();
      final event = LevitReactiveErrorEvent(sessionId: 's', error: unprintable);
      expect(event.toJson()['error'], contains('<unprintable>'));
    });
  });

  group('event timestamp format', () {
    group('Event timestamp text', () {
      test('matches the standard ISO-8601 text for local times', () {
        final times = [
          DateTime(2026, 11, 30, 12, 34, 56),
          DateTime(2026, 11, 30, 12, 34, 56, 7),
          DateTime(2026, 11, 30, 12, 34, 56, 45, 3),
          DateTime(2026, 11, 30, 12, 34, 56, 123, 456),
          DateTime(2026, 11, 30, 12, 34, 56, 999, 999),
          DateTime(2026, 11, 30, 12, 34, 57, 0, 1),
          DateTime(2026, 3, 29, 1, 59, 59, 999, 999),
          DateTime(2026, 3, 29, 3, 0, 0, 0, 10),
          DateTime(1969, 12, 31, 23, 59, 59, 250, 125),
          DateTime(1, 1, 1, 0, 0, 0, 5),
          DateTime.now(),
        ];
        for (final time in times) {
          expect(formatIsoTimestamp(time), time.toIso8601String());
        }
      });

      test('matches the standard ISO-8601 text for UTC times', () {
        final time = DateTime.utc(2026, 11, 30, 12, 34, 56, 123, 456);
        expect(formatIsoTimestamp(time), time.toIso8601String());
      });

      test('repeated times within one second reuse the same prefix', () {
        final first = DateTime(2026, 6, 1, 8, 0, 0, 100);
        final second = DateTime(2026, 6, 1, 8, 0, 0, 900, 9);
        expect(formatIsoTimestamp(first), first.toIso8601String());
        expect(formatIsoTimestamp(second), second.toIso8601String());
        expect(formatIsoTimestamp(first), first.toIso8601String());
      });
    });
  });

  group('log event serialization', () {
    group('LevitLogEvent serialization', () {
      test('serializes primitive log data properly', () {
        final event = LevitLogEvent(
          sessionId: 'test-session',
          level: LevitLogLevel.info,
          data: 'Simple message',
        );

        final json = event.toJson();
        expect(json['type'], 'log');
        expect(json['level'], 'info');
        expect(json['data'], 'Simple message');
      });

      test('serializes Map and List data properly', () {
        final eventMap = LevitLogEvent(
          sessionId: 'test-session',
          level: LevitLogLevel.debug,
          data: {'foo': 'bar', 'count': 42},
        );
        expect(eventMap.toJson()['data'], {'foo': 'bar', 'count': 42});

        final eventList = LevitLogEvent(
          sessionId: 'test-session',
          level: LevitLogLevel.debug,
          data: [1, 2, 3],
        );
        expect(eventList.toJson()['data'], [1, 2, 3]);
      });

      test('serializes object with toJson method', () {
        final obj = _TestSerializable('my-key', 100);
        final event = LevitLogEvent(
          sessionId: 'test',
          level: LevitLogLevel.info,
          data: obj,
        );

        final jsonOutput = event.toJson();
        expect(jsonOutput['data'], {'key': 'my-key', 'value': 100});
      });

      test('falls back to stringification for non-serializable objects', () {
        final obj = Object();
        final event = LevitLogEvent(
          sessionId: 'test-session',
          level: LevitLogLevel.debug,
          data: obj,
        );

        final json = event.toJson();
        expect(json['data'], contains('Instance of'));
      });

      test('includes error and stack trace conditionally', () {
        final event1 = LevitLogEvent(
          sessionId: 'test-session',
          level: LevitLogLevel.error,
          data: 'Oops',
          error: StateError('Bad state'),
        );

        final json1 = event1.toJson();
        expect(json1.containsKey('error'), isTrue);
        expect(json1['error'], contains('Bad state'));
        expect(json1.containsKey('stackTrace'), isFalse);

        final event2 = LevitLogEvent(
          sessionId: 'test-session',
          level: LevitLogLevel.error,
          data: 'Oops',
          stackTrace: StackTrace.fromString('stack_frame_1'),
        );

        final json2 = event2.toJson();
        expect(json2.containsKey('error'), isFalse);
        expect(json2.containsKey('stackTrace'), isTrue);
        expect(json2['stackTrace'], contains('stack_frame_1'));
      });

      test('serialization handles null data', () {
        final event = LevitLogEvent(
          sessionId: 'test',
          level: LevitLogLevel.info,
          data: null,
        );
        expect(event.toJson()['data'], isNull);
      });

      test(
        'serializes custom object without toJson properly fallback to toString',
        () {
          final obj = _CustomObjectWithoutToJson();
          final event = LevitLogEvent(
            sessionId: 'test',
            level: LevitLogLevel.info,
            data: obj,
          );
          // It will fail jsonEncode(obj) because it lacks toJson.
          // Then it will fail (obj as dynamic).toJson() with NoSuchMethodError.
          // Then it falls back to toString.
          expect(event.toJson()['data'], 'custom-toString-value');
        },
      );

      test('serializes object whose toJson throws safely back to stringify',
          () {
        final obj = _CustomObjectThatThrowsOnToJson();
        final event = LevitLogEvent(
          sessionId: 'test',
          level: LevitLogLevel.info,
          data: obj,
        );
        // It will fail jsonEncode(obj) because toJson throws.
        // Then it attempts obj.toJson() directly and catches the same exception.
        // Then falls back to toString.
        expect(event.toJson()['data'], 'throw-toString-value');
      });

      test(
        'serializes object whose toJson is valid but complex to jsonEncode directly',
        () {
          final nestedObj = _CustomObjectToJsonReturnsNested();
          final event = LevitLogEvent(
            sessionId: 'test',
            level: LevitLogLevel.info,
            data: nestedObj,
          );

          final result = event.toJson()['data'];
          expect(result, {'custom': 'valid'});
        },
      );

      test('serializes error and stackTrace if present', () {
        final error = StateError('some error');
        final stackTrace = StackTrace.fromString('some stack');
        final event = LevitLogEvent(
          sessionId: 'test',
          level: LevitLogLevel.error,
          data: 'failed',
          error: error,
          stackTrace: stackTrace,
        );
        final json = event.toJson();
        expect(json['error'], contains('Bad state: some error'));
        expect(json['stackTrace'], 'some stack');
      });
    });
  });
}
