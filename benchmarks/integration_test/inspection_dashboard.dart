import 'dart:io';

import 'package:benchmarks/main.dart' as dashboard;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Drives the normal dashboard controls after both inspectors have armed.
Future<void> main() async {
  await dashboard.main();
  final ui = LiveWidgetController(WidgetsBinding.instance);
  final client = HttpClient();
  try {
    final gate = Uri.parse(const String.fromEnvironment('INSPECTION_GATE'));
    final request = await client.getUrl(gate);
    final response = await request.close();
    await response.drain<void>();
    if (response.statusCode != 200) throw StateError('Inspector setup failed');
    Future<void> tap(Finder finder) async {
      await ui.ensureVisible(finder);
      await ui.pump();
      await ui.tap(finder);
      await ui.pump(const Duration(milliseconds: 40));
    }

    await tap(find.text('None').first);
    await tap(find.text('Vanilla'));
    await tap(find.text('None').last);
    await tap(find.text('Fan Out Update'));
    await tap(find.text('Fan In Update'));
    await tap(find.text('Run All Benchmarks'));
    if (find.byType(LinearProgressIndicator).evaluate().isEmpty) {
      throw StateError('Dashboard failed to enter running state');
    }
    await tap(find.text('GetX'));
    while (find.byType(LinearProgressIndicator).evaluate().isNotEmpty) {
      await ui.pump(const Duration(milliseconds: 25));
    }
    debugPrint('INSPECTION_RUN_FINISHED');
  } catch (error, stack) {
    debugPrint('INSPECTION_DRIVER_FAILED $error\n$stack');
  } finally {
    client.close(force: true);
  }
}
