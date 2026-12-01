import 'dart:async';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:levit_flutter/levit_flutter.dart';
import 'package:levit_monitor/levit_monitor.dart';
import '../workspace/workspace.dart';

class ProbeController extends LevitController {
  final value = 0.lx.named('thresholdProbe');
}

class LabController extends LevitController {
  LabController(this.workspace);
  final WorkspaceController workspace;
  final notice = ''.lx;
  bool _replacing = false;
  LevitScope get _owner =>
      scope ?? (throw StateError('The debug workspace has closed'));
  Future<void> recreate() async {
    if (_replacing) return;
    _replacing = true;
    try {
      final target = _owner;
      if (target.isRegisteredLocally<ProbeController>()) {
        await target.delete<ProbeController>();
      }
      target.put(ProbeController.new);
      notice.value = 'Fresh thresholdProbe instance';
    } finally {
      _replacing = false;
    }
  }

  void spike() {
    final probe =
        _owner.findOrNull<ProbeController>() ??
        _owner.put<ProbeController>(ProbeController.new);
    Levit.batch(() {
      probe.value.value = 2;
      probe.value.value = 0;
    });
    notice.value = 'Probe returned to zero';
  }

  void pending() {
    unawaited(
      _owner.trackInitialization(
        Future<void>.delayed(const Duration(seconds: 10)),
      ),
    );
    notice.value = 'Workspace initialization pending for ten seconds';
  }

  void finding() {
    LevitMonitor.log(
      'field-desk-private-diagnostic',
      level: LevitLogLevel.error,
      sensitive: true,
    );
    notice.value = 'Redacted diagnostic recorded';
  }
}

Future<void> openLab(BuildContext context) =>
    showLevitDialog<void>(context: context, builder: (_) => const _LabDialog());

class _LabDialog extends LView<LabController> {
  const _LabDialog();
  @override
  Widget buildView(BuildContext context, LabController c) => AlertDialog(
    title: const Text('Debug lab'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextButton(
            onPressed: () {
              c.workspace.stageRetry();
              c.notice.value = 'Next export will retry once';
            },
            child: const Text('Retry next export'),
          ),
          TextButton(
            onPressed: () {
              c.workspace.holdNext();
              c.notice.value = 'Export will pause after the first order';
            },
            child: const Text('Hold export after first order'),
          ),
          TextButton(
            onPressed: c.workspace.release,
            child: const Text('Release export'),
          ),
          TextButton(
            onPressed: c.workspace.cancel,
            child: const Text('Cancel active export'),
          ),
          TextButton(
            onPressed: c.pending,
            child: const Text('Hold scope initialization'),
          ),
          TextButton(
            onPressed: c.recreate,
            child: const Text('Recreate named probe'),
          ),
          TextButton(
            onPressed: c.spike,
            child: const Text('Cross threshold and return'),
          ),
          TextButton(
            onPressed: c.finding,
            child: const Text('Record redacted diagnostic'),
          ),
          Text(c.notice()),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Done'),
      ),
    ],
  );
}
