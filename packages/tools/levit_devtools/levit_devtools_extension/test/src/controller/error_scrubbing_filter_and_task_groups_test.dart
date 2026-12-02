import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:levit_devtools_extension/src/client/devtools_client.dart';
import 'package:levit_devtools_extension/src/controller/inspector_session_controller.dart';
import 'package:levit_devtools_extension/src/controller/task_groups.dart';
import 'package:levit_monitor/spi.dart';

class _FakeClient implements LevitDevToolsClient {
  final eventsController = StreamController<LevitEventEnvelope>.broadcast();
  final connectionController = StreamController<bool>.broadcast();
  LevitRemoteSnapshotResult nextSnapshot =
      const LevitRemoteSnapshotResult.unattached();

  @override
  Stream<LevitEventEnvelope> get events => eventsController.stream;

  @override
  Stream<bool> get connectionChanges => connectionController.stream;

  @override
  Future<LevitRemoteSnapshotResult> fetchSnapshot() async => nextSnapshot;

  @override
  Future<List<LevitEventEnvelope>> fetchHistory({int limit = 500}) async =>
      const [];

  @override
  Future<void> dispose() async {
    await eventsController.close();
    await connectionController.close();
  }
}

void main() {
  group('InspectorSessionController error scrubbing and filter matching', () {
    test(
      'scrubs live, paused, and refreshed error summaries on sensitivity updates',
      () async {
        final client = _FakeClient();
        client.nextSnapshot = const LevitRemoteSnapshotResult(
          attached: true,
          snapshot: {
            'sessionId': 's1',
            'lastSeq': 1,
            'variables': [
              {
                'id': 5,
                'name': 'secret',
                'isSensitive': true,
                'value': '***',
              },
            ],
          },
          recentErrors: [
            {
              'seq': 1,
              'type': 'reactive_error',
              'reactiveId': 5,
              'error': 'raw-secret',
              'stackTrace': '#0 frame',
            },
          ],
        );

        final controller = InspectorSessionController(client)..onInit();
        await Future<void>.delayed(Duration.zero);

        expect(controller.recentErrors.single['error'], '***');
        expect(controller.recentErrors.single['stackTrace'], '***');

        // Live error followed by retroactive reactive_metadata(isSensitive: true).
        client.eventsController.add(
          LevitEventEnvelope({
            'sessionId': 's1',
            'seq': 2,
            'type': 'reactive_error',
            'category': 'state',
            'timestamp': '2026-01-01T00:00:00Z',
            'reactiveId': 7,
            'name': 'token',
            'error': 'secret-live',
          }),
        );
        await Future<void>.delayed(Duration.zero);
        expect(
          controller.recentErrors
              .firstWhere((e) => e['reactiveId'] == 7)['error'],
          'secret-live',
        );

        client.eventsController.add(
          LevitEventEnvelope({
            'sessionId': 's1',
            'seq': 3,
            'type': 'reactive_metadata',
            'category': 'state',
            'timestamp': '2026-01-01T00:00:01Z',
            'reactiveId': 7,
            'isSensitive': true,
          }),
        );
        await Future<void>.delayed(Duration.zero);
        expect(
          controller.recentErrors
              .firstWhere((e) => e['reactiveId'] == 7)['error'],
          '***',
        );

        // Paused error scrubbed before resume by snapshot event.
        controller.togglePause();
        client.eventsController.add(
          LevitEventEnvelope({
            'sessionId': 's1',
            'seq': 4,
            'type': 'reactive_error',
            'category': 'state',
            'timestamp': '2026-01-01T00:00:02Z',
            'reactiveId': 8,
            'name': 'password',
            'error': 'secret-paused',
          }),
        );
        client.eventsController.add(
          LevitEventEnvelope({
            'sessionId': 's1',
            'seq': 5,
            'type': 'snapshot',
            'category': 'system',
            'timestamp': '2026-01-01T00:00:03Z',
            'state': {
              'variables': [
                {
                  'id': 8,
                  'name': 'password',
                  'isSensitive': true,
                  'value': '***',
                },
              ],
            },
          }),
        );
        await Future<void>.delayed(Duration.zero);
        controller.togglePause();
        expect(
          controller.recentErrors
              .firstWhere((e) => e['reactiveId'] == 8)['error'],
          '***',
        );

        await controller.onClose();
        await client.dispose();
      },
    );

    test(
      'matches reactive_error events under both diagnostics and error filters',
      () async {
        final client = _FakeClient();
        final controller = InspectorSessionController(client)..onInit();

        final reactiveError = LevitEventEnvelope({
          'sessionId': 's1',
          'seq': 1,
          'type': 'reactive_error',
          'category': 'state',
          'timestamp': '2026-01-01T00:00:00Z',
          'reactiveId': 1,
          'error': 'boom',
        });

        expect(
            controller.matchesEvent(reactiveError, 'diagnostics', ''), isTrue);
        expect(controller.matchesEvent(reactiveError, 'error', ''), isTrue);
        expect(controller.matchesEvent(reactiveError, 'state', ''), isTrue);

        await controller.onClose();
        await client.dispose();
      },
    );
  });

  group('TaskGroups defensive parsing and depth bounds', () {
    test(
      'tolerates malformed remote map shapes and caps tree recursion depth',
      () {
        // Build a 40-deep nested tree to verify depth bounding at 32.
        Map<String, dynamic> deepNode = {'id': 'leaf-40', 'name': 'leaf'};
        for (var i = 39; i >= 0; i--) {
          deepNode = {
            'id': 'node-$i',
            'name': 'n$i',
            'runningCount': 'not-an-int',
            'pendingCount': 'not-an-int',
            'executionIds': 'not-a-list',
            'tasks': [
              {'executionId': 'exec-$i', 'progress': 'not-a-num'},
            ],
            'children': [deepNode],
          };
        }

        final groups = TaskGroups(
          {'owner-a': deepNode},
          {
            'empty-exec': const [],
            'bad-attrs': [
              LevitEventEnvelope({
                'seq': 1,
                'type': 'custom',
                'attributes': 'not-a-map',
              }),
            ],
            'bad-fields': [
              LevitEventEnvelope({
                'seq': 2,
                'type': 'custom',
                'attributes': {
                  'ownerPath': 123,
                  'groupId': 456,
                  'progress': 'bad',
                },
              }),
            ],
          },
        );

        expect(groups.rows.length, lessThanOrEqualTo(33));
        final root = groups.byKey[(owner: 'owner-a', id: 'node-0')];
        if (root == null) fail('Expected root task group');
        expect(root.running, 0);
        expect(root.queued, 0);
        expect(root.executions['exec-0']?.progress, isNull);
        final ungrouped = groups.byKey[(owner: null, id: null)];
        if (ungrouped == null) fail('Expected ungrouped task group');
        expect(ungrouped.executions['bad-fields']?.progress, isNull);
      },
    );
  });
}
