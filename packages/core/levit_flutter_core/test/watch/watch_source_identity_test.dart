import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter_core/levit_flutter_core.dart';

class _Row extends LevitController {
  _Row(String label) : status = label.lxVar(name: 'status');

  final LxVar<String> status;
  final alternate = 'alternate'.lxVar(name: 'status');
  final selected = false.lx;
}

void main() {
  testWidgets('switching factory rows follows only the new status',
      (tester) async {
    final scope = Levit.createScope('rows');
    addTearDown(scope.dispose);
    var id = 0;
    scope.lazyPut(() => _Row('row ${++id}'), isFactory: true);
    final first = scope.find<_Row>();
    final second = scope.find<_Row>();
    expect(first.status.ownerId, isNotNull);
    expect(first.status.ownerId, second.status.ownerId);
    var builds = 0;
    Widget row(_Row item) => LWatch(() {
          builds++;
          return Text(item.status(), textDirection: TextDirection.ltr);
        });

    await tester.pumpWidget(row(first));
    expect(find.text('row 1'), findsOneWidget);
    await tester.pumpWidget(row(second));
    expect(find.text('row 2'), findsOneWidget);
    expect(first.status.hasListener, isFalse);
    expect(second.status.hasListener, isTrue);
    final before = builds;
    first.status.value = 'obsolete';
    await tester.pump();
    expect(builds, before);
    second.status.value = 'updated';
    await tester.pump();
    expect(find.text('updated'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(second.status.hasListener, isFalse);
  });

  testWidgets('conditional reads follow distinct fields with shared metadata',
      (tester) async {
    final scope = Levit.createScope('fields');
    addTearDown(scope.dispose);
    final row = scope.put(() => _Row('primary'));
    await tester.pumpWidget(LWatch(() => Text(
          row.selected() ? row.alternate() : row.status(),
          textDirection: TextDirection.ltr,
        )));
    for (final label in ['status', null, 'changed']) {
      row.status.name = row.alternate.name = label;
      if (label != 'status') row.status.ownerId = row.alternate.ownerId = label;
      row.selected.value = true;
      await tester.pump();
      expect(find.text('alternate'), findsOneWidget);
      expect(row.status.hasListener, isFalse);
      expect(row.alternate.hasListener, isTrue);
      row.selected.value = false;
      await tester.pump();
      expect(find.text('primary'), findsOneWidget);
      expect(row.alternate.hasListener, isFalse);
      expect(row.status.hasListener, isTrue);
    }
    await tester.pumpWidget(const SizedBox.shrink());
    expect(row.selected.hasListener, isFalse);
    expect(row.status.hasListener, isFalse);
  });
}
