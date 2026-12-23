import 'package:levit_monitor/spi.dart';
import 'package:test/test.dart';

void main() {
  test('restarting ends watches, keeps their hits and accepts new sequences',
      () {
    final snapshot = LevitStateSnapshot();
    final watches = LevitWatchList('s');
    void change(int seq, int value) {
      final event = LevitEventEnvelope({
        'sessionId': 's',
        'seq': seq,
        'type': 'state_change',
        'reactiveId': '1',
        'name': 'count',
        'newValue': '$value',
        'typedValue': value,
      });
      snapshot.applyEnvelope(event);
      watches.observe(event);
    }

    change(100, 0);
    final before = watches.create(snapshot, 1, '==', 7);
    change(101, 7);

    watches.restart();
    snapshot.lastSeq = 0;
    final after = watches.create(snapshot, 1, '==', 7);
    change(1, 7);

    expect(before.toJson(), containsPair('ended', true));
    expect(before.toJson(), containsPair('hitCount', 1));
    final hit = (after.toJson(includeHits: true)['hits'] as List).single as Map;
    expect(hit['change']['seq'], 1);
    expect(hit['context'], isEmpty);
  });
}
