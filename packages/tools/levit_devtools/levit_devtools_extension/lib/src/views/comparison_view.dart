// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:levit_flutter/levit_flutter.dart';
import 'package:levit_monitor/spi.dart';

import '../controller/diagnostics_controller.dart';
import '../controller/explorer_controller.dart';
import '../controller/inspector_navigation_controller.dart';
import '../controller/inspector_session_controller.dart';
import '../controller/tasks_controller.dart';
import 'inspector_widgets.dart';

/// Local controls for a single observation, independent of the live health check.
class ComparisonControls extends StatelessWidget {
  const ComparisonControls({super.key});

  @override
  Widget build(BuildContext context) {
    final diagnostics = context.levit.find<DiagnosticsController>();
    return LWatch(() {
      final seq = diagnostics.baselineSeq;
      final enabled = diagnostics.canObserve;
      final result = diagnostics.comparison;
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const SectionTitle('Snapshot comparison'),
        if (seq == null) ...[
          const Text('Capture before opening a route or starting a task.'),
          OutlinedButton.icon(
            onPressed: enabled ? diagnostics.captureBaseline : null,
            icon: const Icon(Icons.add_a_photo_outlined, size: 16),
            label: const Text('Capture baseline'),
          ),
        ] else ...[
          Text('Baseline #$seq', style: mono),
          Wrap(spacing: 4, children: [
            FilledButton.tonal(
              onPressed: enabled ? diagnostics.compareSnapshot : null,
              child: const Text('Compare'),
            ),
            TextButton(
                onPressed: diagnostics.clearBaseline,
                child: const Text('Clear baseline')),
          ]),
          if (result != null)
            ListTile(
              dense: true,
              selected: diagnostics.findingSelection() ==
                  DiagnosticsController.comparisonSelection,
              title: Text('Report #${result.lastSeq}'),
              subtitle: Text('Lifecycle findings (${result.findings.length})'),
              onTap: () => diagnostics
                  .selectFinding(DiagnosticsController.comparisonSelection),
            ),
        ],
        if (!enabled)
          const Text(
              'Requires a live session. Resume or finish refreshing to compare.'),
      ]);
    });
  }
}

/// A fixed comparison with full counts and expandable, bounded evidence.
class ComparisonDetailPane extends StatelessWidget {
  const ComparisonDetailPane({super.key});

  static const labels = {
    'scopes': 'Scopes',
    'dependencies': 'DI dependencies',
    'registrations': 'Registration slots',
    'factoryInstances': 'Factory instances',
    'pendingInitializations': 'Pending operations',
    'reactives': 'Reactives',
    'listeners': 'Listeners',
    'activeIsolates': 'Active isolates',
  };

  @override
  Widget build(BuildContext context) {
    final diagnostics = context.levit.find<DiagnosticsController>();
    final session = context.levit.find<InspectorSessionController>();
    final theme = Theme.of(context).textTheme;
    return LWatch(() {
      final report = diagnostics.comparison;
      if (report == null) return const SizedBox.shrink();
      return ListView(
        key: ObjectKey(report),
        padding: panePadding,
        children: [
          Text('Snapshot #${report.baselineSeq} → #${report.lastSeq}',
              style: theme.headlineSmall),
          const Text(
              'Compare again after teardown. Changes reflect retained observations and cannot prove a leak.'),
          if (session.droppedEvents() > 0)
            Text(
                'Transport dropped ${session.droppedEvents()} events. Refresh before drawing conclusions.',
                style: TextStyle(color: warningColor(context))),
          if (report.changes.isEmpty && report.findings.isEmpty)
            const SectionTitle('No lifecycle changes observed.'),
          const SizedBox(height: 12),
          Panel(Column(children: [
            for (final entry in report.totals.entries)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(children: [
                  Expanded(child: Text(labels[entry.key] ?? entry.key)),
                  Text("${entry.value['before']} → ${entry.value['after']}",
                      style: mono),
                  SizedBox(
                      width: 64,
                      child: Text(_delta(entry.value['delta']!),
                          textAlign: TextAlign.end,
                          style: mono.copyWith(
                              fontWeight: entry.value['delta'] == 0
                                  ? FontWeight.normal
                                  : FontWeight.bold))),
                ]),
              ),
          ])),
          if (report.findings.isNotEmpty) ...[
            const SectionTitle('Lifecycle findings'),
            for (final finding in report.findings) _LifecycleFinding(finding),
          ],
          if (report.changes.isNotEmpty) ...[
            const SectionTitle('Changed records'),
            for (final section in report.changes.entries)
              ExpansionTile(
                title: Text(labels[section.key] ?? section.key),
                subtitle: Text([
                  for (final group in section.value.entries)
                    "${group.value['count']} ${group.key}"
                ].join(' · ')),
                children: [Panel(JsonPayload(section.value))],
              ),
          ],
          if (report.notes.isNotEmpty) const SectionTitle('Observation limits'),
          for (final note in report.notes) Text(note),
        ],
      );
    });
  }

  static String _delta(int count) => count > 0 ? '+$count' : '$count';
}

