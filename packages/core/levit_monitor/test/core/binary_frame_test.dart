import 'dart:convert';
import 'dart:typed_data';

import 'package:levit_monitor/spi.dart';
import 'package:test/test.dart';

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
    expect(
        decoded.map((e) => e.encode()), events.map((e) => jsonEncode(e.data)));
    expect(frame.length,
        lessThan(events.fold<int>(0, (n, e) => n + e.encode().length)));
    frame.fillRange(0, frame.length, 0);
    expect(decoded.last.data, events.last.data);
  });

  test('the first unsupported update ends the group without dropping data', () {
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
      expect(LevitBinaryFrame.decode(_pack([first, event, first])).single.data,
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
}
