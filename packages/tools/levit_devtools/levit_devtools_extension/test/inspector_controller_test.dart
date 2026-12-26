import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:levit_devtools_extension/src/client/devtools_client.dart';
import 'package:levit_devtools_extension/src/controller/diagnostics_controller.dart';
import 'package:levit_devtools_extension/src/controller/explorer_controller.dart';
import 'package:levit_devtools_extension/src/controller/explorer_model.dart';
import 'package:levit_devtools_extension/src/controller/inspector_scope.dart';
import 'package:levit_devtools_extension/src/controller/inspector_session_controller.dart';
import 'package:levit_devtools_extension/src/controller/tasks_controller.dart';
import 'package:levit_devtools_extension/src/controller/timeline_controller.dart';
import 'package:levit_flutter/testing.dart';
import 'package:levit_monitor/spi.dart';

import '../../../../../test/fixtures/inspector_events.dart';

class FakeDevToolsClient implements LevitDevToolsClient {
  LevitRemoteSnapshotResult snapshotResult;
  List<LevitEventEnvelope> history;
  Object? fetchError;
  final StreamController<LevitEventEnvelope> eventStream =
      StreamController<LevitEventEnvelope>.broadcast();
  final StreamController<bool> connectionStream =
      StreamController<bool>.broadcast();
  bool disposed = false;

  FakeDevToolsClient({
    required this.snapshotResult,
    this.history = const [],
    this.fetchError,
  });

  @override
  Future<LevitRemoteSnapshotResult> fetchSnapshot() async {
    if (fetchError != null) {
      throw fetchError!;
    }
    return snapshotResult;
  }

  @override
  Future<List<LevitEventEnvelope>> fetchHistory({int limit = 500}) async =>
      history;

  @override
  Stream<LevitEventEnvelope> get events => eventStream.stream;

  @override
  Stream<bool> get connectionChanges => connectionStream.stream;

  @override
  Future<void> dispose() async {
    disposed = true;
    await eventStream.close();
    await connectionStream.close();
  }
}

class _DelayedHistoryClient extends FakeDevToolsClient {
  _DelayedHistoryClient()
      : super(
          snapshotResult: const LevitRemoteSnapshotResult(
            attached: true,
            snapshot: {'sessionId': 'field', 'lastSeq': 0},
          ),
        );
  final historyRequested = Completer<void>();
  final historyResponse = Completer<List<LevitEventEnvelope>>();

  @override
  Future<List<LevitEventEnvelope>> fetchHistory({int limit = 500}) {
    historyRequested.complete();
    return historyResponse.future;
  }
}

