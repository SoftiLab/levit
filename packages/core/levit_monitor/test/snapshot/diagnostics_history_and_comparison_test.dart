import 'dart:convert';

import 'package:levit_monitor/spi.dart';
import 'package:test/test.dart';

import '../fixtures/inspector_events.dart';

void main() {
  group('diagnostics finding serialization', () {
    group('LevitDiagnosticFinding serialization', () {
      test('serializes code, severity, message, and optional details', () {
        const bare = LevitDiagnosticFinding(
          code: 'unowned_reactives',
          severity: LevitDiagnosticSeverity.warning,
          message: '1 reactive has no owner',
        );
        expect(bare.toJson(), {
          'code': 'unowned_reactives',
          'severity': 'warning',
          'message': '1 reactive has no owner',
        });

        const detailed = LevitDiagnosticFinding(
          code: 'recent_errors',
          severity: LevitDiagnosticSeverity.error,
          message: '1 runtime error captured',
          details: {'count': 1},
        );
        expect(detailed.toJson(), {
          'code': 'recent_errors',
          'severity': 'error',
          'message': '1 runtime error captured',
          'details': {'count': 1},
        });
      });
    });
  });

  group('inspector history', () {
    test('filtered timeline pages use envelope sequence and preserve batches',
        () {
      final history = [
        {'type': 'log', 'category': 'log', 'seq': 0},
        pendingFactory,
        quantityBatch,
        {
          'type': 'state_change',
          'category': 'state',
          'seq': 3,
          'reactiveId': 42
        },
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
            findings
                .last.details['scopes'].single['registrations'].single['key'],
            'Editor#default');
      }
    });
  });

  group('lifecycle comparison', () {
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
      expect(
          lead.details['sample'].single['previousCleanupOwnerId'], '7:Editor');
      apply({'type': 'listener_remove', 'seq': 5, 'reactiveId': 42});
      expect(baseline.compare('field', snapshot).findings, isEmpty);
    });

    test('an isolate without a start sequence cannot establish persistence',
        () {
      snapshot.supportsIsolateActivity = true;
      snapshot.activeIsolates['run'] = LevitEventEnvelope({'type': 'custom'});
      final baseline = capture();
      snapshot.lastSeq++;
      final comparison = baseline.compare('field', snapshot);
      expect(comparison.findings.map((f) => f.code),
          isNot(contains('persistent_isolates')));
      expect(comparison.notes.join(' '), contains('start sequence'));
    });

    test(
        'closing, pending, and confirmed workers require distinct observations',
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

    test(
        'a fully retired route and value-only writes leave no lifecycle change',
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
  });

  group('snapshot validation and bounds', () {
    group('LevitStateSnapshot validation and bounds', () {
      test('rejects non-positive maxVariables', () {
        expect(
          () => LevitStateSnapshot(maxVariables: 0),
          throwsA(isA<RangeError>()),
        );
      });

      test('progress survives invalid replay and refreshes after inspection',
          () {
        final snapshot = LevitStateSnapshot(maxEvents: 2);
        void apply(int seq, List<Object?> entry) {
          snapshot.applyEnvelope(LevitEventEnvelope({
            'type': 'scope_progress',
            'version': 1,
            'seq': seq,
            'scope': [
              7,
              'route',
              1,
              2,
              [
                [1, 'app']
              ],
              [
                [8, 'child']
              ],
              [entry],
            ],
          }));
        }

        final registration = <Object?>['k', 'T', null, 48, 3, 1];
        apply(1, registration);
        registration[4] = 'invalid';
        expect(() => apply(2, registration), throwsFormatException);
        expect(snapshot.lastSeq, 1);
        expect(snapshot.events, hasLength(1));

        final model = snapshot.scopes.values.single;
        expect(model.parentScopeId, 1);
        final first = model.progress;
        expect(model.progress, same(first));
        expect(first['ownedChildren'], [
          {'id': 8, 'name': 'child'}
        ]);
        expect(model.pendingInitializations, 5);
        expect(model.pendingRegistrations.single['isClosing'], isTrue);
        apply(3, ['k', 'T', null, 16, 0, 1]);
        expect(model.pendingInitializations, 2);
        expect(model.toJson()['progress'], isNot(same(first)));
        expect(
            (first['registrations'] as List).single['pendingInitializations'],
            3);
        apply(4, ['k', 'T', null, 16, 4, 1]);
        model.progress = {'pendingInitializations': 6};
        expect(model.pendingInitializations, 6);
      });

      test('validates scope_progress records eagerly without mutating state',
          () {
        final snapshot = LevitStateSnapshot(maxEvents: 5);

        expect(
          () => snapshot.applyEnvelope(
            LevitEventEnvelope({
              'type': 'scope_progress',
              'version': 1,
              'scope': 'not-a-list',
            }),
          ),
          throwsFormatException,
        );

        expect(
          () => snapshot.applyEnvelope(
            LevitEventEnvelope({
              'type': 'scope_progress',
              'version': 1,
              'scope': ['bad-id', 'root', 0, 0, [], [], []],
            }),
          ),
          throwsFormatException,
        );

        expect(
          () => snapshot.applyEnvelope(
            LevitEventEnvelope({
              'type': 'scope_progress',
              'version': 1,
              'scope': [
                1,
                'root',
                0,
                0,
                [
                  ['bad-parent', 'p'],
                ],
                [],
                [],
              ],
            }),
          ),
          throwsFormatException,
        );

        expect(
          () => snapshot.applyEnvelope(
            LevitEventEnvelope({
              'type': 'scope_progress',
              'version': 1,
              'scope': [
                1,
                'root',
                0,
                0,
                [],
                [
                  [2],
                ],
                [],
              ],
            }),
          ),
          throwsFormatException,
        );

        expect(
          () => snapshot.applyEnvelope(
            LevitEventEnvelope({
              'type': 'scope_progress',
              'version': 1,
              'scope': [
                1,
                'root',
                0,
                0,
                [],
                [],
                [
                  ['k', 'T', 123, 0, 0, 0],
                ],
              ],
            }),
          ),
          throwsFormatException,
        );

        expect(snapshot.scopes, isEmpty);
        expect(snapshot.events, isEmpty);
      });

      test('restores snapshot atomically and preserves prior state on error',
          () {
        final snapshot = LevitStateSnapshot();
        snapshot.applyEnvelope(
          LevitEventEnvelope({
            'type': 'scope_create',
            'scopeId': 1,
            'scopeName': 'root',
          }),
        );

        expect(
          () => snapshot.applyEnvelope(
            LevitEventEnvelope({'type': 'snapshot', 'state': 'invalid'}),
          ),
          throwsFormatException,
        );
        expect(snapshot.scopes.containsKey(1), isTrue);

        expect(
          () => snapshot.applyEnvelope(
            LevitEventEnvelope({
              'type': 'snapshot',
              'state': {
                'scopes': [
                  {'id': 2, 'name': 'next'},
                ],
                'dependencies': [
                  {
                    'scopeId': 2,
                    'key': 'k',
                    'isLazy': false,
                    'isFactory': false,
                    'isAsync': false,
                    'status': 'not_a_status',
                  },
                ],
              },
            }),
          ),
          throwsArgumentError,
        );
        expect(snapshot.scopes.keys, equals([1]));
      });

      test('prunes scope variables on scope_dispose and caps maxVariables', () {
        final snapshot = LevitStateSnapshot(maxVariables: 2);

        snapshot.applyEnvelope(
          LevitEventEnvelope({
            'type': 'scope_create',
            'scopeId': 10,
            'scopeName': 'feature',
          }),
        );
        snapshot.applyEnvelope(
          LevitEventEnvelope({
            'type': 'reactive_init',
            'reactiveId': 1,
            'name': 'a',
            'ownerId': '10:ctrl',
            'initialValue': 1,
          }),
        );
        snapshot.applyEnvelope(
          LevitEventEnvelope({
            'type': 'reactive_init',
            'reactiveId': 2,
            'name': 'b',
            'ownerId': '20:other',
            'initialValue': 2,
          }),
        );
        snapshot.applyEnvelope(
          LevitEventEnvelope({
            'type': 'reactive_init',
            'reactiveId': 3,
            'name': 'c',
            'ownerId': '10:ctrl',
            'initialValue': 3,
          }),
        );

        expect(snapshot.variables.keys, equals([2, 3]));
        expect(snapshot.droppedVariables, 1);

        snapshot.applyEnvelope(
          LevitEventEnvelope({
            'type': 'scope_dispose',
            'scopeId': 10,
            'scopeName': 'feature',
          }),
        );
        expect(snapshot.variables.keys, equals([2]));

        snapshot.applyEnvelope(
          LevitEventEnvelope({
            'type': 'snapshot',
            'state': {
              'variables': [
                {'id': 11, 'name': 'v1'},
                {'id': 12, 'name': 'v2'},
                {'id': 13, 'name': 'v3'},
              ],
            },
          }),
        );
        expect(snapshot.variables.keys, equals([12, 13]));
        expect(snapshot.droppedVariables, 1);
        expect(snapshot.toJson()['droppedVariables'], 1);
      });
    });
  });
}
