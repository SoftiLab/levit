import 'package:levit_monitor/spi.dart';
import 'package:test/test.dart';

import '../fixtures/inspector_events.dart';

void main() {
  test('filtered timeline pages use envelope sequence and preserve batches',
      () {
    final history = [
      {'type': 'log', 'category': 'log', 'seq': 0},
      pendingFactory,
      quantityBatch,
      {'type': 'state_change', 'category': 'state', 'seq': 3, 'reactiveId': 42},
      {'type': 'scope_dispose', 'category': 'di', 'seq': 4, 'scopeId': 7},
    ].map(LevitEventEnvelope.new).toList();
    Map<String, dynamic> page(
            {int? since,
            int? scope,
            int? reactive,
            String? type,
            String? category,
            int limit = 1}) =>
        LevitStateSnapshot.timelinePage(history,
            limit: limit,
            sinceSeq: since,
            scopeId: scope,
            reactiveId: reactive,
            category: category,
            type: type);

    expect(() => page(limit: 0), throwsRangeError);
    expect(page()['events'], [history.last.data]);
    expect(page()['truncated'], isTrue);
    expect(page(since: -1)['events'], [history.first.data]);
    final first = page(since: 0, reactive: 42, category: 'state');
    expect(first['events'], [quantityBatch]);
    expect(first['hasMore'], isTrue);
    expect(first['nextSinceSeq'], 2);
    expect(first['totalMatched'], 2);
    final second = page(since: first['nextSinceSeq'], reactive: 42);
    expect(second['events'], [history[3].data]);
    expect(second['hasMore'], isFalse);
    expect(page(since: 3, reactive: 42)['nextSinceSeq'], 3);
    expect(page(scope: 7, limit: 5)['events'],
        [pendingFactory, history.last.data]);
    expect(page(scope: 9)['events'], isEmpty);
    expect(page(type: 'batch', reactive: 43)['events'], [quantityBatch]);
    expect(page(type: 'batch', reactive: 44)['events'], isEmpty);
  });

  test('diagnostics sample the newest ten errors in sequence order', () {
    final finding = LevitSnapshotDiagnostics.analyze(
      LevitStateSnapshot(),
      recentErrors: [
        for (var seq = 1; seq <= 12; seq++) {'seq': seq}
      ],
    ).single;
    expect(finding.details['recent'], [
      for (var seq = 3; seq <= 12; seq++) {'seq': seq}
    ]);
  });

  test('scope and registration counts survive a snapshot round trip', () {
    final snapshot = LevitStateSnapshot()
      ..applyEnvelope(LevitEventEnvelope(pendingFactory));
    final scope = snapshot.scopes[7] ?? fail('Missing editor scope');
    scope.progress['pendingInitializations'] = 2;
    scope.progress['isClosing'] = true;
    final restored = LevitStateSnapshot()
      ..applyEnvelope(LevitEventEnvelope({
        'type': 'snapshot',
        'state': snapshot.toJson(),
      }));
    for (final source in [snapshot, restored]) {
      final findings = LevitSnapshotDiagnostics.analyze(source);
      expect(findings.map((f) => f.code),
          ['closing_scopes', 'pending_initializations']);
      for (final finding in findings) {
        expect(finding.details['scopes'].single['pendingInitializations'], 3);
      }
      expect(
          findings.last.details['scopes'].single['registrations'].single['key'],
          'Editor#default');
    }
  });
}
