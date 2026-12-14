import 'package:levit_monitor/levit_monitor.dart';
import 'package:levit_monitor/spi.dart';
import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

class _CountedValue {
  int reads = 0;

  @override
  String toString() => 'read ${++reads}';
}

void main() {
  group('Nested collection redaction in monitor events', () {
    test('display and structured fields share a single collection preview',
        () async {
      final item = _CountedValue();
      final value = [item];
      final source = LxVar(value);
      addTearDown(source.close);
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
        final fields = event == batch ? (data['entries'] as List).single : data;
        expect(fields[event == init ? 'initialValue' : 'newValue'], '[read 1]');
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

        await rx.close();
        await secret.close();
        await secretKey.close();
      },
    );
  });
}
