import 'dart:io';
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

    final first = find.text(seedOrders.first.title);
    await wait(first);
    if (find.text('Debug lab').evaluate().isNotEmpty) {
      throw StateError('Debug lab in release');
    }
    await ui.tap(first);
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
      await repo.delete(seedOrders.last.id);
    } else {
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
