import 'package:flutter_test/flutter_test.dart';
import 'package:levit_devtools_extension/src/client/devtools_client.dart';
import 'package:levit_devtools_extension/src/controller/explorer_controller.dart';
import 'package:levit_devtools_extension/src/controller/explorer_model.dart';
import 'package:levit_devtools_extension/src/controller/inspector_navigation_controller.dart';
import 'package:levit_devtools_extension/src/controller/inspector_scope.dart';
import 'package:levit_devtools_extension/src/controller/inspector_session_controller.dart';
import 'package:levit_devtools_extension/src/controller/timeline_controller.dart';
import 'package:levit_flutter/levit_testing.dart';
import 'package:levit_monitor/spi.dart';

import '../../inspector_controller_test.dart';

void main() {
  group('LevitRemoteSnapshotResult', () {
    test('unattached constructor exposes empty detached defaults', () {
      const result = LevitRemoteSnapshotResult.unattached();
      expect(result.attached, isFalse);
      expect(result.snapshot, isNull);
      expect(result.recentErrors, isEmpty);
      expect(result.droppedEvents, 0);
    });
  });

  group('Inspector session lifecycle and filtering behavior', () {
    test(
      'handles connection changes, missing scope reconciliation, and refresh errors',
      () async {
        final testScope = LevitTestScope(name: 'test_devtools_connection');
        addTearDown(testScope.close);
        final scope = testScope.scope;
        final client = scope.put<FakeDevToolsClient>(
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
                  {
                    'id': 2,
                    'name': 'feature',
                    'parentScopeId': 1,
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
        final explorer = scope.find<ExplorerController>();

        await Future<void>.delayed(Duration.zero);

        expect(session.attached.value, isTrue);
        explorer.openObject('scope:2');

        // Disconnection clears attached status.
        client.connectionStream.add(false);
        await Future<void>.delayed(Duration.zero);
        expect(session.attached.value, isFalse);

        // Reconnection refreshes snapshot and reconciles a vanished selected scope.
        client.snapshotResult = const LevitRemoteSnapshotResult(
          attached: true,
          snapshot: {
            'scopes': [
              {'id': 3, 'name': 'next', 'parentScopeId': null, 'progress': {}},
            ],
            'dependencies': <Map<String, dynamic>>[],
            'variables': <Map<String, dynamic>>[],
            'taskTrees': <String, dynamic>{},
          },
        );
        client.connectionStream.add(true);
        await Future<void>.delayed(Duration.zero);

        expect(session.attached.value, isTrue);
        expect(explorer.selectedObject?.scope?.id, 3);

        // Refreshing into an empty scope list clears the selected scope.
        client.snapshotResult = const LevitRemoteSnapshotResult(
          attached: true,
          snapshot: {
            'scopes': <Map<String, dynamic>>[],
            'dependencies': <Map<String, dynamic>>[],
            'variables': <Map<String, dynamic>>[],
            'taskTrees': <String, dynamic>{},
          },
        );
        await session.refresh();
        expect(explorer.selectedObject?.scope?.id, isNull);

        // Transport failures record errorMessage and stop loading.
        client.fetchError = StateError('vm service disconnected');
        await session.refresh();
        expect(session.errorMessage.value, contains('vm service disconnected'));
        expect(session.loading.value, isFalse);
      },
    );

    test(
      'auto-attaches on live events and enforces paused and error buffer bounds',
      () async {
        final testScope = LevitTestScope(name: 'test_devtools_buffers');
        addTearDown(testScope.close);
        final scope = testScope.scope;
        final client = scope.put<FakeDevToolsClient>(
          () => FakeDevToolsClient(
            snapshotResult: const LevitRemoteSnapshotResult.unattached(),
          ),
        );
        configureInspectorScope(scope, client: client);

        final session = scope.find<InspectorSessionController>();
        await Future<void>.delayed(Duration.zero);

        expect(session.attached.value, isFalse);

        // Receiving a live event while unattached marks the inspector attached
        // and applies the event directly when unpaused.
        client.eventStream.add(
          LevitEventEnvelope.stateChange(
            sessionId: 's1',
            seq: 1,
            timestamp: '2026-11-26T00:00:01Z',
            reactiveId: '10',
            name: 'counter',
            ownerId: '1:CounterController',
            isSensitive: false,
            oldValue: '0',
            newValue: '1',
            valueType: 'int',
          ),
        );
        await Future<void>.delayed(Duration.zero);

        expect(session.attached.value, isTrue);
        expect(session.snapshot.variables[10]?.value, '1');

        // Error ring buffer retains at most maxRecentErrors entries.
        for (var i = 0;
            i < InspectorSessionController.maxRecentErrors + 2;
            i++) {
          client.eventStream.add(
            LevitEventEnvelope({
              'sessionId': 's1',
              'seq': 10 + i,
              'timestamp': '2026-11-26T00:01:00Z',
              'type': 'reactive_error',
              'category': 'error',
              'reactiveId': '10',
              'name': 'counter',
              'ownerId': '1:CounterController',
              'error': 'boom-$i',
            }),
          );
        }
        await Future<void>.delayed(Duration.zero);

        expect(
          session.recentErrors.length,
          InspectorSessionController.maxRecentErrors,
        );
        expect(session.recentErrors.first['error'], 'boom-2');
        expect(session.recentErrors.last['error'], 'boom-51');

        // Paused buffer retains at most maxTimelineEvents entries.
        session.togglePause();
        for (var i = 0;
            i < InspectorSessionController.maxTimelineEvents + 3;
            i++) {
          client.eventStream.add(
            LevitEventEnvelope.stateChange(
              sessionId: 's1',
              seq: 100 + i,
              timestamp: '2026-11-26T00:02:00Z',
              reactiveId: '10',
              name: 'counter',
              ownerId: '1:CounterController',
              isSensitive: false,
              oldValue: '$i',
              newValue: '${i + 1}',
              valueType: 'int',
            ),
          );
        }
        await Future<void>.delayed(Duration.zero);

        expect(
          session.pausedCount.value,
          InspectorSessionController.maxTimelineEvents,
        );

        session.togglePause();
        expect(session.pausedCount.value, 0);
        expect(
          session.snapshot.variables[10]?.value,
          '${InspectorSessionController.maxTimelineEvents + 3}',
        );
      },
    );

    test(
      'supports focus navigation, reactive filters, and timeline search',
      () async {
        final testScope = LevitTestScope(name: 'test_devtools_filters');
        addTearDown(testScope.close);
        final scope = testScope.scope;
        final client = scope.put<FakeDevToolsClient>(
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
                  {'id': 2, 'name': 'cart', 'parentScopeId': 1, 'progress': {}},
                ],
                'dependencies': <Map<String, dynamic>>[],
                'variables': [
                  {
                    'id': 10,
                    'name': 'subtotal',
                    'ownerId': '2:CartController',
                    'isSensitive': false,
                    'value': '25',
                    'valueType': 'int',
                    'dependencies': <int>[],
                    'listenerCount': 2,
                  },
                  {
                    'id': 11,
                    'name': 'total',
                    'ownerId': '2:CartController',
                    'isSensitive': false,
                    'value': '30',
                    'valueType': 'double',
                    'dependencies': <int>[10],
                    'listenerCount': 60,
                  },
                  {
                    'id': 12,
                    'name': 'secretToken',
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
            history: [
              LevitEventEnvelope.stateChange(
                sessionId: 's1',
                seq: 1,
                timestamp: '2026-11-26T00:00:01Z',
                reactiveId: '10',
                name: 'subtotal',
                ownerId: '2:CartController',
                isSensitive: false,
                oldValue: '10',
                newValue: '25',
                valueType: 'int',
              ),
              LevitEventEnvelope({
                'sessionId': 's1',
                'seq': 2,
                'timestamp': '2026-11-26T00:00:02Z',
                'type': 'di_register',
                'category': 'di',
                'scopeId': 2,
                'scopeName': 'cart',
                'key': 'CartController',
                'isLazy': false,
                'isFactory': false,
                'isAsync': false,
              }),
              LevitEventEnvelope({
                'sessionId': 's1',
                'seq': 3,
                'timestamp': '2026-11-26T00:00:03Z',
                'type': 'reactive_error',
                'category': 'error',
                'reactiveId': '11',
                'name': 'total',
                'ownerId': '2:CartController',
                'error': 'overflow',
              }),
            ],
          ),
        );
        configureInspectorScope(scope, client: client);

        final explorer = scope.find<ExplorerController>();
        final navigation = scope.find<InspectorNavigationController>();
        final timeline = scope.find<TimelineController>();

        await Future<void>.delayed(Duration.zero);

        explorer.openObject('reactive:11');
        expect(explorer.selectedObject?.reactive?.id, 11);
        expect(navigation.activeTabIndex.value, 0);

        explorer.openObject('scope:2');
        expect(explorer.selectedObject?.scope?.id, 2);
        expect(navigation.activeTabIndex.value, 0);

        explorer.filter.value = ExplorerFilter.unowned;
        expect(
          explorer.visibleObjects
              .where((r) => r.$1.reactive != null)
              .map((r) => r.$1.name),
          ['secretToken'],
        );

        explorer.filter.value = ExplorerFilter.computed;
        expect(
          explorer.visibleObjects
              .where((r) => r.$1.reactive != null)
              .map((r) => r.$1.name),
          ['total'],
        );

        explorer.filter.value = ExplorerFilter.highListeners;
        expect(
          explorer.visibleObjects
              .where((r) => r.$1.reactive != null)
              .map((r) => r.$1.name),
          ['total'],
        );

        explorer.filter.value = ExplorerFilter.all;
        explorer.search.value = 'double';
        expect(
          explorer.visibleObjects
              .where((r) => r.$1.reactive != null)
              .map((r) => r.$1.name),
          ['total'],
        );

        explorer.search.value = '10';
        expect(
          explorer.visibleObjects
              .where((r) => r.$1.reactive != null)
              .map((r) => r.$1.name),
          ['subtotal'],
        );

        explorer.search.value = 'controller';
        expect(
          explorer.visibleObjects
              .where((r) => r.$1.reactive != null)
              .map((r) => r.$1.name),
          ['subtotal', 'total'],
        );

        explorer.search.value = 'no-match';
        expect(explorer.visibleObjects, isEmpty);

        timeline.category.value = 'di';
        expect(timeline.filteredTimeline.map((e) => e.seq), [2]);

        timeline.category.value = null;
        timeline.search.value = 'overflow';
        expect(timeline.filteredTimeline.map((e) => e.seq), [3]);

        timeline.search.value = 'controller';
        expect(timeline.filteredTimeline.map((e) => e.seq), [3, 2, 1]);

        timeline.search.value = 'not-present';
        expect(timeline.filteredTimeline, isEmpty);
      },
    );
  });
}