class _LifecycleFinding extends StatelessWidget {
  const _LifecycleFinding(this.finding);
  final LevitDiagnosticFinding finding;

  static const titles = {
    'persistent_closing_scopes': 'Scopes still closing',
    'persistent_pending': 'Pending work at both snapshots',
    'factory_growth': 'Factory growth',
    'listener_growth': 'Listener growth',
    'new_unowned_listeners': 'New listeners without observed ownership',
    'cleanup_registration_lost': 'Cleanup registration lost',
    'persistent_isolates': 'Isolates active at both snapshots',
  };

  @override
  Widget build(BuildContext context) {
    return ExpansionTile(
      title: Text(titles[finding.code] ?? finding.code),
      subtitle: Text(finding.message),
      children: [
        for (final row in finding.details['sample'] as List)
          _EvidenceLink(row,
              reactive: finding.code == 'listener_growth' ||
                  finding.code == 'cleanup_registration_lost' ||
                  finding.code == 'new_unowned_listeners'),
      ],
    );
  }
}

class _EvidenceLink extends StatelessWidget {
  const _EvidenceLink(this.row, {required this.reactive});
  final Map<String, Object?> row;
  final bool reactive;

  @override
  Widget build(BuildContext context) {
    final session = context.levit.find<InspectorSessionController>();
    final explorer = context.levit.find<ExplorerController>();
    final tasks = context.levit.find<TasksController>();
    final navigation = context.levit.find<InspectorNavigationController>();
    return LWatch(() {
      final id = row['scopeId'] ?? row['id'];
      final key = reactive ? 'reactive:$id' : 'scope:$id';
      final execution = row['executionId'] as String?;
      VoidCallback? open;
      if (execution != null) {
        final group = tasks.taskGroups.byKey.values
            .where((g) => g.executions.containsKey(execution))
            .firstOrNull;
        if (group != null) {
          open = () {
            tasks.openExecution(group.key, execution);
            navigation.selectTab(1);
          };
        }
      } else if (session.explorer.objects.containsKey(key)) {
        open = () => explorer.openObject(key);
      }
      return ListTile(
        dense: true,
        enabled: open != null,
        onTap: open,
        title: Text(execution != null
            ? 'Execution $execution'
            : reactive
                ? 'Reactive #$id'
                : 'Scope #$id'),
        subtitle: Text(
            [
              if (row['key'] != null) "${row['key']}",
              if (row['previousCleanupOwnerId'] != null)
                "Previous owner ${row['previousCleanupOwnerId']}",
              if (row['before'] != null) "${row['before']} → ${row['after']}",
              if (row['listenerCount'] != null)
                "Listeners ${row['listenerCount']}",
              if (row['startSeq'] != null) "Started #${row['startSeq']}",
              if (open == null) 'No longer in the live snapshot',
            ].join(' · '),
            style: mono),
        trailing:
            open == null ? null : const Icon(Icons.arrow_forward, size: 16),
      );
    });
  }
}
