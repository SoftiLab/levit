import 'dart:convert';
import 'dart:io';

import 'package:levit/levit.dart';
import 'package:levit/tasks.dart';
import 'package:levit_devtools/levit_devtools.dart';
import 'package:levit_monitor/levit_monitor.dart';

class ReportController extends LevitController with LevitTasksMixin {
  Future<void> prepare() => runJoin<void>('prepare-report', (task) async {
        task.reportProgress(0.5);
        await Future<void>.delayed(const Duration(milliseconds: 250));
        task.throwIfCancelled();
        task.reportProgress(1);
      });
}

Future<void> main() async {
  Levit.enableAutoLinking();
  const inspect = !bool.fromEnvironment('dart.vm.product');
  if (inspect) {
    await LevitDevTools.attach();
    LevitTaskTelemetry.attach(emit: LevitMonitor.emitCustomEvent);
  }
  try {
    await Levit.runInScope(() async {
      await Levit.put(ReportController.new).prepare();
      if (inspect && stdin.hasTerminal) {
        stdout.writeln(
            'Open the Levit DevTools Tasks tab and select prepare-report. Press Enter to exit.');
        await stdin
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .take(1)
            .drain<void>();
      }
    });
  } finally {
    if (inspect) {
      LevitTaskTelemetry.detach();
      await LevitDevTools.detach();
    }
  }
}
