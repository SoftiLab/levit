import 'package:field_desk/data/repository.dart';
import 'package:field_desk/data/work_order.dart';
import 'package:field_desk/inspection/editor.dart';
import 'package:field_desk/main.dart';
import 'package:field_desk/photos/queue.dart';
import 'package:field_desk/photos/images.dart';
import 'package:field_desk/workspace/workspace.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter/levit_flutter.dart';
import 'package:sembast/sembast_memory.dart';

Future<LocalRepository> openTestWorkspace(
  WidgetTester tester,
  String name,
) async {
  final repo = await tester.runAsync(
    () => LocalRepository.open(newDatabaseFactoryMemory(), name),
  );
  return repo ?? (throw StateError('Could not open test workspace $name'));
}

void main() {
  testWidgets(
    'leaving an inspection flushes the route draft and private note',
    (tester) async {
      Levit.enableAutoLinking();
      final repo = await openTestWorkspace(tester, 'inspection');
      await tester.pumpWidget(FieldDesk(open: () async => repo));
      await tester.pumpAndSettle();
      await tester.tap(find.text(seedOrders.first.title));
      await tester.pumpAndSettle();
      final ctx = tester.element(find.text('Inspection result'));
      final editor = ctx.levit.find<InspectionController>();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Inspection result'),
        'Ready for service',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Private technician note'),
        'local only',
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(editor.isClosed, true);
      expect(
        await tester.runAsync(
          () async => (await repo.get(seedOrders.first.id)).result,
        ),
        'Ready for service',
      );
      expect(
        await tester.runAsync(() => repo.note(seedOrders.first.id)),
        'local only',
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );
  testWidgets('a report continues when its progress view leaves the tree', (
    tester,
  ) async {
    Levit.enableAutoLinking();
    final repo = await openTestWorkspace(tester, 'navigation');
    await tester.pumpWidget(FieldDesk(open: () async => repo));
    await tester.pumpAndSettle();
    final controller = tester
        .element(find.text(seedOrders.first.title))
        .levit
        .find<WorkspaceController>();
    controller.toggle(seedOrders.first.id);
    controller.toggle(seedOrders.last.id);
    controller.holdNext();
    await tester.tap(find.text('Reports'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Prepare report'));
    await tester.pump();
    for (var i = 0; i < 100 && controller.progress() != 0.5; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(controller.progress(), 0.5);
    await tester.tap(find.text('Work orders'));
    await tester.pumpAndSettle();
    expect(controller.busy(), true);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    controller.toggle(seedOrders[1].id);
    controller.release();
    await tester.pumpAndSettle();
    expect(decodeReport(controller.report!).map((o) => o.id), [
      seedOrders.first.id,
      seedOrders.last.id,
    ]);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
  test('cancelling midway leaves the last published report intact', () async {
    Levit.enableAutoLinking();
    final scope = Levit.createScope('Reports test');
    addTearDown(scope.dispose);
    final repo = await LocalRepository.open(
      newDatabaseFactoryMemory(),
      'reports',
    );
    scope.put<WorkRepository>(() => repo);
    final resizer = scope.put(PhotoResizer.new);
    final photos = scope.put(() => PhotoQueueController(repo, resizer));
    final c = scope.put(
      () => WorkspaceController(
        repo,
        filterStore.findIn(scope),
        selectionStore.findIn(scope),
        photos,
      ),
    );
    c.toggle(seedOrders.first.id);
    await c.export();
    final first = c.report;
    c.toggle(seedOrders.last.id);
    c.holdNext();
    final run = c.export();
    await Future.doWhile(() async {
      await Future<void>.delayed(Duration.zero);
      return c.progress() != 0.5;
    }).timeout(const Duration(seconds: 3));
    c.cancel();
    await run;
    expect(c.report, first);
    expect(c.message(), 'Export cancelled');
    expect(c.busy(), false);
  });
}
