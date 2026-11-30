import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:levit_flutter/levit_flutter.dart';

import '../controller/inspector_controller.dart';
import '../controller/task_groups.dart';
import 'inspector_widgets.dart';
import 'timeline_view.dart';

class TaskTreeView extends LView<LevitInspectorController> {
  const TaskTreeView({super.key});

  @override
  Widget buildView(BuildContext context, LevitInspectorController c) {
    final groups = c.taskGroups;
    final groupKey = c.taskGroupSelection();
    final executionId = c.taskSelection();
    if (groups.rows.isEmpty && groupKey == null) {
      return const Center(
          child: Padding(
              padding: panePadding,
              child: Text(
                  'No task telemetry recorded. Attach LevitTaskTelemetry to forward transitions, or publish a task group tree.')));
    }
    final group =
        groupKey == null ? groups.rows.first.$1 : groups.byKey[groupKey];
    final rail = ListView(
        key: const PageStorageKey('task-groups'),
        padding: const EdgeInsets.all(12),
        children: [
          const SectionTitle('Task groups'),
          for (final (g, depth) in groups.rows)
            Padding(
              padding: EdgeInsets.only(left: math.min(depth, 4) * 12.0),
              child: ListTile(
                key: ValueKey(g.key),
                dense: true,
                selected: g.key == group?.key,
                leading: const Icon(Icons.folder_outlined, size: 18),
                contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                title:
                    Text(g.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: switch (g.ownerLabel) {
                  final String owner =>
                    Text(owner, maxLines: 1, overflow: TextOverflow.ellipsis),
                  null => null,
                },
                trailing: g.running == 0
                    ? null
                    : Tooltip(
                        message: 'Running executions',
                        child: Text('${g.running}')),
                onTap: () => c.openTaskGroup(g.key),
              ),
            ),
        ]);
    return LayoutBuilder(builder: (context, bounds) {
      final narrow = bounds.maxWidth < 650;
      final backToList = narrow && executionId != null;
      return InspectorSplit(
        list: rail,
        showDetail: groupKey != null,
        backLabel: backToList ? 'Executions' : 'Task groups',
        back: () {
          if (backToList) {
            c.selectExecution(null);
          } else {
            c.openTaskGroup(null);
          }
        },
        detail: group == null
            ? const Center(
                child:
                    Text('This task group is no longer in retained telemetry.'))
            : _GroupPane(group, narrow: narrow),
      );
    });
  }
}

class _GroupPane extends LView<LevitInspectorController> {
  const _GroupPane(this.group, {required this.narrow});
  final InspectedTaskGroup group;
  final bool narrow;

  @override
  Widget buildView(BuildContext context, LevitInspectorController c) {
    final selected = c.taskSelection();
    final execution = group.executions[selected];
    final list = _ExecutionList(group);
    final detail = execution != null
        ? _ExecutionDetail(execution)
        : Center(
            child: Text(selected == null
                ? 'Select an execution to inspect.'
                : 'This execution is no longer in retained telemetry.'));
    return LayoutBuilder(
        builder: (context, bounds) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ConstrainedBox(
                  constraints:
                      BoxConstraints(maxHeight: bounds.maxHeight * .36),
                  child: SingleChildScrollView(child: _GroupSummary(group)),
                ),
                const Divider(height: 1),
                Expanded(
                    child: narrow
                        ? (selected == null ? list : detail)
                        : InspectorSplit(
                            list: list,
                            detail: detail,
                            showDetail: selected != null,
                            backLabel: 'Executions',
                            back: () => c.selectExecution(null))),
              ],
            ));
  }
}

class _GroupSummary extends LView<LevitInspectorController> {
  const _GroupSummary(this.group);
  final InspectedTaskGroup group;

  @override
  Widget buildView(BuildContext context, LevitInspectorController c) {
    final owner = group.ownerLabel;
    final tree = group.snapshot;
    final status = tree?['status'] ??
        (tree?['isComplete'] == true
            ? 'Complete'
            : tree?['isClosing'] == true
                ? 'Closing'
                : tree?['isClosing'] == false
                    ? 'Open'
                    : null);
    return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
                child: Semantics(
                    header: true,
                    child: Text(group.name,
                        style: Theme.of(context).textTheme.titleLarge))),
            if (tree != null)
              IconButton(
                  tooltip: 'Group snapshot',
                  icon: const Icon(Icons.data_object),
                  onPressed: () => showDialog<void>(
                      context: context,
                      builder: (context) => AlertDialog(
                            title: const Text('Group snapshot'),
                            content:
                                SingleChildScrollView(child: JsonPayload(tree)),
                            actions: [
                              TextButton(
                                  onPressed: () => Navigator.pop(context),
                                  child: const Text('Close'))
                            ],
                          ))),
          ]),
          Wrap(
              spacing: 16,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (status != null) Text('$status'),
                if (owner != null)
                  if (c.explorer.objects.containsKey('registration:$owner'))
                    TextButton(
                        onPressed: () => c.openObject('registration:$owner'),
                        child: Text('Inspect owner · $owner'))
                  else
                    Text(owner, style: mono),
                if (group.key.id != null && group.name != group.key.id)
                  Text(group.key.id!, style: mono),
                Text('${group.running} running'),
                Text('${group.queued} queued'),
                Text(
                    '${group.executions.length} ${group.executions.length == 1 ? 'execution' : 'executions'}'),
              ]),
        ]));
  }
}

