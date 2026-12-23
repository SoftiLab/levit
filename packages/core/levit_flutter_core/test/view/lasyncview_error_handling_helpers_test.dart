// ignore: deprecated_member_use
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter_core/levit_flutter_core.dart';

void main() {
  testWidgets('LAsyncView error handling and build helpers', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: LAsyncView<String>(
          resolver: (context) async => throw Exception('View Error'),
          builder: (context, value) => Text(value),
          error: (context, err) => Text('Custom Error: $err'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Custom Error'), findsOneWidget);
    expect(tester.takeException(), isException);
  });

  testWidgets('LAsyncView does not report a failure it no longer shows', (
    tester,
  ) async {
    final obsolete = Completer<String>();
    Widget build(int id) => MaterialApp(
          home: LAsyncView<String>(
            args: [id],
            resolver: (_) => id == 1 ? obsolete.future : Future.value('done'),
            builder: (context, value) => Text(value),
          ),
        );
    await tester.pumpWidget(build(1));
    await tester.pumpWidget(build(2));
    obsolete.completeError(StateError('obsolete'));
    await tester.pumpAndSettle();
    expect(find.text('done'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
