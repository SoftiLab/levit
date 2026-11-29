import 'package:flutter/material.dart';
import 'package:levit_flutter/levit_flutter.dart';
import 'package:levit_monitor/spi.dart';
import '../controller/explorer_model.dart';
import '../controller/inspector_controller.dart';
import 'inspector_widgets.dart';

class DiagnosticsView extends LView<LevitInspectorController> {
  const DiagnosticsView({super.key});
  static const targets = {
    'unowned_reactives': (
      'Unowned reactives',
      ExplorerFilter.unowned,
      'sample',
      'reactive'
    ),
    'closing_scopes': (
      'Closing scopes',
      ExplorerFilter.closing,
      'scopes',
      'scope'
    ),
    'pending_initializations': (
      'Pending initializations',
      ExplorerFilter.pending,
      'scopes',
      'scope'
    ),
    'high_listener_count': (
      'High listener count',
      ExplorerFilter.highListeners,
      'variables',
      'reactive'
    ),
  };
  static String title(LevitDiagnosticFinding f) =>
      targets[f.code]?.$1 ?? f.code.replaceAll('_', ' ');
  @override
  Widget buildView(BuildContext context, LevitInspectorController c) {
    final severity = c.severity();
    final findings = c.findings
        .where((f) => severity == null || f.severity == severity)
        .toList();
    final selected = c.findingSelection();
    final current = findings.where((f) => f.code == selected).firstOrNull ??
        findings.firstOrNull;
    final target = targets[current?.code];
    return InspectorSplit(
        showDetail: selected != null,
        back: () => c.findingSelection.value = null,
        list: ListView(padding: panePadding, children: [
          Text('Diagnostics', style: Theme.of(context).textTheme.titleLarge),
          DropdownButton<String>(
              isExpanded: true,
              value: severity?.name ?? '',
              items: [
                const DropdownMenuItem(
                    value: '', child: Text('All severities')),
                for (final level in LevitDiagnosticSeverity.values)
                  DropdownMenuItem(value: level.name, child: Text(level.name))
              ],
              onChanged: (v) => c.severity.value = LevitDiagnosticSeverity
                  .values
                  .where((s) => s.name == v)
                  .firstOrNull),
          Row(children: [
            const Expanded(child: Text('Listener threshold')),
            DropdownButton<int>(
                value: c.highListenerThreshold(),
                items: [
                  for (final t in [10, 25, 50, 100])
                    DropdownMenuItem(value: t, child: Text('$t'))
                ],
                onChanged: (v) {
                  if (v != null) c.highListenerThreshold.value = v;
                })
          ]),
          SectionTitle('Findings (${findings.length})'),
          for (final f in findings)
            ListTile(
                dense: true,
                selected: current?.code == f.code,
                onTap: () => c.findingSelection.value = f.code,
                title: Text(title(f)),
                subtitle: Text(f.severity.name)),
          if (findings.isEmpty) const Text('No findings match this selection.')
        ]),
        detail: current == null
            ? const Center(
                child: Text('No runtime anomalies in this selection.'))
            : ListView(padding: panePadding, children: [
                Text(title(current),
                    style: Theme.of(context).textTheme.headlineSmall),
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
                    if (c.explorer.objects
                        .containsKey('${target.$4}:${sample['id']}'))
                      Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton(
                              onPressed: () =>
                                  c.openObject('${target.$4}:${sample['id']}'),
                              child:
                                  Text('${sample['name'] ?? sample['id']}'))),
                  Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton(
                          onPressed: () => c.filterObjects(target.$2),
                          child: const Text('Show all matching objects')))
                ] else
                  Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                          onPressed: () {
                            c.timelineSearchController.clear();
                            c.timelineSearch.value = '';
                            c.timelineCategory.value =
                                current.code == 'recent_errors'
                                    ? 'diagnostics'
                                    : null;
                            c.activeTabIndex.value = 3;
                          },
                          child: const Text('Open session timeline')))
              ]));
  }
}
