import 'package:flutter/material.dart';
import 'package:levit_flutter/levit_flutter.dart';
import 'package:levit_monitor/spi.dart';
import '../controller/inspector_controller.dart';
import 'inspector_widgets.dart';
import 'timeline_view.dart';

class TaskTreeView extends LView<LevitInspectorController> {
  const TaskTreeView({super.key});
  static Map attributes(LevitEventEnvelope e) => e.data['attributes'] as Map;
  static String status(LevitEventEnvelope e) =>
      '${attributes(e)['outcome'] ?? attributes(e)['phase'] ?? attributes(e)['transition']}';
  @override
  Widget buildView(BuildContext context, LevitInspectorController c) {
    final jobs = c.executions;
    final trees = c.sortedTaskTrees;
    if (jobs.isEmpty && trees.isEmpty) {
      return const Center(
          child: Padding(
              padding: panePadding,
              child: Text(
                  'No task telemetry recorded. Attach LevitTaskTelemetry to forward transitions, or publish a task group tree.')));
    }
    final filter = c.taskStatus();
    final statuses = jobs.values.map((h) => status(h.last)).toSet();
    final visible = jobs.entries
        .where((e) => filter == null || status(e.value.last) == filter)
        .toList()
        .reversed
        .toList();
    final selected = c.taskSelection();
    final tree = trees.where((t) => 'tree:${t.key}' == selected).firstOrNull ??
        (visible.isEmpty && filter == null ? trees.firstOrNull : null);
    final active = visible.where((e) => e.key == selected).firstOrNull ??
        visible.firstOrNull;
    final history = active?.value ?? const <LevitEventEnvelope>[];
    final last = history.isEmpty ? const {} : attributes(history.last);
    final owner = tree?.key ?? last['ownerPath'];
    final groups = <String, List<MapEntry<String, List<LevitEventEnvelope>>>>{};
    for (final e in visible) {
      final a = attributes(e.value.last);
      (groups['${a['groupId'] ?? a['ownerPath'] ?? 'Ungrouped'}'] ??= [])
          .add(e);
    }
    return InspectorSplit(
        showDetail: selected != null,
        back: () => c.taskSelection.value = null,
        list: ListView(padding: panePadding, children: [
          Text('Tasks', style: Theme.of(context).textTheme.titleLarge),
          DropdownButton<String>(
              isExpanded: true,
              value: filter ?? '',
              items: [
                const DropdownMenuItem(value: '', child: Text('All statuses')),
                for (final s in {...statuses, if (filter != null) filter})
                  DropdownMenuItem(value: s, child: Text(s))
              ],
              onChanged: (v) {
                c.taskStatus.value = v == '' ? null : v;
                c.taskSelection.value = null;
              }),
          for (final group in groups.entries) ...[
            SectionTitle(group.key),
            for (final e in group.value)
              ListTile(
                  dense: true,
                  selected: tree == null && active?.key == e.key,
                  title: Text('${attributes(e.value.last)['taskId']}'),
                  subtitle: Text(status(e.value.last)),
                  onTap: () => c.taskSelection.value = e.key)
          ],
          if (trees.isNotEmpty) ...[
            const SectionTitle('Group snapshots'),
            for (final t in trees)
              ListTile(
                  dense: true,
                  title: Text(t.key),
                  subtitle: Text(
                      '${(t.value['tasks'] as List?)?.length ?? 0} tasks · ${t.value['status'] ?? 'active'}'),
                  selected: tree?.key == t.key,
                  onTap: () => c.taskSelection.value = 'tree:${t.key}')
          ],
        ]),
        detail: ListView(padding: panePadding, children: [
          if (tree != null) ...[
            Text(tree.key, style: Theme.of(context).textTheme.headlineSmall),
            if (jobs.isEmpty)
              const Text(
                  'Only group snapshots are available. No retained task transitions.'),
            const SizedBox(height: 12),
            Panel(FactList({
              'Status': tree.value['status'],
              if (tree.value['runningCount'] != null)
                'Running': tree.value['runningCount'],
              if (tree.value['pendingCount'] != null)
                'Pending': tree.value['pendingCount'],
              'Tasks': (tree.value['tasks'] as List?)?.length ?? 0
            })),
            const SectionTitle('Raw task tree'),
            Panel(JsonPayload(tree.value))
          ] else if (active != null) ...[
            Text('${last['taskId']}',
                style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 12),
            Panel(FactList({
              'Execution ID': active.key,
              'Status': status(history.last),
              'Group': last['groupId'],
              'Attempt': last['attempt'],
              'Retry limit': last['maxRetries'],
              'Queued at': last['queuedAt'],
              if (last['startedAt'] != null) 'Started at': last['startedAt'],
              if (last['finishedAt'] != null) 'Finished at': last['finishedAt'],
              if (last['queueDurationUs'] != null)
                'Queue duration (µs)': last['queueDurationUs'],
              if (last['runDurationUs'] != null)
                'Run duration (µs)': last['runDurationUs'],
              if (last['progress'] != null) 'Progress': last['progress']
            })),
            if (attributes(history.first)['transition'] != 'queued')
              const Text(
                  'Earlier transitions are outside the retained history.'),
          ] else
            const Text('No tasks with this status.'),
          if (owner != null &&
              c.explorer.objects.containsKey('registration:$owner'))
            Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                    onPressed: () => c.openObject('registration:$owner'),
                    child: Text('Inspect owner · $owner'))),
          if (tree == null && history.isNotEmpty) ...[
            const SectionTitle('Task history'),
            for (final e in history.reversed)
              EventRow(e, summary: c.summarizeEvent(e))
          ]
        ]));
  }
}
