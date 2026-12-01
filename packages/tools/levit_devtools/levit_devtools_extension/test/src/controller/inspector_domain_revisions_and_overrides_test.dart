import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:levit_devtools_extension/src/client/devtools_client.dart';
import 'package:levit_devtools_extension/src/controller/diagnostics_controller.dart';
import 'package:levit_devtools_extension/src/controller/explorer_controller.dart';
import 'package:levit_devtools_extension/src/controller/inspector_preferences.dart';
import 'package:levit_devtools_extension/src/controller/inspector_scope.dart';
import 'package:levit_devtools_extension/src/controller/inspector_session_controller.dart';
import 'package:levit_devtools_extension/src/controller/tasks_controller.dart';
import 'package:levit_devtools_extension/src/controller/timeline_controller.dart';
import 'package:levit_flutter/levit_testing.dart';
import 'package:levit_monitor/spi.dart';

import '../../inspector_controller_test.dart' show FakeDevToolsClient;

class _ControllableSnapshotClient extends FakeDevToolsClient {
  _ControllableSnapshotClient()
      : super(snapshotResult: const LevitRemoteSnapshotResult.unattached());

  final List<Completer<LevitRemoteSnapshotResult>> snapshotRequests = [];

  @override
  Future<LevitRemoteSnapshotResult> fetchSnapshot() {
    final completer = Completer<LevitRemoteSnapshotResult>();
    snapshotRequests.add(completer);
    return completer.future;
  }
}

void main() {
  group('Inspector domain revisions, store overrides, and refresh cancellation',
      () {
    test(
      'log events only invalidate timelineRevision while keeping graph and task models memoized',
      () async {
        final testScope = LevitTestScope(name: 'domain_revisions');
        addTearDown(testScope.close);
        final scope = testScope.scope;
        final client = scope.put<FakeDevToolsClient>(
          () => FakeDevToolsClient(
            snapshotResult: const LevitRemoteSnapshotResult(
              attached: true,
              snapshot: {
                'sessionId': 's1',
                'scopes': [
                  {
                    'id': 1,
                    'name': 'app',
                    'parentScopeId': null,
                    'progress': {},
                  },
                ],
                'dependencies': <Map<String, dynamic>>[],
                'variables': <Map<String, dynamic>>[],
                'taskTrees': <String, dynamic>{},
              },
            ),
          ),
        );
        configureInspectorScope(scope, client: client);

        final session = scope.find<InspectorSessionController>();
        final tasks = scope.find<TasksController>();
        final timeline = scope.find<TimelineController>();
        await Future<void>.delayed(Duration.zero);

        final initialExplorer = session.explorer;
        final initialTaskGroups = tasks.taskGroups;
        final graphBefore = session.graphRevision.value;
        final taskBefore = session.taskRevision.value;
        final watchBefore = session.watchRevision.value;
        final timelineBefore = session.timelineRevision.value;

        client.eventStream.add(
          LevitEventEnvelope({
            'sessionId': 's1',
            'seq': 10,
            'timestamp': '2026-11-26T00:00:10Z',
            'type': 'log',
            'category': 'log',
            'level': 'info',
            'data': 'hello',
          }),
        );
        await Future<void>.delayed(Duration.zero);

        expect(session.timelineRevision.value, timelineBefore + 1);
        expect(session.graphRevision.value, graphBefore);
        expect(session.taskRevision.value, taskBefore);
        expect(session.watchRevision.value, watchBefore);
        expect(identical(session.explorer, initialExplorer), isTrue);
        expect(identical(tasks.taskGroups, initialTaskGroups), isTrue);
        expect(timeline.filteredTimeline.map((e) => e.seq), [10]);
      },
    );

    test(
      'scoped inspectorPreferencesStore override customizes diagnostic thresholds',
      () async {
        final testScope = LevitTestScope(name: 'preferences_override');
        addTearDown(testScope.close);
        final scope = testScope.scope;
        scope.applyOverrides([
          inspectorPreferencesStore.overrideWith((_) {
            final prefs = InspectorPreferences();
            prefs.highListenerThreshold.value = 5;
            return prefs;
          }),
        ]);
        final client = scope.put<FakeDevToolsClient>(
          () => FakeDevToolsClient(
            snapshotResult: const LevitRemoteSnapshotResult(
              attached: true,
              snapshot: {
                'sessionId': 's1',
                'scopes': [
                  {
                    'id': 1,
                    'name': 'app',
                    'parentScopeId': null,
                    'progress': {},
                  },
                ],
                'dependencies': <Map<String, dynamic>>[],
                'variables': [
                  {
                    'id': 1,
                    'name': 'hotCounter',
                    'ownerId': '1:AppController',
                    'isSensitive': false,
                    'value': '0',
                    'valueType': 'int',
                    'dependencies': <int>[],
                    'listenerCount': 6,
                  },
                ],
                'taskTrees': <String, dynamic>{},
              },
            ),
          ),
        );
        configureInspectorScope(scope, client: client);

        final diagnostics = scope.find<DiagnosticsController>();
        final explorer = scope.find<ExplorerController>();
        await Future<void>.delayed(Duration.zero);

        expect(
          diagnostics.findings.map((f) => f.code),
          contains('high_listener_count'),
        );
        expect(explorer.visibleObjects, isNotEmpty);
      },
    );

    test(
      'overlapping refresh calls supersede stale snapshots via runLatest',
      () async {
        final testScope = LevitTestScope(name: 'refresh_restart');
        addTearDown(testScope.close);
        final scope = testScope.scope;
        final client = scope.put<_ControllableSnapshotClient>(
          _ControllableSnapshotClient.new,
        );
        addTearDown(() {
          for (final req in client.snapshotRequests) {
            if (!req.isCompleted) {
              req.complete(const LevitRemoteSnapshotResult.unattached());
            }
          }
        });
        configureInspectorScope(scope, client: client);

        final session = scope.find<InspectorSessionController>();
        // Initial onInit() refresh starts on the task engine.
        await Future<void>.delayed(Duration.zero);
        expect(client.snapshotRequests, hasLength(1));

        // Trigger a second refresh that supersedes the first.
        final secondRefresh = session.refresh();
        await Future<void>.delayed(Duration.zero);
        expect(client.snapshotRequests, hasLength(2));

        // Complete the stale first request; it should be ignored.
        client.snapshotRequests[0].complete(
          const LevitRemoteSnapshotResult(
            attached: true,
            snapshot: {
              'sessionId': 'stale',
              'scopes': [
                {
                  'id': 1,
                  'name': 'stale_scope',
                  'parentScopeId': null,
                  'progress': {},
                },
              ],
            },
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(session.snapshot.scopes, isEmpty);

        // Complete the latest request; it hydrates cleanly.
        client.snapshotRequests[1].complete(
          const LevitRemoteSnapshotResult(
            attached: true,
            snapshot: {
              'sessionId': 'fresh',
              'scopes': [
                {
                  'id': 2,
                  'name': 'fresh_scope',
                  'parentScopeId': null,
                  'progress': {},
                },
              ],
            },
          ),
        );
        await secondRefresh;
        expect(session.snapshot.scopes.values.single.name, 'fresh_scope');
        expect(session.loading.value, isFalse);
      },
    );
  });
}
