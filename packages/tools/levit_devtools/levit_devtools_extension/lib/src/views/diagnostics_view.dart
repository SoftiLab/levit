// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:levit_flutter/levit_flutter.dart';
import 'package:levit_monitor/spi.dart';

import '../controller/diagnostics_controller.dart';
import '../controller/explorer_controller.dart';
import '../controller/explorer_model.dart';
import '../controller/inspector_preferences.dart';
import '../controller/inspector_session_controller.dart';
import '../controller/timeline_controller.dart';
import 'comparison_view.dart';
import 'inspector_widgets.dart';

class DiagnosticsView extends StatelessWidget {
  const DiagnosticsView({super.key});

  static const targets = {
    'unowned_reactives': (
      'Unowned reactives',
      ExplorerFilter.unowned,
      'sample',
      'reactive',
    ),
    'closing_scopes': (
      'Closing scopes',
      ExplorerFilter.closing,
      'scopes',
      'scope',
    ),
    'pending_initializations': (
      'Pending initializations',
      ExplorerFilter.pending,
      'scopes',
      'scope',
    ),
    'high_listener_count': (
      'High listener count',
      ExplorerFilter.highListeners,
      'variables',
      'reactive',
    ),
  };

  static String title(LevitDiagnosticFinding f) =>
      targets[f.code]?.$1 ?? f.code.replaceAll('_', ' ');

  @override
  Widget build(BuildContext context) {
    final diagnostics = context.levit.find<DiagnosticsController>();

    return LWatch.value<String?>(
      diagnostics.findingSelection,
      (selected) => InspectorSplit(
        showDetail: selected != null,
        back: () => diagnostics.selectFinding(null),
        list: const _FindingsListPane(),
        detail: selected == DiagnosticsController.comparisonSelection
            ? const ComparisonDetailPane()
            : const _FindingDetailPane(),
      ),
    );
  }
}

class _FindingsListPane extends StatelessWidget {
  const _FindingsListPane();

  @override
  Widget build(BuildContext context) {
    final diagnostics = context.levit.find<DiagnosticsController>();
    final preferences = context.levit.findStore(inspectorPreferencesStore);

    return ListView(
      padding: panePadding,
      children: [
        Text('Diagnostics', style: Theme.of(context).textTheme.titleLarge),
        const ComparisonControls(),
        const Divider(),
        LWatch.value<LevitDiagnosticSeverity?>(
          diagnostics.severity,
          (severity) => DropdownButton<String>(
            isExpanded: true,
            value: severity?.name ?? '',
            items: [
              const DropdownMenuItem(value: '', child: Text('All severities')),
              for (final level in LevitDiagnosticSeverity.values)
                DropdownMenuItem(value: level.name, child: Text(level.name)),
            ],
            onChanged: diagnostics.setSeverityByName,
          ),
        ),
        Row(
          children: [
            const Expanded(child: Text('Listener threshold')),
            LWatch.value<int>(
              preferences.highListenerThreshold,
              (threshold) => DropdownButton<int>(
                value: threshold,
                items: [
                  for (final t in [10, 25, 50, 100])
                    DropdownMenuItem(value: t, child: Text('$t')),
                ],
                onChanged: (v) {
                  if (v != null) diagnostics.setHighListenerThreshold(v);
                },
              ),
            ),
          ],
        ),
        LWatch(() {
          final findings = diagnostics.filteredFindings;
          final current = diagnostics.findingSelection() ==
                  DiagnosticsController.comparisonSelection
              ? null
              : diagnostics.selectedFinding;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SectionTitle('Findings (${findings.length})'),
              for (final f in findings)
                ListTile(
                  dense: true,
                  selected: current?.code == f.code,
                  onTap: () => diagnostics.selectFinding(f.code),
                  title: Text(DiagnosticsView.title(f)),
                  subtitle: Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: StatusPill(
                        f.severity.name,
                        color: severityColor(context, f.severity),
                      ),
                    ),
                  ),
                ),
              if (findings.isEmpty)
                const Text('No findings match this selection.'),
            ],
          );
        }),
      ],
    );
  }
}

class _FindingDetailPane extends StatelessWidget {
  const _FindingDetailPane();

  @override
  Widget build(BuildContext context) {
    final diagnostics = context.levit.find<DiagnosticsController>();
    final session = context.levit.find<InspectorSessionController>();
    final explorer = context.levit.find<ExplorerController>();
    final timeline = context.levit.find<TimelineController>();

    return LWatch(() {
      final current = diagnostics.selectedFinding;
      if (current == null) {
        return const Center(
          child: Text('No runtime anomalies in this selection.'),
        );
      }
      final target = DiagnosticsView.targets[current.code];
      final explorerObjects = session.explorer.objects;
      return ListView(
        padding: panePadding,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  DiagnosticsView.title(current),
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
              ),
              StatusPill(
                current.severity.name,
                color: severityColor(context, current.severity),
              ),
            ],
          ),
          Text(current.code, style: mono),
          const SizedBox(height: 12),
          Text(current.message),
          const SectionTitle('Evidence'),
          Panel(JsonPayload(current.details)),
          if (target != null) ...[
            const SectionTitle('Inspect objects'),
            for (final sample
                in (current.details[target.$3] as List? ?? const [])
                    .whereType<Map>())
              if (explorerObjects.containsKey('${target.$4}:${sample['id']}'))
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () =>
                        explorer.openObject('${target.$4}:${sample['id']}'),
                    child: Text('${sample['name'] ?? sample['id']}'),
                  ),
                ),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton(
                onPressed: () => explorer.filterObjects(target.$2),
                child: const Text('Show all matching objects'),
              ),
            ),
          ] else
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => timeline.openForCategory(
                  current.code == 'recent_errors' ? 'diagnostics' : null,
                ),
                child: const Text('Open session timeline'),
              ),
            ),
        ],
      );
    });
  }
}
