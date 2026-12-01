// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_devtools_extension/src/client/devtools_client.dart';
import 'package:levit_devtools_extension/src/views/inspector_widgets.dart';
import 'package:levit_devtools_extension/src/views/levit_devtools_screen.dart';
import 'package:levit_monitor/spi.dart';

import '../../inspector_controller_test.dart';

void main() {
  testWidgets(
    'displays tree value previews, header dropped badge, error banner, tab badges, search clear, task progress, and JSON copy',
    (tester) async {
      String? copiedClipboard;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          final args = call.arguments as Map<dynamic, dynamic>;
          copiedClipboard = args['text'] as String?;
        }
        return null;
      });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );

      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1440, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final client = FakeDevToolsClient(
        snapshotResult: const LevitRemoteSnapshotResult(
          attached: true,
          droppedEvents: 7,
          snapshot: {
            'sessionId': 'demo-session',
            'scopes': [
              {'id': 1, 'name': 'app', 'parentScopeId': null, 'progress': {}},
            ],
            'dependencies': [
              {
                'scopeId': 1,
                'key': 'ShopController',
                'isLazy': false,
                'isFactory': false,
                'isAsync': false,
                'status': 'active',
                'type': 'controller',
                'value': 'ShopController',
              },
            ],
            'variables': [
              {
                'id': 10,
                'name': 'stock',
                'ownerId': '1:ShopController',
                'isSensitive': false,
                'value': '42',
                'valueType': 'int',
                'dependencies': <int>[],
                'listenerCount': 2,
              },
              {
                'id': 11,
                'name': 'apiSecret',
                'ownerId': null,
                'isSensitive': true,
                'value': '***',
                'valueType': 'String',
                'dependencies': <int>[],
                'listenerCount': 1,
              },
            ],
            'taskTrees': {
              '1:ShopController': {
                'tree': {
                  'id': 'sync',
                  'name': 'Sync',
                  'runningCount': 1,
                  'executionIds': ['sync-1'],
                },
              },
            },
          },
        ),
        history: [
          LevitEventEnvelope({
            'sessionId': 'demo-session',
            'seq': 1,
            'timestamp': '2026-12-01T10:00:00Z',
            'type': 'custom',
            'category': 'custom',
            'namespace': 'levit.tasks',
            'name': 'transition',
            'attributes': {
              'executionId': 'sync-1',
              'taskId': 'uploadPhotos',
              'ownerPath': '1:ShopController',
              'groupId': 'sync',
              'transition': 'progress',
              'phase': 'running',
              'progress': 0.6,
              'attempt': 1,
            },
          }),
        ],
      );
      addTearDown(client.dispose);

      await tester.pumpWidget(
        MaterialApp(home: LevitDevToolsScreen(client: client)),
      );
      await tester.pumpAndSettle();

      // 1. Live status dot + dropped events badge in header.
      expect(find.byType(StatusDot), findsOneWidget);
      expect(find.text('7 dropped'), findsOneWidget);

      // 2. Inline live value previews in the State Tree.
      expect(find.text('= 42'), findsOneWidget);
      expect(find.text('= ***'), findsOneWidget);

      // 3. Clear button on Search objects field.
      await tester.enterText(
        find.widgetWithText(TextField, 'Search objects'),
        'stock',
      );
      await tester.pumpAndSettle();
      expect(find.text('apiSecret'), findsNothing);
      await tester.tap(find.byTooltip('Clear Search objects'));
      await tester.pumpAndSettle();
      expect(find.text('apiSecret'), findsOneWidget);

      // 4. Refresh failure while attached displays dismissible error banner.
      client.fetchError = StateError('temporary timeout');
      await tester.tap(find.text('Refresh'));
      await tester.pumpAndSettle();
      expect(find.textContaining('temporary timeout'), findsOneWidget);
      await tester.tap(find.byTooltip('Dismiss error'));
      await tester.pumpAndSettle();
      expect(find.textContaining('temporary timeout'), findsNothing);
      client.fetchError = null;

      // 5. Tasks tab shows status pill and progress bar on execution detail.
      await tester.tap(find.text('Tasks'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('sync-1')));
      await tester.pumpAndSettle();
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(find.text('60%'), findsWidgets);

      // 6. Diagnostics tab shows severity pill and JsonPayload copy button.
      await tester.tap(find.text('Diagnostics'));
      await tester.pumpAndSettle();
      expect(find.byType(StatusPill), findsWidgets);
      await tester.tap(find.byTooltip('Copy JSON').first);
      await tester.pumpAndSettle();
      expect(copiedClipboard, isNotNull);
      expect(copiedClipboard, contains('apiSecret'));

      // 7. Timeline search field clear button.
      await tester.tap(find.text('Timeline'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Search events'),
        'no-match-xyz',
      );
      await tester.pumpAndSettle();
      expect(find.text('No matching retained events.'), findsOneWidget);
      await tester.tap(find.byTooltip('Clear Search events'));
      await tester.pumpAndSettle();
      expect(find.text('1 matching'), findsOneWidget);
    },
  );
}
