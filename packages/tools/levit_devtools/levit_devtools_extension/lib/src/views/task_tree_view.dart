import 'dart:math' as math;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:levit_flutter/levit_flutter.dart';

import '../controller/explorer_controller.dart';
import '../controller/inspector_session_controller.dart';
import '../controller/task_groups.dart';
import '../controller/tasks_controller.dart';
import 'inspector_widgets.dart';
import 'timeline_view.dart';

class TaskTreeView extends StatelessWidget {
  const TaskTreeView({super.key});

  @override
  Widget build(BuildContext context) {
    final tasks = context.levit.find<TasksController>();

    return LWatch(() {
      if (!tasks.hasTaskData) {
        return const Center(
          child: Padding(
            padding: panePadding,
            child: Text(
              'No task telemetry recorded. Attach LevitTaskTelemetry to forward transitions, or publish a task group tree.',
            ),
          ),
        );
      }
      return const _TaskTreeBody();
    });
  }
}

class _TaskTreeBody extends StatelessWidget {
  const _TaskTreeBody();

  @override
  Widget build(BuildContext context) {
    final tasks = context.levit.find<TasksController>();
    return LayoutBuilder(
      builder: (context, bounds) {
        final narrow = bounds.maxWidth < 650;
        return LWatch(() {
          final currentGroupKey = tasks.groupSelection();
          final executionId = tasks.executionSelection();
          final backToList = narrow && executionId != null;
          return InspectorSplit(
            list: const _TaskGroupsRail(),
            showDetail: currentGroupKey != null,
            backLabel: backToList ? 'Executions' : 'Task groups',
            back: () {
              if (backToList) {
                tasks.selectExecution(null);
              } else {
                tasks.openGroup(null);
              }
            },
            detail: _GroupPaneSlot(narrow: narrow),
          );
        });
      },
    );
  }
}

class _TaskGroupsRail extends StatelessWidget {
  const _TaskGroupsRail();

  @override
  Widget build(BuildContext context) {
    final tasks = context.levit.find<TasksController>();
    return LWatch(() {
      final groups = tasks.taskGroups;
      final selectedGroup = tasks.selectedGroup;
      return ListView(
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
                selected: g.key == selectedGroup?.key,
                leading: const Icon(Icons.folder_outlined, size: 18),
                contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                title: Text(
                  g.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: switch (g.ownerLabel) {
                  final String owner => Text(
                      owner,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  null => null,
                },
                trailing: g.running == 0
                    ? null
                    : Tooltip(
                        message: 'Running executions',
                        child: Text('${g.running}'),
                      ),
                onTap: () => tasks.openGroup(g.key),
              ),
            ),
        ],
      );
    });
  }
}

class _GroupPaneSlot extends StatelessWidget {
  const _GroupPaneSlot({required this.narrow});
  final bool narrow;

  @override
  Widget build(BuildContext context) {
    final tasks = context.levit.find<TasksController>();
    return LWatch(() {
      final group = tasks.selectedGroup;
      if (group == null) {
        return const Center(
          child: Text('This task group is no longer in retained telemetry.'),
        );
      }
      return _GroupPane(group, narrow: narrow);
    });
  }
}

class _GroupPane extends StatelessWidget {
  const _GroupPane(this.group, {required this.narrow});
  final InspectedTaskGroup group;
  final bool narrow;