void main() {
  group('Inspector scoped controllers', () {
    test('comparison is frozen across live events and resets with the producer',
        () async {
      final harness = LevitTestScope();
      addTearDown(harness.dispose);
      final client = harness.put(() => FakeDevToolsClient(
            snapshotResult: const LevitRemoteSnapshotResult(
                attached: true, snapshot: {'sessionId': 'field', 'lastSeq': 0}),
            history: [
              LevitEventEnvelope(pendingFactory),
              LevitEventEnvelope(quantityBatch)
            ],
          ));
      configureInspectorScope(harness.scope, client: client);
      final session = harness.find<InspectorSessionController>();
      final diagnostics = harness.find<DiagnosticsController>();
      await Future<void>.delayed(Duration.zero);
      diagnostics.captureBaseline();
      expect(diagnostics.baselineSeq, 2);
      session.togglePause();
      for (final row in editorGrowth) {
        client.eventStream.add(LevitEventEnvelope(row));
      }
      await Future<void>.delayed(Duration.zero);
      diagnostics.compareSnapshot();
      expect(diagnostics.comparison, isNull);
      session.togglePause();
      diagnostics.compareSnapshot();
      final report = diagnostics.comparison ?? fail('Expected report');
      expect(report.totals['listeners']?['delta'], 1);
      expect(report.totals['factoryInstances']?['delta'], 2);
      expect(report.findings, hasLength(3));
      expect(diagnostics.findings, hasLength(1));
      client.eventStream
          .add(LevitEventEnvelope({...editorGrowth.first, 'seq': 5}));
      await Future<void>.delayed(Duration.zero);
      expect(diagnostics.comparison?.lastSeq, 4);
      diagnostics.compareSnapshot();
      expect(diagnostics.comparison?.totals['listeners']?['delta'], 2);
      expect(
          session.exportRedactedJson(diagnostics.findings,
              comparison: diagnostics.comparison),
          contains('listener_growth'));
      client.history = [];
      await session.refresh();
      expect(diagnostics.baselineSeq, isNull);
      diagnostics.captureBaseline();
      diagnostics.compareSnapshot();
      client.snapshotResult = const LevitRemoteSnapshotResult(
          attached: true, snapshot: {'sessionId': 'second', 'lastSeq': 20});
      await session.refresh();
      expect(diagnostics.baselineSeq, isNull);
      expect(diagnostics.comparison, isNull);
      expect(diagnostics.findingSelection.value, isNull);
      diagnostics.captureBaseline();
      client.snapshotResult = const LevitRemoteSnapshotResult(
        attached: true,
        snapshot: {'lastSeq': 30},
      );
      await session.refresh();
      expect(diagnostics.baselineSeq, isNull);
      expect(diagnostics.canObserve, isFalse);
    });

    test('pending work and related events match the producer records',
        () async {
      final harness = LevitTestScope();
      addTearDown(harness.dispose);
      final client = harness.put(_DelayedHistoryClient.new);
      configureInspectorScope(harness.scope, client: client);
      final session = harness.find<InspectorSessionController>();
      final diagnostics = harness.find<DiagnosticsController>();
      await client.historyRequested.future;
      client.historyResponse.complete([
        LevitEventEnvelope(pendingFactory),
        LevitEventEnvelope(quantityBatch),
      ]);
      await Future<void>.delayed(Duration.zero);
      final finding = diagnostics.findings.single;
      expect(finding.code, 'pending_initializations');
      expect(finding.details['scopes'].single['registrations'].single['key'],
          'Editor#default');
      final model = session.explorer;
      expect(
          model.objects.values
              .where((n) => model.matches(n, ExplorerFilter.pending, 50))
              .map((n) => n.id),
          ['scope:7', 'registration:7:Editor']);
      expect(
          ExplorerModel.related(session.snapshot.events.first, {'scope:7'},
              includeChildren: false),
          isTrue);
      expect(
          ExplorerModel.related(session.snapshot.events.last, {'reactive:42'},
              includeChildren: false),
          isTrue);
    });

    test(
        'errors during refresh appear once in diagnostics and respect redaction',
        () async {
      final harness = LevitTestScope();
      addTearDown(harness.dispose);
      final client = harness.put(_DelayedHistoryClient.new);
      client.snapshotResult = const LevitRemoteSnapshotResult(
        attached: true,
        snapshot: {'sessionId': 'field', 'lastSeq': 1},
        recentErrors: [
          {'seq': 1, 'type': 'log', 'data': 'snapshot error'}
        ],
      );
      configureInspectorScope(harness.scope, client: client);
      final session = harness.find<InspectorSessionController>();
      final diagnostics = harness.find<DiagnosticsController>();
      await client.historyRequested.future;
      LevitEventEnvelope log(int seq) => LevitEventEnvelope({
            'sessionId': 'field',
            'seq': seq,
            'type': 'log',
            'category': 'log',
            'level': 'error',
            'data': 'error during refresh',
          });
      final buffered = log(2);
      client.eventStream
        ..add(buffered)
        ..add(LevitEventEnvelope({
          'sessionId': 'field',
          'seq': 3,
          'type': 'reactive_error',
          'category': 'state',
          'reactiveId': '42',
          'ownerId': '7:Editor',
          'error': 'hide me',
        }))
        ..add(LevitEventEnvelope({
          'sessionId': 'field',
          'seq': 4,
          'type': 'reactive_metadata',
          'category': 'state',
          'reactiveId': 42,
          'isSensitive': true,
        }));
      await Future<void>.delayed(Duration.zero);
      client.historyResponse.complete([log(1), buffered]);
      await Future<void>.delayed(Duration.zero);
      expect(session.snapshot.events.map((e) => e.seq), [1, 2, 3, 4]);
      expect(session.recentErrors.map((e) => e['seq']), [1, 2, 3]);
      expect(session.recentErrors.last['error'], '***');
      expect(
          diagnostics.findings.single.details['recent'], session.recentErrors);
    });

    test('a first history error after an empty snapshot reaches Diagnostics',
        () async {
      final harness = LevitTestScope();
      addTearDown(harness.dispose);
      final client = harness.put(_DelayedHistoryClient.new);
      client.snapshotResult = const LevitRemoteSnapshotResult(
        attached: true,
        snapshot: {'sessionId': 'field', 'lastSeq': -1},
      );
      configureInspectorScope(harness.scope, client: client);
      final session = harness.find<InspectorSessionController>();
      await client.historyRequested.future;
      client.historyResponse.complete([LevitEventEnvelope(failedEditor)]);
      await Future<void>.delayed(Duration.zero);
      expect(session.recentErrors, [failedEditorSummary]);
      expect(session.snapshot.lastSeq, 3);
    });

    test('the newest errors survive a busy refresh and stay in order',
        () async {
      final harness = LevitTestScope();
      addTearDown(harness.dispose);
      final client = harness.put(_DelayedHistoryClient.new);
      client.snapshotResult = LevitRemoteSnapshotResult(
        attached: true,
        snapshot: const {'sessionId': 'field', 'lastSeq': 55},
        recentErrors: [
          for (var seq = 1; seq <= 55; seq++) {'seq': seq, 'type': 'log'},
        ],
      );
      configureInspectorScope(harness.scope, client: client);
      final session = harness.find<InspectorSessionController>();
      await client.historyRequested.future;
      for (var seq = 55;
          seq <= 56 + InspectorSessionController.maxTimelineEvents;
          seq++) {
        client.eventStream.add(LevitEventEnvelope({
          'sessionId': 'field',
          'seq': seq,
          'type': 'log',
          'category': 'log',
          'level': seq <= 56 ? 'error' : 'info',
        }));
      }
      await Future<void>.delayed(Duration.zero);
      client.historyResponse.complete([]);
      await Future<void>.delayed(Duration.zero);
      expect(session.recentErrors.map((e) => e['seq']),
          [for (var n = 7; n <= 56; n++) n]);
      expect(session.snapshot.events.first.seq, 57);
    });

    test(
        'a task arriving during refresh survives overflow of the live event queue',
        () async {
      final testScope = LevitTestScope(name: 'task_refresh');
      addTearDown(testScope.dispose);
      final scope = testScope.scope;
      final client =
          scope.put<_DelayedHistoryClient>(_DelayedHistoryClient.new);
      configureInspectorScope(scope, client: client);

      final tasks = scope.find<TasksController>();
      final timeline = scope.find<TimelineController>();

      await client.historyRequested.future;
      client.eventStream.add(LevitEventEnvelope({
        'sessionId': 'field',
        'seq': 1,
        'type': 'custom',
        'category': 'custom',
        'namespace': 'levit.tasks',
        'name': 'transition',
        'attributes': {'executionId': 'photo', 'transition': 'finished'},
      }));
      for (var seq = 2;
          seq <= InspectorSessionController.maxTimelineEvents + 1;
          seq++) {
        client.eventStream.add(LevitEventEnvelope({
          'sessionId': 'field',
          'seq': seq,
          'type': 'log',
          'category': 'log',
        }));
      }
      await Future<void>.delayed(Duration.zero);
      client.historyResponse.complete([]);
      await Future<void>.delayed(Duration.zero);
      expect(timeline.filteredTimeline.every((e) => e.type == 'log'), isTrue);
      expect(tasks.executions['photo']?.single.seq, 1);
    });

    test(
        'pause, timeline clearing and legacy refresh preserve tasks only in their session',
        () async {
      LevitEventEnvelope transition(int seq, String phase) =>
          LevitEventEnvelope({
            'sessionId': 'first',
            'seq': seq,
            'type': 'custom',
            'category': 'custom',
            'namespace': 'levit.tasks',
            'name': 'transition',
            'attributes': {'executionId': 'photo', 'transition': phase},
          });

      final testScope = LevitTestScope(name: 'task_inspector');
      addTearDown(testScope.dispose);
      final scope = testScope.scope;
      final client = scope.put<FakeDevToolsClient>(
        () => FakeDevToolsClient(
          snapshotResult: const LevitRemoteSnapshotResult(
            attached: true,
            snapshot: {'sessionId': 'first', 'lastSeq': 1},
          ),
          history: [transition(1, 'queued')],
        ),
      );
      configureInspectorScope(scope, client: client);

      final session = scope.find<InspectorSessionController>();
      final tasks = scope.find<TasksController>();
      final timeline = scope.find<TimelineController>();

      await Future<void>.delayed(Duration.zero);
      tasks.openExecution((owner: null, id: null), 'photo');
      session.togglePause();
      client.eventStream.add(transition(2, 'finished'));
      await Future<void>.delayed(Duration.zero);
      timeline.clearLocalHistory();
      expect(tasks.executions['photo']?.map((e) => e.seq), [1]);
      session.togglePause();
      expect(tasks.executions['photo']?.map((e) => e.seq), [1, 2]);
      client.history = [];
      await session.refresh();
      expect(timeline.filteredTimeline, isEmpty);
      expect(tasks.executions['photo']?.map((e) => e.seq), [1, 2]);
      client.snapshotResult = const LevitRemoteSnapshotResult(
        attached: true,
        snapshot: {'sessionId': 'second'},
      );
      await session.refresh();
      expect(tasks.executionSelection.value, isNull);
      expect(tasks.executions, isEmpty);
    });

    test('Tasks keeps an active isolate visible after its start leaves history',
        () async {
      final start = LevitEventEnvelope({
        'sessionId': 'field',
        'seq': 1,
        'type': 'custom',
        'namespace': 'levit.tasks',
        'name': 'transition',
        'attributes': {
          'transition': 'isolateStarted',
          'taskId': 'photo',
          'executionId': 'upload-1',
          'isolateStep': 1,
          'attempt': 1,
          'isolateActivityVersion': 1,
        },
      });
      final snapshot = LevitStateSnapshot(maxEvents: 0)..applyEnvelope(start);

      final testScope = LevitTestScope(name: 'isolate_inspector');
      addTearDown(testScope.dispose);
      final scope = testScope.scope;
      final client = scope.put<FakeDevToolsClient>(
        () => FakeDevToolsClient(
          snapshotResult: LevitRemoteSnapshotResult(
            attached: true,
            snapshot: {...snapshot.toJson(), 'sessionId': 'field'},
          ),
        ),
      );
      configureInspectorScope(scope, client: client);

      final session = scope.find<InspectorSessionController>();
      final tasks = scope.find<TasksController>();
      final timeline = scope.find<TimelineController>();

      await Future<void>.delayed(Duration.zero);
      timeline.clearLocalHistory();
      expect(timeline.filteredTimeline, isEmpty);
      final live = tasks.executions['upload-1']!.single;
      expect(
        session.summarizeEvent(live),
        'photo · Isolate step 1 · started · attempt 1',
      );
      final exit = LevitEventEnvelope({
        ...start.data,
        'seq': 2,
        'attributes': {
          ...start.data['attributes'] as Map,
          'transition': 'isolateFinished',
          'isolateOutcome': 'cancelled',
          'isolateDurationUs': 320,
        },
      });
      client.eventStream.add(exit);
      await Future<void>.delayed(Duration.zero);
      expect(session.snapshot.activeIsolates, isEmpty);
      expect(
        session.summarizeEvent(tasks.executions['upload-1']!.single),
        'photo · Isolate step 1 · cancelled · 320 µs · attempt 1',
      );
    });

    test(
      'hydrates snapshot, applies live events, buffers while paused, and disposes scope-owned client',
      () async {
        final testScope = LevitTestScope(name: 'test_devtools');
        final scope = testScope.scope;
        final client = scope.put<LevitDevToolsClient>(
          () => FakeDevToolsClient(
            snapshotResult: const LevitRemoteSnapshotResult(
              attached: true,
              snapshot: {
                'scopes': [
                  {
                    'id': 1,
                    'name': 'root',
                    'parentScopeId': null,
                    'progress': {},
                  },
                ],
                'dependencies': [
                  {
                    'scopeId': 1,
                    'key': 'CounterController',
                    'isLazy': false,
                    'isFactory': false,
                    'isAsync': false,
                    'status': 'active',
                    'type': 'controller',
                    'value': 'CounterController',
                  },
                ],
                'variables': [
                  {
                    'id': 100,
                    'name': 'count',
                    'ownerId': '1:CounterController',
                    'isSensitive': false,
                    'value': '1',
                    'valueType': 'int',
                    'dependencies': <int>[],
                    'listenerCount': 2,
                  },
                  {
                    'id': 101,
                    'name': 'orphan',
                    'ownerId': null,
                    'isSensitive': true,
                    'value': '***',
                    'valueType': 'String',
                    'dependencies': <int>[],
                    'listenerCount': 1,
                  },
                ],
                'taskTrees': <String, dynamic>{},
              },
            ),
          ),
        ) as FakeDevToolsClient;
        configureInspectorScope(scope);

        final session = scope.find<InspectorSessionController>();
        final explorer = scope.find<ExplorerController>();
        final diagnostics = scope.find<DiagnosticsController>();
        final timeline = scope.find<TimelineController>();

        await Future<void>.delayed(Duration.zero);

        expect(session.attached.value, isTrue);
        expect(session.snapshot.scopes.length, 1);
        expect(session.snapshot.variables.length, 2);
        expect(
          diagnostics.findings.map((f) => f.code),
          contains('unowned_reactives'),
        );

        // Pause stream and emit a live state change; it stays buffered until resumed.
        session.togglePause();
        expect(session.paused.value, isTrue);

        client.eventStream.add(
          LevitEventEnvelope.stateChange(
            sessionId: 's1',
            seq: 5,
            timestamp: '2026-11-26T00:00:05Z',
            reactiveId: '100',
            name: 'count',
            ownerId: '1:CounterController',
            isSensitive: false,
            oldValue: '1',
            newValue: '42',
            valueType: 'int',
          ),
        );
        await Future<void>.delayed(Duration.zero);

        expect(session.pausedCount.value, 1);
        expect(session.snapshot.variables[100]!.value, '1');

        // Resume flushes buffered event.
        session.togglePause();
        expect(session.paused.value, isFalse);
        expect(session.pausedCount.value, 0);
        expect(session.snapshot.variables[100]!.value, '42');
        expect(timeline.filteredTimeline.length, 1);

        // Filters work cleanly.
        explorer.filter.value = ExplorerFilter.sensitive;
        expect(
          explorer.visibleObjects
              .where((r) => r.$1.reactive != null)
              .map((r) => r.$1.name),
          ['orphan'],
        );

        // Export contains redacted snapshot JSON.
        final exported = session.exportRedactedJson(diagnostics.findings);
        expect(exported, contains('CounterController'));
        expect(exported, contains('unowned_reactives'));

        // Clear local timeline empties events while retaining scopes/variables.
        timeline.clearLocalHistory();
        expect(timeline.filteredTimeline, isEmpty);
        expect(session.snapshot.scopes.length, 1);

        await testScope.dispose();
        expect(client.disposed, isTrue);
      },
    );
  });
}
