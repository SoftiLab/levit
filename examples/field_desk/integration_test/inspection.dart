import 'dart:io';
import 'package:field_desk/main.dart' as app;
import 'package:field_desk/data/work_order.dart';
import 'package:field_desk/inspection/editor.dart';
import 'package:field_desk/workspace/workspace.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter/levit_flutter.dart';

Future<void> main() async {
  debugPrint('Field Desk driver starting');
  await app.main();
  debugPrint('Field Desk attached');
  final ui = LiveWidgetController(WidgetsBinding.instance);
  await ui.pump();
  final client = HttpClient();
  Future<void> waitFor(Finder finder) async {
    final end = DateTime.now().add(const Duration(seconds: 25));
    while (finder.evaluate().isEmpty) {
      if (DateTime.now().isAfter(end)) throw StateError('Missing $finder');
      await ui.pump(const Duration(milliseconds: 40));
    }
  }

  Future<void> tap(Finder finder) async {
    debugPrint('Locating $finder');
    await waitFor(finder);
    await ui.ensureVisible(finder);
    await ui.tap(finder);
    await ui.pump(const Duration(milliseconds: 400));
  }

  Future<void> gate(String step) async {
    final uri = Uri.parse(
      '${const String.fromEnvironment('INSPECTION_GATE')}/$step',
    );
    final res = await (await client.getUrl(uri)).close();
    await res.drain<void>();
    if (res.statusCode != 200) throw StateError('Inspector gate $step');
  }

  try {
    await tap(find.text('Debug lab'));
    await tap(find.text('Record redacted diagnostic'));
    await tap(find.text('Retry next export'));
    await tap(find.text('Hold export after first order'));
    await tap(find.text('Done'));
    await tap(find.text(seedOrders.first.title));
    await waitFor(find.text('Inspection result'));
    final element = find.text('Inspection result').evaluate().single;
    final editor = element.levit.find<InspectionController>();
    editor.changed(
      result: 'Checked by field inspector',
      note: 'field-desk-private-note',
    );
    await editor.flush();
    await ui.pump(const Duration(milliseconds: 400));
    await gate('editor');
    await tap(find.byTooltip('Back'));
    await tap(find.text('Reports'));
    await tap(find.text(seedOrders[0].title));
    await tap(find.text(seedOrders[1].title));
    final c = find
        .text('Prepare report')
        .evaluate()
        .single
        .levit
        .find<WorkspaceController>();
    await gate('armed');
    await tap(find.text('Prepare report'));
    await waitFor(find.byType(LinearProgressIndicator));
    await tap(find.text(seedOrders[2].title));
    await gate('midway');
    await tap(find.text('Debug lab'));
    await tap(find.text('Release export'));
    await tap(find.text('Done'));
    await waitFor(find.text('Report ready'));
    final result = decodeReport(c.report!);
    if (result.map((o) => o.id).join(',') != 'FD-1042,FD-1043' ||
        result.first.result != 'Checked by field inspector' ||
        c.report!.contains('field-desk-private-note')) {
      throw StateError('Export contents differ from the original selection');
    }
    debugPrint('INSPECTION_RUN_FINISHED');
  } catch (e, st) {
    debugPrint('INSPECTION_DRIVER_FAILED $e\n$st');
  } finally {
    client.close(force: true);
  }
}