  @override
  Widget build(BuildContext context) {
    final tasks = context.levit.find<TasksController>();

    return LayoutBuilder(
      builder: (context, bounds) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: bounds.maxHeight * .36),
            child: SingleChildScrollView(child: _GroupSummary(group)),
          ),
          const Divider(height: 1),
          Expanded(
            child: LWatch.value<String?>(
              tasks.executionSelection,
              (selected) => narrow
                  ? (selected == null
                      ? _ExecutionList(group)
                      : const _ExecutionDetailSlot())
                  : InspectorSplit(
                      list: _ExecutionList(group),
                      detail: const _ExecutionDetailSlot(),
                      showDetail: selected != null,
                      backLabel: 'Executions',
                      back: () => tasks.selectExecution(null),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _GroupSummary extends StatelessWidget {
  const _GroupSummary(this.group);
  final InspectedTaskGroup group;

  @override
  Widget build(BuildContext context) {
    final session = context.levit.find<InspectorSessionController>();
    final explorer = context.levit.find<ExplorerController>();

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
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    group.name,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
              ),
              if (tree != null)
                IconButton(
                  tooltip: 'Group snapshot',
                  icon: const Icon(Icons.data_object),
                  onPressed: () => showLevitDialog<void>(
                    context: context,
                    builder: (dialogContext) => AlertDialog(
                      title: const Text('Group snapshot'),
                      content: SingleChildScrollView(child: JsonPayload(tree)),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(dialogContext),
                          child: const Text('Close'),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          Wrap(
            spacing: 16,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (status != null) Text('$status'),
              if (owner != null)
                LWatch(() {
                  if (session.explorer.objects
                      .containsKey('registration:$owner')) {
                    return TextButton(
                      onPressed: () =>
                          explorer.openObject('registration:$owner'),
                      child: Text('Inspect owner · $owner'),
                    );
                  }
                  return Text(owner, style: mono);
                }),
              if (group.key.id != null && group.name != group.key.id)
                Text(group.key.id!, style: mono),
              Text('${group.running} running'),
              Text('${group.queued} queued'),
              Text(
                '${group.executions.length} ${group.executions.length == 1 ? 'execution' : 'executions'}',
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ExecutionList extends StatelessWidget {
  const _ExecutionList(this.group);
  final InspectedTaskGroup group;

  @override
  Widget build(BuildContext context) {
    final session = context.levit.find<InspectorSessionController>();
    final tasks = context.levit.find<TasksController>();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
          child: Row(
            children: [
              Text('Executions', style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(width: 12),
              Expanded(
                child: LWatch(() {
                  final filter = tasks.statusFilter();
                  final statuses = tasks.visibleExecutions.statuses;
                  return DropdownButton<String>(
                    isExpanded: true,
                    isDense: true,
                    value: filter ?? '',
                    items: [
                      const DropdownMenuItem(
                        value: '',
                        child: Text('All statuses'),
                      ),
                      for (final s in statuses)
                        DropdownMenuItem(value: s, child: Text(s)),
                    ],
                    onChanged: tasks.setStatusFilter,
                  );
                }),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: LWatch(() {
            final data = tasks.visibleExecutions;
            final filter = tasks.statusFilter();
            final selected = tasks.executionSelection();
            final visible = data.visible;
            if (visible.isEmpty) {
              return Center(
                child: Text(
                  filter == null
                      ? 'No executions recorded for this group.'
                      : 'No executions with this status.',
                ),
              );
            }
            return ListView.builder(
              key: PageStorageKey(group.key),
              itemCount: visible.length,
              itemBuilder: (context, i) {
                final e = visible[i];
                final active =
                    session.snapshot.activeIsolates.containsKey(e.id);
                final progress = e.progress;
                return ListTile(
                  key: ValueKey(e.id),
                  dense: true,
                  selected: e.id == selected,
                  title: Row(
                    children: [
                      Expanded(
                        child: Text(
                          e.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 6),
                      StatusPill(
                        e.status,
                        color: taskStatusColor(context, e.status),
                      ),
                    ],
                  ),
                  subtitle: [
                    if (progress != null) '${(progress * 100).round()}%',
                    if (active) 'Isolate active',
                    if (data.repeatedNames.contains(e.name)) e.id,
                  ].isEmpty
                      ? null
                      : Text(
                          [
                            if (progress != null)
                              '${(progress * 100).round()}%',
                            if (active) 'Isolate active',
                            if (data.repeatedNames.contains(e.name)) e.id,
                          ].join(' · '),
                        ),
                  onTap: () => tasks.openExecution(group.key, e.id),
                );
              },
            );
          }),
        ),
      ],
    );
  }
}

class _ExecutionDetailSlot extends StatelessWidget {
  const _ExecutionDetailSlot();

  @override
  Widget build(BuildContext context) {
    final tasks = context.levit.find<TasksController>();
    return LWatch(() {
      final selected = tasks.executionSelection();
      final execution = tasks.selectedExecution;
      if (execution == null) {
        return Center(
          child: Text(
            selected == null
                ? 'Select an execution to inspect.'
                : 'This execution is no longer in retained telemetry.',
          ),
        );
      }
      return _ExecutionDetail(execution);
    });
  }
}

class _ExecutionDetail extends StatelessWidget {
  const _ExecutionDetail(this.execution);
  final InspectedExecution execution;

  @override
  Widget build(BuildContext context) {
    final session = context.levit.find<InspectorSessionController>();
    final last = execution.fields;
    final history = execution.history;
    final isolate = session.snapshot.activeIsolates[execution.id];
    return ListView(
      key: PageStorageKey(('execution', execution.id)),
      padding: panePadding,
      children: [
        Row(
          children: [
            Expanded(
              child: Semantics(
                header: true,
                container: true,
                child: Text(
                  execution.name,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
            ),
            const SizedBox(width: 8),
            StatusPill(
              execution.status,
              color: taskStatusColor(context, execution.status),
            ),
          ],
        ),
        if (execution.progress case final num progress) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: progress.toDouble().clamp(0.0, 1.0),
                    minHeight: 6,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Text('${(progress * 100).round()}%', style: mono),
            ],
          ),
        ],
        const SizedBox(height: 12),
        Panel(
          FactList({
            'Execution ID': execution.id,
            if (history.isNotEmpty) ...{
              'Isolate': isolate != null
                  ? "Active · step ${isolate.data['attributes']['isolateStep']}"
                  : session.snapshot.supportsIsolateActivity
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
                'Progress': progress,
            },
          }),
        ),
        const SectionTitle('Task history'),
        if (history.isEmpty)
          const Text(
            'Only a group snapshot is available. No retained task transitions.',
          )
        else if (history.first.data['attributes']['transition'] != 'queued')
          const Text('Earlier transitions are outside the retained history.'),
        for (final e in history.reversed)
          EventRow(e, summary: session.summarizeEvent(e)),
      ],
    );
  }
}
