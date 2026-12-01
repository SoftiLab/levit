// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:levit_flutter/levit_flutter.dart';
import '../workspace/workspace.dart';

class ReportsPage extends LView<WorkspaceController> {
  const ReportsPage({super.key});
  @override
  Widget buildView(BuildContext context, WorkspaceController c) => ListView(
    padding: const EdgeInsets.all(24),
    children: [
      Text('Reports', style: Theme.of(context).textTheme.headlineLarge),
      const SizedBox(height: 8),
      const Text(
        'Choose the work orders to include in a portable field report.',
      ),
      const SizedBox(height: 16),
      for (final o in c.orders.values)
        CheckboxListTile(
          value: c.selected.contains(o.id),
          onChanged: (_) => c.toggle(o.id),
          title: Text(o.title),
          subtitle: Text(o.id),
        ),
      const Divider(),
      const ReportProgress(),
      Wrap(
        spacing: 12,
        runSpacing: 8,
        children: [
          FilledButton.icon(
            onPressed: c.busy() || c.selected.isEmpty ? null : c.export,
            icon: const Icon(Icons.description_outlined),
            label: const Text('Prepare report'),
          ),
          if (c.busy())
            OutlinedButton(
              onPressed: c.cancel,
              child: const Text('Cancel export'),
            ),
          OutlinedButton(
            onPressed: c.importFile,
            child: const Text('Import report'),
          ),
        ],
      ),
      const SizedBox(height: 16),
      Text(c.message()),
      if (c.published.isNotEmpty)
        Card(
          child: ListTile(
            title: const Text('Prepared field report'),
            subtitle: Text(c.published.join(' · ')),
            trailing: TextButton(
              onPressed: c.saveFile,
              child: const Text('Save report'),
            ),
          ),
        ),
    ],
  );
}

class ReportProgress extends LView<WorkspaceController> {
  const ReportProgress({super.key});
  @override
  Widget buildView(BuildContext context, WorkspaceController c) => c.busy()
      ? Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: LinearProgressIndicator(
            value: c.progress(),
            semanticsLabel: 'Report progress',
          ),
        )
      : const SizedBox.shrink();
}
