// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_devtools_extension/src/client/devtools_client.dart';
import 'package:levit_devtools_extension/src/views/levit_devtools_screen.dart';
import 'package:levit_flutter/testing.dart';
import 'package:levit_monitor/spi.dart';

import '../../inspector_controller_test.dart';

FakeDevToolsClient _buildInteractiveClient() {
  return FakeDevToolsClient(
    snapshotResult: const LevitRemoteSnapshotResult(
      attached: true,
      snapshot: {
        'scopes': [
          {
            'id': 1,
            'name': 'root',
            'parentScopeId': null,
            'progress': {
              'isClosing': true,
              'pendingInitializations': 2,
              'registrations': [
                {
                  'key': 'AuthService',
                  'type': 'singleton',
                  'isInstantiated': true,
                  'aliasOf': 'BaseAuth',
                  'permanent': true,
                  'isFactory': false,
                },
                {
                  'key': 'TokenFactory',
                  'type': 'factory',
                  'isInstantiated': false,
                  'isFactory': true,
                },
              ],
            },
          },
          {
            'id': 2,
            'name': 'checkout',
            'parentScopeId': 1,
            'progress': <String, dynamic>{},
          },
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
            'listenerCount': 15,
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
        oldValue: '50',
        newValue: '99',
        valueType: 'int',
      ),
      LevitEventEnvelope({
        'sessionId': 's1',
        'seq': 2,
        'timestamp': '2026-11-26T00:00:02Z',
        'type': 'di_register',
        'category': 'di',
        'scopeId': 2,
        'scopeName': 'checkout',
        'key': 'CartController',
        'isLazy': false,
        'isFactory': false,
        'isAsync': false,
      }),
      LevitEventEnvelope({
        'sessionId': 's1',
        'seq': 3,
        'timestamp': '2026-11-26T00:00:03Z',
        'type': 'scope_create',
        'category': 'di',
        'scopeId': 2,
        'scopeName': 'checkout',
        'parentScopeId': 1,
      }),
      LevitEventEnvelope({
        'sessionId': 's1',
        'seq': 4,
        'timestamp': '2026-11-26T00:00:04Z',
        'type': 'reactive_error',
        'category': 'error',
        'reactiveId': '11',
        'name': 'total',
        'ownerId': '2:CartController',
        'error': 'divide by zero',
      }),
      LevitEventEnvelope({
        'sessionId': 's1',
        'seq': 5,
        'timestamp': '2026-11-26T00:00:05Z',
        'type': 'custom',
        'category': 'custom',
        'namespace': 'app',
        'name': 'checkout_started',
      }),
      LevitEventEnvelope({
        'sessionId': 's1',
        'seq': 6,
        'timestamp': '2026-11-26T00:00:06Z',
        'type': 'log',
        'category': 'log',
        'level': 'info',
        'data': 'heartbeat',
      }),
    ],
  );
}

void main() {
  group('LevitDevTools interactive workflows', () {
    testWidgets(
        'collection and item details follow selection, live writes and removals',
        (tester) async {
      tester.view.physicalSize = const Size(1400, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final client = FakeDevToolsClient(
          snapshotResult: const LevitRemoteSnapshotResult(
        attached: true,
        snapshot: {
          'sessionId': 'test',
          'inspectionVersion': 1,
          'reactiveDetailsVersion': 1,
          'variables': [
            {
              'id': 7,
              'name': 'parts',
              'reactiveKind': 'map',
              'structuredValue': {
                'value': {
                  'seal': ['small', null],
                  'pump': true
                }
              }
            },
          ],
        },
      ));
      addTearDown(client.dispose);
      await tester
          .pumpWidget(MaterialApp(home: LevitDevToolsScreen(client: client)));
      await tester.pumpAndSettle();
      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      final seal = find.byKey(const ValueKey('reactive:7/key:seal'));
      expect(find.text('State Explorer'), findsOneWidget);
      expect(find.text('2 items in preview'), findsOneWidget);
      expect(seal, findsNothing);
      await tap(find.byTooltip('Expand parts'));
      await tap(seal);
      expect(find.text('Collection events'), findsOneWidget);
      expect(find.text('Add watch'), findsNothing);
      expect(find.text('Owner'), findsNothing);
      expect(find.text('Contains'), findsNothing);
      await tap(find.byTooltip('Expand seal'));
      await tap(find.byKey(const ValueKey('reactive:7/key:seal/index:0')));
      expect(find.text('"small"'), findsOneWidget);
      void publish(int seq, List<String> values) {
        client.eventStream.add(LevitEventEnvelope({
          'sessionId': 'test',
          'seq': seq,
          'type': 'state_change',
          'category': 'state',
          'timestamp': '2026-11-26T00:00:00Z',
          'reactiveId': '7',
          'structuredValue': {
            'value': {'seal': values}
          },
        }));
      }

      publish(1, ['large']);
      await tester.pumpAndSettle();
      expect(find.text('"large"'), findsOneWidget);
      await tap(find.widgetWithText(TextButton, 'parts'));
      await tap(find.byKey(const ValueKey('reactive:7/key:seal/index:0')));
      publish(2, []);
      await tester.pumpAndSettle();
      expect(find.text('This object is no longer present.'), findsOneWidget);
      expect(find.text('"large"'), findsNothing);
    });

    testWidgets(
      'displays connection error and copies attach snippet when unattached',
      (tester) async {
        String? copiedText;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            final args = call.arguments as Map<dynamic, dynamic>;
            copiedText = args['text'] as String?;
          }
          return null;
        });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null);
        });

        final client = FakeDevToolsClient(
          snapshotResult: const LevitRemoteSnapshotResult.unattached(),
          fetchError: StateError('socket closed'),
        );
        addTearDown(client.dispose);

        await tester.pumpWidget(
          MaterialApp(home: LevitDevToolsScreen(client: client)),
        );
        await tester.pumpAndSettle();

        expect(
          find.text('Last error: Bad state: socket closed'),
          findsOneWidget,
        );

        await tester.tap(find.text('Copy Snippet'));
        await tester.pump();
        expect(copiedText, contains('await LevitDevTools.attach();'));
      },
    );

    testWidgets(
      'supports header actions, scope details, relationship navigation, '
      'timeline filters, and diagnostics threshold actions',
      (tester) async {
        String? copiedJson;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            final args = call.arguments as Map<dynamic, dynamic>;
            copiedJson = args['text'] as String?;
          }
          return null;
        });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null);
        });

        final client = _buildInteractiveClient();
        addTearDown(client.dispose);

        tester.view.physicalSize = const Size(1400, 1800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          MaterialApp(home: LevitDevToolsScreen(client: client)),
        );
        await tester.pumpAndSettle();

        expect(find.text('Closing'), findsOneWidget);
        expect(find.text('AuthService'), findsWidgets);
        expect(find.text('TokenFactory'), findsWidgets);

        // Header Pause -> queues incoming event -> Resume flushes.
        await tester.tap(find.text('Pause'));
        await tester.pumpAndSettle();
        expect(find.text('Resume'), findsOneWidget);

        client.eventStream.add(
          LevitEventEnvelope.stateChange(
            sessionId: 's1',
            seq: 7,
            timestamp: '2026-11-26T00:00:07Z',
            reactiveId: '10',
            name: 'subtotal',
            ownerId: '2:CartController',
            isSensitive: false,
            oldValue: '99',
            newValue: '105',
            valueType: 'int',
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Resume (+1)'), findsOneWidget);

        await tester.tap(find.text('Resume (+1)'));
        await tester.pumpAndSettle();
        expect(find.text('Pause'), findsOneWidget);

        // Header Copy JSON copies snapshot and shows SnackBar.
        await tester.tap(find.text('Copy JSON'));
        await tester.pumpAndSettle();
        expect(copiedJson, contains('CartController'));
        expect(find.text('Copied redacted snapshot JSON.'), findsOneWidget);

        Future<void> tap(Finder finder) async {
          await tester.ensureVisible(finder);
          await tester.tap(finder);
          await tester.pumpAndSettle();
        }

        await tap(find.byKey(const ValueKey('registration:1:AuthService')));
        expect(find.text('Alias of'), findsOneWidget);
        expect(find.text('BaseAuth'), findsOneWidget);
        expect(find.text('permanent · singleton'), findsOneWidget);
        expect(find.text('Closing'), findsNothing);

        await tap(find.byKey(const ValueKey('reactive:10')));
        expect(find.text('Alias of'), findsNothing);
        expect(find.text('105'), findsOneWidget);
        await tap(find.byKey(const ValueKey('Read by reactive:11')));
        expect(find.text('109'), findsOneWidget);
        await tap(find.byKey(const ValueKey('Reads reactive:10')));
        expect(find.text('105'), findsOneWidget);
        await tester.enterText(
            find.widgetWithText(TextField, 'Search objects'), 'orphan');
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('reactive:12')), findsOneWidget);
        expect(find.byKey(const ValueKey('reactive:10')), findsNothing);
        await tap(find.text('Timeline'));
        await tester.enterText(
            find.widgetWithText(TextField, 'Search events'), 'heartbeat');
        await tester.pumpAndSettle();
        expect(find.text('#6'), findsOneWidget);
        expect(find.text('#2'), findsNothing);
        await tap(find.text('#6'));
        expect(find.textContaining('"heartbeat"'), findsOneWidget);
        await tap(find.text('Diagnostics'));
        await tap(find.text('50'));
        await tap(find.text('10').last);
        await tap(find.text('High listener count'));
        expect(find.text('high_listener_count'), findsOneWidget);
        await tap(find.text('Show all matching objects'));
        expect(find.text('High listeners'), findsOneWidget);
        expect(find.byKey(const ValueKey('reactive:10')), findsOneWidget);
        expect(find.byKey(const ValueKey('reactive:12')), findsNothing);
      },
    );

    testWidgets(
        'narrow explorer preserves selection and filters across the Watches drawer',
        (tester) async {
      tester.view.physicalSize = const Size(475, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final client = _buildInteractiveClient();
      addTearDown(client.dispose);
      await tester
          .pumpWidget(MaterialApp(home: LevitDevToolsScreen(client: client)));
      await tester.pumpAndSettle();

      await tester.sendKeyEvent(LogicalKeyboardKey.slash);
      await tester.pumpAndSettle();
      expect(
          tester
              .widget<TextField>(
                  find.widgetWithText(TextField, 'Search objects'))
              .focusNode!
              .hasFocus,
          true);
      await tester.enterText(
          find.widgetWithText(TextField, 'Search objects'), '#11');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('scope:1')), findsOneWidget);
      expect(find.byKey(const ValueKey('registration:2:CartController')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('reactive:10')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('reactive:11')));
      await tester.pumpAndSettle();
      expect(find.text('109'), findsOneWidget);
      expect(
          find.textContaining('unavailable from this monitor.'), findsWidgets);
      await tester.tap(find.text('Watches'));
      await tester.pumpAndSettle();
      expect(find.text('Typed watches unavailable from this monitor.'),
          findsOneWidget);
      await tester.tap(find.byTooltip('Close watches'));
      await tester.pumpAndSettle();
      expect(find.text('109'), findsOneWidget);
      await tester.tap(find.text('State tree').first);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('reactive:11')), findsOneWidget);
      expect(find.byKey(const ValueKey('reactive:10')), findsNothing);
    });

    testWidgets(
      'resolves client from enclosing LScope and disposes it when unmounted',
      (tester) async {
        late FakeDevToolsClient scopedClient;
        var factoryCalls = 0;
        final lifecycle = LScopeController();

        await tester.pumpWidget(
          MaterialApp(
            home: LScope(
              lifecycle: lifecycle,
              configure: (scope) {
                scope.put<LevitDevToolsClient>(() {
                  factoryCalls++;
                  scopedClient = FakeDevToolsClient(
                    snapshotResult:
                        const LevitRemoteSnapshotResult.unattached(),
                  );
                  return scopedClient;
                });
              },
              child: const LevitDevToolsScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(factoryCalls, 1);
        expect(scopedClient.disposed, isFalse);

        await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
        await closeScopeLifecycleInTest(
          lifecycle,
          pump: tester.pump,
          runAsync: tester.runAsync,
        );

        expect(scopedClient.disposed, isTrue);
      },
    );
  });
}
