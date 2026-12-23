import 'package:levit_mcp/levit_mcp.dart';
import 'package:levit_monitor/spi.dart';
import 'package:test/test.dart';

LevitEventEnvelope _event(int seq, Map<String, dynamic> fields) =>
    LevitEventEnvelope({
      'sessionId': 'app',
      'seq': seq,
      'timestamp': '2026-01-01T00:00:00Z',
      'category': 'state',
      ...fields,
    });

LevitEventEnvelope _snapshot(int seq) => _event(seq, {
  'type': 'snapshot',
  'state': {
    'inspectionVersion': 1,
    'lastSeq': seq,
    'variables': [
      {'id': 1, 'name': 'count', 'isSensitive': false},
    ],
  },
});

LevitEventEnvelope _change(int seq, int value) => _event(seq, {
  'type': 'state_change',
  'reactiveId': '1',
  'name': 'count',
  'isSensitive': false,
  'newValue': '$value',
  'typedValue': value,
});

void main() {
  test(
    'an app that restarts with its session ID starts from a clean slate',
    () {
      final store = LevitSessionStore();
      final session = store.applyEnvelope('app', _snapshot(1));
      final before = session.watchList.create(session.snapshot, 1, '>', 5);
      store
        ..applyEnvelope('app', _change(2, 9))
        ..applyEnvelope(
          'app',
          _event(500, {
            'type': 'reactive_error',
            'reactiveId': '1',
            'error': 'x',
          }),
        );
      expect(session.recentErrors, hasLength(1));

      store.applyEnvelope('app', _snapshot(3));

      expect(session.recentErrors, isEmpty);
      expect(before.toJson(), containsPair('ended', true));
      expect(before.toJson(), containsPair('hitCount', 1));
      final after = session.watchList.create(session.snapshot, 1, '>', 5);
      store.applyEnvelope('app', _change(4, 9));
      expect(after.toJson(includeHits: true)['hits'], hasLength(1));
      expect(before.toJson(), containsPair('hitCount', 1));
    },
  );

  test('a reconnecting app keeps its watches and errors', () {
    final store = LevitSessionStore();
    final session = store.applyEnvelope('app', _snapshot(1));
    final watch = session.watchList.create(session.snapshot, 1, '>', 5);
    store
      ..applyEnvelope(
        'app',
        _event(2, {'type': 'reactive_error', 'error': 'x'}),
      )
      ..markDisconnected('app')
      ..applyEnvelope('app', _snapshot(10))
      ..applyEnvelope('app', _change(11, 9));

    expect(session.recentErrors, hasLength(1));
    expect(watch.toJson(), containsPair('ended', false));
    expect(watch.toJson(), containsPair('hitCount', 1));
  });

  test('a full store drops the session that was inactive the longest', () {
    var minute = 0;
    final store = LevitSessionStore(
      maxSessions: 3,
      clock: () => DateTime.utc(2026, 1, 1, 0, minute++),
    );
    store
      ..openSession('oldest')
      ..openSession('idle')
      ..openSession('live')
      ..markDisconnected('idle')
      ..markDisconnected('oldest')
      ..openSession('new');

    expect(store.sessions.map((session) => session.sessionId), [
      'oldest',
      'live',
      'new',
    ]);
  });
}
