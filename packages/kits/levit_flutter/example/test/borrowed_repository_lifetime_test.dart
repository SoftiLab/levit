// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter/levit_flutter.dart';
import 'package:levit_flutter_example/borrowed_repository.dart';

class RecordingRepository extends OrdersRepository {
  int disposals = 0;

  @override
  void dispose() {
    disposals++;
    super.dispose();
  }
}

void main() {
  testWidgets(
      'leaving orders keeps the host repository usable until host teardown', (
    tester,
  ) async {
    Levit.enableAutoLinking();
    addTearDown(Levit.disableAutoLinking);
    final repository = RecordingRepository();
    await tester.pumpWidget(
        MaterialApp(home: OrdersHome(createRepository: () => repository)));
    await tester.tap(find.text('Open orders'));
    await tester.pumpAndSettle();

    final order = find.text('Inspect the pump');
    expect(order, findsOneWidget);
    final controller = tester.element(order).levit.find<OrdersController>();
    expect(controller.repository, same(repository));

    await tester.pageBack();
    await tester.pumpAndSettle();
    await controller.disposed;
    expect(controller.isClosed, isTrue);
    expect(repository.disposals, 0);
    expect(repository.nextOrder, 'Inspect the pump');

    await tester.pumpWidget(const SizedBox.shrink());
    expect(repository.disposals, 1);
  });
}
