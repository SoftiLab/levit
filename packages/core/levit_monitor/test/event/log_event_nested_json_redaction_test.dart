import 'dart:convert';

import 'package:levit_monitor/levit_monitor.dart';
import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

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

void main() {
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
}