class _ExecutionList extends LView<LevitInspectorController> {
  const _ExecutionList(this.group);
  final InspectedTaskGroup group;

  @override
  Widget buildView(BuildContext context, LevitInspectorController c) {
    final filter = c.taskStatus();
    final selected = c.taskSelection();
    final all = group.executions.values;
    final visible = all
        .where((e) => filter == null || e.status == filter)
        .toList()
        .reversed
        .toList();
    final statuses = {for (final e in all) e.status, if (filter != null) filter}
        .toList()
      ..sort();
    final names = <String>{}, repeated = <String>{};
    for (final e in all) {
      if (!names.add(e.name)) repeated.add(e.name);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
          child: Row(children: [
            Text('Executions', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(width: 12),
            Expanded(
                child: DropdownButton<String>(
              isExpanded: true,
              isDense: true,
              value: filter ?? '',
              items: [
                const DropdownMenuItem(value: '', child: Text('All statuses')),
                for (final s in statuses)
                  DropdownMenuItem(value: s, child: Text(s))
              ],
              onChanged: (v) => c.taskStatus.value = v == '' ? null : v,
            )),
          ])),
      const Divider(height: 1),
      Expanded(
          child: visible.isEmpty
              ? Center(
                  child: Text(filter == null
                      ? 'No executions recorded for this group.'
                      : 'No executions with this status.'))
              : ListView.builder(
                  key: PageStorageKey(group.key),
                  itemCount: visible.length,
                  itemBuilder: (context, i) {
                    final e = visible[i];
                    final active = c.snapshot.activeIsolates.containsKey(e.id);
                    final progress = e.progress;
                    return ListTile(
                      key: ValueKey(e.id),
                      dense: true,
                      selected: e.id == selected,
                      title: Text(e.name,
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text([
                        e.status,
                        if (progress != null) '${(progress * 100).round()}%',
                        if (active) 'Isolate active',
                        if (repeated.contains(e.name)) e.id,
                      ].join(' · ')),
                      onTap: () => c.openExecution(group.key, e.id),
                    );
                  })),
    ]);
  }
}

class _ExecutionDetail extends LView<LevitInspectorController> {
  const _ExecutionDetail(this.execution);
  final InspectedExecution execution;

  @override
  Widget buildView(BuildContext context, LevitInspectorController c) {
    final last = execution.fields;
    final history = execution.history;
    final isolate = c.snapshot.activeIsolates[execution.id];
    return ListView(
        key: PageStorageKey(('execution', execution.id)),
        padding: panePadding,
        children: [
          Semantics(
              header: true,
              container: true,
              child: Text(execution.name,
                  style: Theme.of(context).textTheme.titleLarge)),
          const SizedBox(height: 12),
          Panel(FactList({
            'Execution ID': execution.id,
            'Status': execution.status,
            if (history.isNotEmpty) ...{
              'Isolate': isolate != null
                  ? "Active · step ${isolate.data['attributes']['isolateStep']}"
                  : c.snapshot.supportsIsolateActivity
                      ? 'Inactive'
                      : 'Telemetry unavailable',
              'Attempt': last['attempt'],
              'Retry limit': last['maxRetries'],
              'Queued at': last['queuedAt'],
              if (last['startedAt'] != null) 'Started at': last['startedAt'],
              if (last['finishedAt'] != null) 'Finished at': last['finishedAt'],
              if (last['queueDurationUs'] != null)
                'Queue duration (µs)': last['queueDurationUs'],
              if (last['runDurationUs'] != null)
                'Run duration (µs)': last['runDurationUs'],
              if (execution.progress case final num progress)
                'Progress': progress
            }
          })),
          const SectionTitle('Task history'),
          if (history.isEmpty)
            const Text(
                'Only a group snapshot is available. No retained task transitions.')
          else if (history.first.data['attributes']['transition'] != 'queued')
            const Text('Earlier transitions are outside the retained history.'),
          for (final e in history.reversed)
            EventRow(e, summary: c.summarizeEvent(e)),
        ]);
  }
}
