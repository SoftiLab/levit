import 'dart:convert';
import 'dart:io';

import 'package:levit_monitor/levit_monitor_io.dart';
import 'package:levit_monitor/spi.dart';
import 'package:test/test.dart';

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

void main() {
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
}
