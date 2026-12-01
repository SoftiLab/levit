import 'dart:io';
import 'dart:typed_data';
import 'package:field_desk/photos/native_images.dart';
import 'package:levit_flutter/tasks.dart';
import 'package:levit_monitor/levit_monitor.dart';
import 'package:field_desk/photos/gallery.dart';
import 'photo_fixture.dart';
import 'package:field_desk/main.dart' as app;
import 'package:field_desk/data/work_order.dart';
import 'package:field_desk/inspection/editor.dart';
import 'package:field_desk/workspace/workspace.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter/levit_flutter.dart';

// Hold uploads inside their native workers while the external inspectors attach.
Future<Uint8List?> inspectResize(
  (Uint8List, int) input,
  LevitIsolateTaskContext ctx,
) async {
  if (input.$2 == 2048) {
    final client = HttpClient();
    try {
      final uri = Uri.parse(
        "${const String.fromEnvironment('INSPECTION_GATE')}/worker-${ctx.taskId}",
      );
      final response = await (await client.getUrl(uri)).close();
      await response.drain<void>();
      if (response.statusCode != 200) throw StateError('Worker gate failed');
    } finally {
      client.close(force: true);
    }
  }
  return renderPhoto(input, ctx);
}

Future<void> main() async {
  debugPrint('Field Desk driver starting');
  await app.startFieldDesk(
    createResizer: () => PhotoResizer(render: inspectResize),
  );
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
    final files = [
      HeldEvidencePhoto('valve.png'),
      HeldEvidencePhoto('seal.png'),
    ];
    final jobs = editor.photos.enqueue(editor.orderId, files);
    await Future.wait(files.map((file) => file.started.future));
    await gate('reading');
    for (final file in files) {
      file.release.complete();
    }
    for (final job in jobs) {
      final problem = await job.attempt;
      if (problem != null) throw StateError(problem);
    }
    await waitFor(find.byType(PhotoTile));
    await ui.ensureVisible(find.byType(PhotoTile).first);

    await ui.pump(const Duration(milliseconds: 400));
    final mountedThumbnails = find.byType(PhotoTile).evaluate().map((element) {
      final tile = element.widget as PhotoTile;
      final entry = editor.thumbnails.entry(tile.file.id);
      if (!entry.isActive) {
        throw StateError('Mounted tile has no thumbnail subscription');
      }
      return entry.id;
    }).toList();
    if (mountedThumbnails.length != 2) {
      throw StateError('Expected two mounted photos');
    }
    debugPrint('MOUNTED_THUMBNAILS ${mountedThumbnails.join(',')}');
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
        result.first.attachments.map((a) => a.id).join(',') !=
            jobs.map((j) => j.id).join(',') ||
        c.report!.contains('field-desk-private-note')) {
      throw StateError('Export contents differ from the original selection');
    }
    debugPrint('INSPECTION_RUN_FINISHED');
    await gate('timeline');
    for (var i = 0; i < 550; i++) {
      LevitMonitor.log('Field Desk retention check $i');
    }
    await LevitMonitor.flush();
    await gate('timelineRolled');
  } catch (e, st) {
    debugPrint('INSPECTION_DRIVER_FAILED $e\n$st');
  } finally {
    client.close(force: true);
  }
}
