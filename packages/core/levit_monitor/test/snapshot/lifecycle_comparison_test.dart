import 'dart:convert';

import 'package:levit_monitor/spi.dart';
import 'package:test/test.dart';

import '../fixtures/inspector_events.dart';

void main() {
  late LevitStateSnapshot snapshot;
  void apply(Map<String, dynamic> data) =>
      snapshot.applyEnvelope(LevitEventEnvelope(data));
  LevitSnapshotBaseline capture() =>
      LevitSnapshotBaseline.capture('field', snapshot);

  setUp(() {
    snapshot = LevitStateSnapshot(maxEvents: 1);
    apply(pendingFactory);
    apply(quantityBatch);
  });

  test(
      'comparison freezes metadata, separates registration progress and ignores history eviction',
      () {
    final baseline = capture();
    final same = baseline.compare('field', snapshot);
    expect(same.findings, isEmpty);
    expect(same.changes, isEmpty);
    editorGrowth.forEach(apply);
    final report = baseline.compare('field', snapshot);
    expect(report.baselineSeq, 2);
    expect(report.lastSeq, 4);
    expect(report.totals['listeners'], {'before': 0, 'after': 1, 'delta': 1});
    expect(report.totals['factoryInstances']?['delta'], 2);
    expect(report.totals['pendingInitializations']?['after'], 1);
    expect(
        report.findings.map((f) => f.code),
        unorderedEquals(
            ['listener_growth', 'factory_growth', 'persistent_pending']));
    expect(
        report.changes['registrations']?['changed']['sample'].single['after']
            ['key'],
        'Editor#default');
    final row = report.changes['reactives']?['changed']['sample'].single;
    expect(row['before']['listenerCount'], 0);
    expect(row['after']['id'], 42);
    expect(() => row['before']['listenerCount'] = 4, throwsUnsupportedError);
    apply({'seq': 5, 'type': 'scope_dispose', 'scopeId': 7});
    final after = baseline.compare('field', snapshot);
    expect(after.findings, isEmpty);
    expect(after.changes['reactives']?['removed']['count'], 2);
    expect(after.totals['scopes']?['delta'], -1);
    expect(report.toJson()['lastSeq'], 4);
    expect(baseline.counts['reactives'], 2);
  });

  test(
      'equal counts distinguish replacements and bounded samples omit values and previews',
      () {
    snapshot.variables.clear();
    for (final id in [12, 2, 1]) {
      apply({
        'seq': 3,
        'type': 'reactive_init',
        'reactiveId': id,
        'name': 'same',
        'initialValue': 'secret',
        'structuredValue': {'value': 'secret'}
      });
    }
    final baseline = capture();
    snapshot.variables.clear();
    for (final id in [4, 5, 6]) {
      apply({'seq': 4, 'type': 'listener_add', 'reactiveId': id});
    }
    snapshot.variables[5]?.cleanupOwnerId = '7:Editor';
    snapshot.variables[6]?.ownerId = '7:Editor';
    final report = baseline.compare('field', snapshot, limit: 2);
    final delta =
        report.changes['reactives'] ?? fail('Missing reactive changes');
    expect(report.totals['reactives']?['delta'], 0);
    expect(delta['added']['count'], 3);
    expect(delta['removed']['sample'].map((r) => r['id']), [1, 2]);
    expect(
        report.findings
            .singleWhere((f) => f.code == 'new_unowned_listeners')
            .details['count'],
        1);
    expect(jsonEncode(report.toJson()), isNot(contains('secret')));
  });

  test(
      'listeners after cleanup registration loss are distinct from relabeling or transfer',
      () {
    snapshot = LevitStateSnapshot();
    apply({
      'type': 'listener_add',
      'seq': 1,
      'reactiveId': 42,
      'ownerId': '7:Editor',
      'cleanupOwnerId': '7:Editor'
    });
    final baseline = capture();
    void update(int seq, String? cleanup) {
      apply({
        'type': 'reactive_metadata',
        'seq': seq,
        'reactiveId': 42,
        'ownerId': 'other',
        'cleanupOwnerId': cleanup
      });
    }

    update(2, '7:Editor');
    expect(baseline.compare('field', snapshot).findings, isEmpty);
    update(3, '8:Editor');
    expect(baseline.compare('field', snapshot).findings, isEmpty);
    update(4, null);
    final lead = baseline.compare('field', snapshot).findings.single;
    expect(lead.code, 'cleanup_registration_lost');
    expect(lead.details['sample'].single['previousCleanupOwnerId'], '7:Editor');
    apply({'type': 'listener_remove', 'seq': 5, 'reactiveId': 42});
    expect(baseline.compare('field', snapshot).findings, isEmpty);
  });

  test('an isolate without a start sequence cannot establish persistence', () {
    snapshot.supportsIsolateActivity = true;
    snapshot.activeIsolates['run'] = LevitEventEnvelope({'type': 'custom'});
    final baseline = capture();
    snapshot.lastSeq++;
    final comparison = baseline.compare('field', snapshot);
    expect(comparison.findings.map((f) => f.code),
        isNot(contains('persistent_isolates')));
    expect(comparison.notes.join(' '), contains('start sequence'));
  });

  test('closing, pending, and confirmed workers require distinct observations',
      () {
    final progress = snapshot.scopes[7]?.progress ?? fail('No scope');
    progress['isClosing'] = true;
    progress['pendingInitializations'] = 1;
    final unknown = capture();
    snapshot.supportsIsolateActivity = true;
    snapshot.activeIsolates['run'] = LevitEventEnvelope({
      'seq': 3,
      'attributes': {'argument': 'secret'}
    });
    snapshot.lastSeq = 3;
    expect(unknown.compare('field', snapshot).totals,
        isNot(contains('activeIsolates')));
    final baseline = capture();
    snapshot.lastSeq++;
    final report = baseline.compare('field', snapshot);
    expect(report.findings.map((f) => f.code),
        containsAll(['persistent_closing_scopes', 'persistent_isolates']));
    expect(
        report.findings
            .firstWhere((f) => f.code == 'persistent_pending')
            .details['count'],
        2);
    expect(jsonEncode(report.toJson()), isNot(contains('secret')));
    snapshot.activeIsolates['run'] = LevitEventEnvelope({'seq': 4});
    expect(baseline.compare('field', snapshot).findings.map((f) => f.code),
        isNot(contains('persistent_isolates')));
  });

  test(
      'registration state, loss of observations and legacy progress remain distinct',
      () {
    apply({...failedEditor, 'type': 'di_register'});
    final baseline = capture();
    apply({
      ...failedEditor,
      'seq': 4,
      'type': 'di_instance_init',
      'instance': 'secret'
    });
    snapshot.droppedVariables++;
    snapshot.scopes[7]?.progress = {};
    final report = baseline.compare('field', snapshot);
    expect(report.changes['dependencies']?['changed']['count'], 1);
    expect(jsonEncode(report.toJson()), isNot(contains('secret')));
    expect(report.notes.join(' '), contains('evicted'));
    expect(report.notes.join(' '), contains('progress'));
    expect(report.findings, isEmpty);
  });

  test(
      'cross-session comparisons, cursor regression and invalid sample bounds fail',
      () {
    final baseline = capture();
    expect(() => baseline.compare('other', snapshot), throwsStateError);
    for (final limit in [0, 51]) {
      expect(() => baseline.compare('field', snapshot, limit: limit),
          throwsRangeError);
    }
    snapshot.lastSeq = 0;
    expect(() => baseline.compare('field', snapshot), throwsStateError);
  });

  test('aliases do not double count instances and capacity is disclosed', () {
    snapshot = LevitStateSnapshot(maxScopes: 1, maxDependencies: 1);
    apply(pendingFactory);
    final scope = snapshot.scopes[7] ?? fail('No editor');
    (scope.progress['registrations'] as List).insert(0, <String, dynamic>{
      'key': 'Bridge',
      'aliasOf': 'Editor#default',
      'isFactory': true,
      'ownedInstances': 10,
    });
    final baseline = capture();
    expect(baseline.counts['factoryInstances'], 0);
    expect(baseline.counts['registrations'], 1);
    final notes = baseline.compare('field', snapshot).notes.join(' ');
    expect(notes, contains('limit'));
    expect(notes, contains('capacity'));
  });

  test('a fully retired route and value-only writes leave no lifecycle change',
      () {
    snapshot = LevitStateSnapshot();
    apply({'type': 'reactive_init', 'reactiveId': 91, 'seq': 0});
    final baseline = capture();
    apply(pendingFactory);
    apply(quantityBatch);
    apply({'type': 'scope_dispose', 'scopeId': 7, 'seq': 3});
    apply({
      'type': 'state_change',
      'reactiveId': 91,
      'newValue': 'private',
      'seq': 4
    });
    final result = baseline.compare('field', snapshot);
    expect(result.changes, isEmpty);
    expect(result.findings, isEmpty);
    expect(jsonEncode(result.toJson()), isNot(contains('private')));
  });
}
