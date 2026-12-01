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
import 'package:levit_flutter/levit_testing.dart';
import 'package:levit_monitor/spi.dart';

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
    test(
        'a task arriving during refresh survives overflow of the live event queue',
        () async {
      final testScope = LevitTestScope(name: 'task_refresh');
      addTearDown(testScope.close);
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
      addTearDown(testScope.close);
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
      addTearDown(testScope.close);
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

        await testScope.close();
        expect(client.disposed, isTrue);
      },
    );
  });
}
