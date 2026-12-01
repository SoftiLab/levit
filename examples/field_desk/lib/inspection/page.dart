// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:levit_flutter/levit_flutter.dart';
import '../workspace/workspace.dart';
import 'editor.dart';
import '../photos/gallery.dart';

class InspectionPage extends LView<InspectionController> {
  const InspectionPage({super.key});
  @override
  Widget buildView(BuildContext context, InspectionController c) {
    final o = c.draft();
    final selected = context.levit.findStore(selectionStore);
    return PopScope<void>(
      canPop: !c.dirty,
      onPopInvokedWithResult: (popped, _) async {
        if (popped) return;
        if (await c.saveBeforeLeaving() && context.mounted) {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text('Inspection · ${o.id}'),
          actions: [
            IconButton(
              tooltip: 'Refresh inspection',
              onPressed: c.refresh,
              icon: const Icon(Icons.refresh),
            ),
            IconButton(
              tooltip: 'Delete work order',
              icon: const Icon(Icons.delete_outline),
              onPressed: () async {
                final confirm = await showLevitDialog<bool>(
                  context: context,
                  builder: (dialog) => AlertDialog(
                    title: const Text('Delete work order?'),
                    content: Text(o.title),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(dialog, false),
                        child: const Text('Keep order'),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(dialog, true),
                        child: const Text('Delete'),
                      ),
                    ],
                  ),
                );
                if (confirm != true || !context.mounted) return;
                if (await c.deleteOrder() && context.mounted) {
                  Navigator.pop(context);
                }
              },
            ),
          ],
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.all(24),
                  sliver: SliverList.list(
                    children: [
                      Text(
                        o.site,
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                      Text(
                        o.title,
                        style: Theme.of(context).textTheme.headlineMedium,
                      ),
                      const SizedBox(height: 20),
                      const _DraftFields(),
                      SwitchListTile(
                        title: const Text('Work order closed'),
                        value: o.closed,
                        onChanged: (v) => c.changed(closed: v),
                      ),
                      CheckboxListTile(
                        title: const Text('Include in field report'),
                        value: selected.contains(o.id),
                        onChanged: (_) => context.levit
                            .find<WorkspaceController>()
                            .toggle(o.id),
                      ),
                      const Divider(),
                      Text(
                        'Inspection evidence',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const Text(
                        'Photos are saved locally as optimized copies for reports.',
                      ),
                      Wrap(
                        spacing: 12,
                        children: [
                          OutlinedButton.icon(
                            onPressed: c.pickPhotos,
                            icon: const Icon(
                              Icons.add_photo_alternate_outlined,
                            ),
                            label: const Text('Add photos'),
                          ),
                          OutlinedButton.icon(
                            onPressed: c.attachFile,
                            icon: const Icon(Icons.attach_file),
                            label: const Text('Add attachment'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Text(c.status()),
                      if (c.status().startsWith('Save failed'))
                        TextButton(
                          onPressed: () async {
                            try {
                              await c.flush();
                            } catch (_) {
                              /* Status is shown above. */
                            }
                          },
                          child: const Text('Retry save'),
                        ),
                      if (c.refreshResult() is LxWaiting)
                        const LinearProgressIndicator(),
                    ],
                  ),
                ),
                const EvidenceGallery(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DraftFields extends LView<InspectionController> {
  const _DraftFields() : super(autoWatch: false);

  @override
  Widget buildView(BuildContext context, InspectionController c) => Column(
    children: [
      TextFormField(
        controller: c.resultInput,
        minLines: 3,
        maxLines: 6,
        decoration: const InputDecoration(labelText: 'Inspection result'),
        onChanged: (s) => c.changed(result: s),
      ),
      const SizedBox(height: 16),
      TextFormField(
        controller: c.noteInput,
        decoration: const InputDecoration(
          labelText: 'Private technician note',
          helperText: 'Stored on this device. Excluded from field reports.',
        ),
        onChanged: (s) => c.changed(note: s),
      ),
    ],
  );
}
