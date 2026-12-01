import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_devtools_extension/src/client/devtools_client.dart';
import 'package:levit_devtools_extension/src/controller/task_groups.dart';
import 'package:levit_devtools_extension/src/views/levit_devtools_screen.dart';
import 'package:levit_flutter/levit_flutter.dart';
import 'package:levit_monitor/spi.dart';

import '../../inspector_controller_test.dart';

LevitEventEnvelope event(int seq, String id, String phase,
        {String? group = 'uploads'}) =>
    LevitEventEnvelope({
      'sessionId': 'field',
      'seq': seq,
      'category': 'custom',
      'type': 'custom',
      'namespace': 'levit.tasks',
      'name': 'transition',
      'attributes': {
        'executionId': id,
        'taskId': 'resize',
        'ownerPath': '2:Photos',
        if (group != null) 'groupId': group,
        'transition': phase == 'completed' ? 'finished' : 'started',
        'phase': phase,
        if (phase == 'completed') 'outcome': 'succeeded',
      },
    });

const trees = {
  '2:Photos': {
    'tree': {
      'id': 'root',
      'name': 'Photos',
      'children': [
        {
          'id': 'uploads',
          'name': 'Uploads',
          'executionIds': ['one', 'two']
        }
      ]
    },
  },
};

void main() {
  setUpAll(Levit.enableAutoLinking);
  test(
      'nested snapshot groups join transitions while legacy and ungrouped records stay accessible',
      () {
    final groups = TaskGroups({
      ...trees,
      '3:Legacy': {
        'tasks': [
          {'id': 'old', 'state': 'queued'}
        ]
      },
      '4:Other': {
        'tree': {'id': 'uploads', 'name': 'Uploads'}
      },
    }, {
      'one': [event(1, 'one', 'running')],
      'solo': [event(2, 'solo', 'running', group: null)],
    });
    final (uploads, depth) = groups.rows[1];
    expect(depth, 1);
    expect(uploads.executions.keys, ['one', 'two']);
    expect(uploads.executions['one']?.history, hasLength(1));
    expect(uploads.executions['two']?.history, isEmpty);
    expect(
        groups.byKey[(owner: '4:Other', id: 'uploads')]?.executions, isEmpty);
    expect(groups.byKey[(owner: '2:Photos', id: null)]?.name, 'Ungrouped');
    expect(
        groups.byKey[(owner: '3:Legacy', id: null)]?.executions['old']?.status,
        'queued');
  });

  Future<FakeDevToolsClient> mount(WidgetTester tester, double width) async {
    final client = FakeDevToolsClient(
      snapshotResult: const LevitRemoteSnapshotResult(
          attached: true, snapshot: {'taskTrees': trees, 'sessionId': 'field'}),
      history: [event(1, 'one', 'running'), event(2, 'two', 'running')],
    );
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 850);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester
        .pumpWidget(MaterialApp(home: LevitDevToolsScreen(client: client)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tasks'));
    await tester.pumpAndSettle();
    return client;
  }

  testWidgets(
      'selected execution survives sibling updates and leaving the active status filter',
      (tester) async {
    final client = await mount(tester, 1440);
    await tester.tap(find.text('Uploads'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('All statuses'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('running').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('one')));
    await tester.pumpAndSettle();
    final detail = find.byKey(const PageStorageKey(('execution', 'one')));
    expect(find.descendant(of: detail, matching: find.text('one')),
        findsOneWidget);
    for (final e in [
      event(3, 'two', 'completed'),
      event(4, 'three', 'running'),
      event(5, 'one', 'completed')
    ]) {
      client.eventStream.add(e);
      await tester.pumpAndSettle();
      expect(detail, findsOneWidget);
    }
    expect(find.byKey(const ValueKey('one')), findsNothing);
    expect(find.descendant(of: detail, matching: find.text('succeeded')),
        findsOneWidget);
  });

  testWidgets('narrow Tasks navigates from groups to executions and back',
      (tester) async {
    await mount(tester, 540);
    expect(find.byKey(const ValueKey('one')), findsNothing);
    await tester.tap(find.text('Uploads'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('one')));
    await tester.pumpAndSettle();
    expect(find.text('Execution ID'), findsOneWidget);
    await tester.tap(_textButton('Executions'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('one')), findsOneWidget);
    await tester.tap(_textButton('Task groups'));
    await tester.pumpAndSettle();
    expect(find.text('Photos'), findsOneWidget);
    expect(find.byKey(const ValueKey('one')), findsNothing);
  });

  testWidgets(
      'timeline rollover keeps the selected execution and its transitions',
      (tester) async {
    final client = await mount(tester, 1440);
    await tester.tap(find.text('Uploads'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('one')));
    client.eventStream.add(event(3, 'one', 'completed'));
    for (var seq = 4; seq < 510; seq++) {
      client.eventStream.add(LevitEventEnvelope({
        'sessionId': 'field',
        'seq': seq,
        'type': 'log',
        'category': 'log',
      }));
    }
    await tester.pumpAndSettle();
    final detail = find.byKey(const PageStorageKey(('execution', 'one')));
    expect(find.descendant(of: detail, matching: find.text('succeeded')),
        findsOneWidget);
    expect(
        find.descendant(of: detail, matching: find.text('#1')), findsOneWidget);
    expect(
        find.descendant(of: detail, matching: find.text('#3')), findsOneWidget);
  });
}

// Before Flutter 3.24, `TextButton.icon` builds a private TextButton subclass,
// which an exact-type finder such as `find.widgetWithText` does not match.
Finder _textButton(String label) => find.ancestor(
      of: find.text(label),
      matching: find.byWidgetPredicate((widget) => widget is TextButton),
    );
