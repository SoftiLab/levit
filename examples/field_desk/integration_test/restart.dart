import 'dart:io';
import 'photo_fixture.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:field_desk/main.dart';
import 'package:field_desk/data/native.dart';
import 'package:field_desk/data/work_order.dart';
import 'package:field_desk/inspection/editor.dart';
import 'package:levit_flutter/levit_flutter.dart';

/// Launched twice by the native restart check, against the same Application Support database.
Future<void> main() async {
  try {
    WidgetsFlutterBinding.ensureInitialized();
    Levit.enableAutoLinking();
    final name = Platform.environment['FIELD_DESK_RESTART_DB']!;
    final writer = Platform.environment['FIELD_DESK_RESTART_STAGE'] == 'write';
    final repo = await openWorkspace(name: name);
    runApp(FieldDesk(open: () async => repo));
    final ui = LiveWidgetController(WidgetsBinding.instance);
    await ui.pump();
    Future<void> wait(Finder f) async {
      final until = DateTime.now().add(const Duration(seconds: 15));
      while (f.evaluate().isEmpty) {
        if (DateTime.now().isAfter(until)) throw StateError('Missing $f');
        await ui.pump(const Duration(milliseconds: 50));
      }
    }

    Future<void> tap(Finder target) async {
      await wait(target.hitTestable());
      await ui.tap(target.hitTestable());
      await ui.pump(const Duration(milliseconds: 400));
    }

    final first = find.text(seedOrders.first.title);
    await wait(first);
    if (find.text('Debug lab').evaluate().isNotEmpty) {
      throw StateError('Debug lab in release');
    }
    await tap(first);
    await wait(find.text('Inspection result'));
    final editor = find
        .text('Inspection result')
        .evaluate()
        .single
        .levit
        .find<InspectionController>();
    if (writer) {
      editor.changed(
        result: 'Restart inspection',
        note: 'Retained across restart',
      );
      await editor.flush();
      final held = HeldEvidencePhoto('pump.png');
      final jobs = editor.photos.enqueue(editor.orderId, [
        held,
        evidencePhoto('meter.png'),
      ]);
      await held.started.future;
      await tap(find.byTooltip('Back'));
      await wait(find.text(seedOrders[1].title));
      await tap(find.text(seedOrders[1].title));
      await wait(find.text('Inspection · ${seedOrders[1].id}'));
      if (!editor.isClosed) {
        throw StateError('First inspection is still mounted');
      }
      held.release.complete();
      for (final job in jobs) {
        final problem = await job.attempt;
        if (problem != null) throw StateError(problem);
      }
      if ((await repo.filesFor([seedOrders[1].id])).values.single.isNotEmpty) {
        throw StateError('Photo followed navigation to the other order');
      }
      await repo.delete(seedOrders.last.id);
    } else {
      final files = (await repo.filesFor([editor.orderId])).values.single;
      final report = await repo.reportOrder(editor.orderId, {
        for (final f in files) f.id: f.name,
      });
      if (report.attachments.map((a) => a.name).join(',') !=
              'pump.jpg,meter.jpg' ||
          report.attachments.any((a) => !a.content.startsWith('/9j/'))) {
        throw StateError('Lost optimized evidence');
      }
      if (editor.draft().result != 'Restart inspection' ||
          editor.privateNote() != 'Retained across restart') {
        throw StateError('Lost draft');
      }
      if ((await repo.watchOrders().first).any(
        (o) => o.id == seedOrders.last.id,
      )) {
        throw StateError('Seed resurrected');
      }
    }
    stdout.writeln('PASS native restart ${writer ? 'write' : 'read'}');
    exit(0);
  } catch (e, st) {
    stderr.writeln('$e\n$st');
    exit(1);
  }
}
