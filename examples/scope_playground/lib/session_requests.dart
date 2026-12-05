// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:levit_flutter/levit_flutter.dart';

/// Lives across child switches. Each visit owns a fresh revision.
class ChildWorkspace extends LevitController with LevitTasksMixin {
  ChildWorkspace(this.fetch);

  final Future<String> Function(String child) fetch;
  final message = 'Select a child'.lx;
  final loading = false.lx;
  int _revision = 0;

  Future<void> visit(String child) async {
    final revision = ++_revision;
    bool current() => !isClosed && revision == _revision;
    message.value = 'Loading $child';
    loading.value = true;

    try {
      // One task key across children. Keep the I/O inside the tracked runner.
      final result = await runLatestOrNull<String>('report', (task) async {
        final String report;
        try {
          report = await fetch(child);
        } on Exception {
          // A late transport exception belongs to the cancelled request.
          // Keep this catch around I/O only so cleanup failures stay visible.
          task.throwIfCancelled();
          rethrow;
        }
        task.throwIfCancelled();
        return report;
      });
      // Cancellation returns null. A completed result can also become stale
      // before the awaiting caller resumes.
      if (current() && result != null) message.value = result;
    } on Exception catch (error) {
      if (current()) message.value = 'Failed to load $child: $error';
    } finally {
      if (current()) loading.value = false;
    }
  }
}

void main() {
  var request = 0;
  Future<String> fetch(String child) async {
    final number = ++request;
    await Future<void>.delayed(Duration(seconds: number == 1 ? 5 : 1));
    return 'Report for $child from request $number';
  }

  runApp(MaterialApp(
    home: LScope.put(
      () => ChildWorkspace(fetch),
      child: Builder(builder: (context) {
        final workspace = context.levit.find<ChildWorkspace>();
        return Scaffold(
          appBar: AppBar(title: const Text('Switch A → B → A')),
          body: Column(children: [
            for (final child in ['A', 'B'])
              FilledButton(
                onPressed: () => workspace.visit(child),
                child: Text(child),
              ),
            LWatch(() => Text(workspace.message())),
            LWatch(() => workspace.loading()
                ? const LinearProgressIndicator()
                : const SizedBox.shrink()),
          ]),
        );
      }),
    ),
  ));
}
