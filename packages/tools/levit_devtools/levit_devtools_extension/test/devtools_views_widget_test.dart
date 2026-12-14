// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_devtools_extension/src/client/devtools_client.dart';
import 'package:levit_devtools_extension/src/views/levit_devtools_screen.dart';
import 'package:levit_monitor/spi.dart';

import '../../../../../test/fixtures/inspector_events.dart';
import 'inspector_controller_test.dart';

void main() {
  group('LevitDevToolsScreen widget behavior', () {
    testWidgets(
        'Diagnostics compares a route lifecycle and releases the baseline',
        (tester) async {
      final client = FakeDevToolsClient(
        snapshotResult: const LevitRemoteSnapshotResult(
            attached: true, snapshot: {'sessionId': 'field', 'lastSeq': 0}),
        history: [
          LevitEventEnvelope(pendingFactory),
          LevitEventEnvelope(quantityBatch)
        ],
      );
      addTearDown(client.dispose);
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester
          .pumpWidget(MaterialApp(home: LevitDevToolsScreen(client: client)));
      await tester.pumpAndSettle();
      Future<void> tap(String label) async {
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }

      await tap('Diagnostics');
      await tap('Capture baseline');
      await tap('Compare');
      expect(find.text('No lifecycle changes observed.'), findsOneWidget);
      for (final row in editorGrowth) {
        client.eventStream.add(LevitEventEnvelope(row));
      }
      await tester.pumpAndSettle();
      await tap('Compare');
      expect(find.text('Snapshot #2 → #4'), findsOneWidget);
      expect(find.text('Factory instances'), findsOneWidget);
      expect(find.text('+2'), findsOneWidget);
      expect(find.text('Listener growth'), findsOneWidget);
      await tap('Listener growth');
      expect(find.text('Reactive #42'), findsOneWidget);
      await tap('Reactive #42');
      await tap('Back to Diagnostics');
      expect(find.text('Snapshot #2 → #4'), findsOneWidget);
      await tap('Clear baseline');
      expect(find.text('Capture baseline'), findsOneWidget);
      expect(find.text('Snapshot #2 → #4'), findsNothing);
    });

    testWidgets('a narrow comparison opens the matching isolate execution',
        (tester) async {
      final snapshot = LevitStateSnapshot()
        ..applyEnvelope(LevitEventEnvelope({
          'sessionId': 'field',
          'seq': 1,
          'timestamp': '2026-01-01T00:00:00.000Z',
          'category': 'custom',
          'type': 'custom',
          'namespace': 'levit.tasks',
          'name': 'transition',
          'attributes': {
            'transition': 'isolateStarted',
            'executionId': 'upload-1',
            'taskId': 'photo',
            'isolateStep': 1,
            'attempt': 1,
            'isolateActivityVersion': 1,
          },
        }));
      final client = FakeDevToolsClient(
          snapshotResult: LevitRemoteSnapshotResult(
        attached: true,
        snapshot: {...snapshot.toJson(), 'sessionId': 'field'},
      ));
      addTearDown(client.dispose);
      tester.view.physicalSize = const Size(560, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester
          .pumpWidget(MaterialApp(home: LevitDevToolsScreen(client: client)));
      await tester.pumpAndSettle();
      Future<void> tap(String label) async {
        final target = find.text(label);
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap('Diagnostics');
      await tap('Capture baseline');
      client.eventStream.add(LevitEventEnvelope(quantityBatch));
      await tester.pumpAndSettle();
      await tap('Compare');
      await tap('Back to list');
      await tap('Report #2');
      await tap('Isolates active at both snapshots');
      await tap('Execution upload-1');
      expect(find.text('Execution ID'), findsOneWidget);
      expect(find.text('Active · step 1'), findsOneWidget);
    });

    testWidgets('shows setup instructions when LevitDevTools is not attached', (
      tester,
    ) async {
      final client = FakeDevToolsClient(
        snapshotResult: const LevitRemoteSnapshotResult.unattached(),
      );
      addTearDown(client.dispose);

      await tester.pumpWidget(
        MaterialApp(home: LevitDevToolsScreen(client: client)),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('LevitDevTools is not attached in the running app'),
        findsOneWidget,
      );
      expect(find.text('Not Attached'), findsOneWidget);
    });

    testWidgets('renders inspection tabs when attached to a monitored snapshot',
        (
      tester,
    ) async {
      final client = FakeDevToolsClient(
        snapshotResult: LevitRemoteSnapshotResult(
          attached: true,
          snapshot: {
            'scopes': [
              {'id': 1, 'name': 'app', 'parentScopeId': null, 'progress': {}},
              {'id': 2, 'name': 'checkout', 'parentScopeId': 1, 'progress': {}},
            ],
            'dependencies': [
              {
                'scopeId': 2,
                'key': 'CartController',
                'isLazy': false,
                'isFactory': false,
                'isAsync': false,
                'status': 'active',
                'type': 'controller',
                'value': 'CartController',
              },
            ],
            'variables': [
              {
                'id': 10,
                'name': 'subtotal',
                'ownerId': '2:CartController',
                'isSensitive': false,
                'value': '99',
                'valueType': 'int',
                'dependencies': <int>[],
                'listenerCount': 3,
              },
              {
                'id': 11,
                'name': 'total',
                'ownerId': '2:CartController',
                'isSensitive': false,
                'value': '109',
                'valueType': 'int',
                'dependencies': <int>[10],
                'listenerCount': 1,
              },
              {
                'id': 12,
                'name': 'orphanFlag',
                'ownerId': null,
                'isSensitive': false,
                'value': 'true',
                'valueType': 'bool',
                'dependencies': <int>[],
                'listenerCount': 0,
              },
            ],
            'taskTrees': {
              '2:CartController': {
                'ownerPath': '2:CartController',
                'status': 'running',
                'tasks': [
                  {'id': 'upload-1', 'state': 'running'},
                ],
              },
            },
          },
        ),
        history: [
          LevitEventEnvelope.stateChange(
            sessionId: 's1',
            seq: 1,
            timestamp: '2026-11-26T00:00:00Z',
            reactiveId: '10',
            name: 'subtotal',
            ownerId: '2:CartController',
            isSensitive: false,
            oldValue: '50',
            newValue: '99',
            valueType: 'int',
          ),
        ],
      );
      addTearDown(client.dispose);

      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        MaterialApp(home: LevitDevToolsScreen(client: client)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Connected (Read-Only)'), findsOneWidget);
      for (final tab in [
        'State Explorer',
        'Tasks',
        'Diagnostics',
        'Timeline'
      ]) {
        expect(find.text(tab), findsOneWidget);
      }
      await tester.tap(find.byKey(const ValueKey('scope:2')));
      await tester.pumpAndSettle();
      expect(find.text('CartController'), findsWidgets);
      await tester.tap(find.byKey(const ValueKey('reactive:11')));
      await tester.pumpAndSettle();
      expect(find.text('109'), findsOneWidget);
      expect(
          find.text(
              'Reactive kind and structured values unavailable from this monitor.'),
          findsOneWidget);
      await tester.tap(find.text('Watches'));
      await tester.pumpAndSettle();
      expect(find.byType(Drawer), findsOneWidget);
      await tester.tap(find.byTooltip('Close watches'));
      await tester.pumpAndSettle();
      expect(find.text('109'), findsOneWidget);
      await tester.tap(find.text('Tasks'));
      await tester.pumpAndSettle();
      expect(find.text('2:CartController'), findsWidgets);
      await tester.tap(find.text('Timeline'));
      await tester.pumpAndSettle();
      expect(find.text('#1'), findsOneWidget);
      await tester.tap(find.text('Diagnostics'));
      await tester.pumpAndSettle();
      expect(find.text('unowned_reactives'), findsOneWidget);
    });
  });
}
