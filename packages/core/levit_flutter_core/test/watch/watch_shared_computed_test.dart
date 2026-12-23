import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter_core/levit_flutter_core.dart';

void main() {
  testWidgets('watches share one run of an unobserved computed value',
      (tester) async {
    final items = [3, 1, 2].lx;
    addTearDown(() => unawaited(items.close()));
    var runs = 0;
    final sorted = LxComputed(() {
      runs++;
      return items.isEmpty ? const <int>[] : (items.toList()..sort());
    });

    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: Column(children: [
        LWatch(() => Text('${sorted.value.length} items')),
        LWatch(() => Text('${sorted.value.first} to ${sorted.value.last}')),
      ]),
    ));
    expect(find.text('1 to 3'), findsOneWidget);

    runs = 0;
    items.add(9);
    await tester.pump();

    expect(find.text('4 items'), findsOneWidget);
    expect(find.text('1 to 9'), findsOneWidget);
    expect(runs, 1);
  });
}
