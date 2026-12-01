import 'dart:typed_data';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:levit_flutter/levit_flutter.dart';
import '../data/repository.dart';
import '../inspection/editor.dart';

class EvidenceGallery extends LView<InspectionController> {
  const EvidenceGallery({super.key});
  @override
  Widget buildView(BuildContext context, InspectionController editor) {
    final snapshot = editor.files.status;
    final files = snapshot.lastValue ?? const <Evidence>[];
    final photos = files.where((f) => f.photo).toList();
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
      sliver: SliverMainAxisGroup(
        slivers: [
          SliverList.list(
            children: [
              if (snapshot.isLoading) const LinearProgressIndicator(),
              if (snapshot.errorOrNull case final Object error)
                Text('Attachments unavailable: $error'),
              for (final job in editor.photos.forOrder(editor.orderId))
                ListTile(
                  key: ValueKey(job.id),
                  title: Text(job.name),
                  subtitle: LWatch(() {
                    final progress = editor.photos.taskProgress(
                      'photo-${job.id}',
                    );
                    return Text(
                      job.error ??
                          (job.canRetry
                              ? job.stage.name
                              : '${job.stage.name} · ${(100 * progress).round()}%'),
                    );
                  }),
                  trailing: Wrap(
                    children: [
                      if (job.canCancel)
                        IconButton(
                          tooltip: 'Cancel photo',
                          icon: const Icon(Icons.cancel_outlined),
                          onPressed: () => editor.photos.cancel(job),
                        ),
                      if (job.canRetry) ...[
                        IconButton(
                          tooltip: 'Retry photo',
                          icon: const Icon(Icons.refresh),
                          onPressed: () => editor.photos.retry(job),
                        ),
                        IconButton(
                          tooltip: 'Dismiss photo',
                          icon: const Icon(Icons.close),
                          onPressed: () => editor.photos.dismiss(job),
                        ),
                      ],
                    ],
                  ),
                ),
              for (final file in files.where((f) => !f.photo))
                ListTile(
                  leading: const Icon(Icons.attach_file),
                  title: Text(file.name),
                  trailing: IconButton(
                    tooltip: 'Remove attachment',
                    icon: const Icon(Icons.close),
                    onPressed: () => editor.removeFile(file.id),
                  ),
                ),
            ],
          ),
          SliverGrid.builder(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 220,
              mainAxisExtent: 160,
              crossAxisSpacing: 8,
              mainAxisSpacing: 8,
            ),
            itemCount: photos.length,
            itemBuilder: (_, i) =>
                PhotoTile(photos[i], key: ValueKey(photos[i].id)),
          ),
        ],
      ),
    );
  }
}

class PhotoTile extends LView<InspectionController> {
  const PhotoTile(this.file, {super.key}) : super(autoWatch: false);
  final Evidence file;
  @override
  Widget buildView(BuildContext context, InspectionController editor) {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Expanded(
            child: SizedBox.expand(
              child: TextButton(
                onPressed: () {
                  late final bytes = editor.photoBytes(file.id);
                  showLevitDialog<void>(
                    context: context,
                    builder: (_) => _PhotoViewer(file: file, bytes: bytes),
                  );
                },
                child: LStatusBuilder<PhotoPreview>(
                  editor.thumbnails.entry(file.id),
                  onSuccess: (value) => Image.memory(
                    value.bytes,
                    fit: BoxFit.contain,
                    semanticLabel: 'View ${file.name}',
                  ),
                  onError: (_) => const Text('Preview unavailable'),
                  onWaiting: (_) => const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(),
                  ),
                ),
              ),
            ),
          ),
          Row(
            children: [
              const SizedBox(width: 8),
              Expanded(child: Text(file.name, overflow: TextOverflow.ellipsis)),
              IconButton(
                tooltip: 'Remove photo',
                icon: const Icon(Icons.close),
                onPressed: () => editor.removeFile(file.id),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PhotoViewer extends StatelessWidget {
  const _PhotoViewer({required this.file, required this.bytes});
  final Evidence file;
  final Future<Uint8List> bytes;
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(file.name),
    content: SizedBox(
      width: 720,
      height: 480,
      child: FutureBuilder(
        future: bytes,
        builder: (_, snapshot) {
          if (snapshot.hasError) {
            return const Center(child: Text('Photo unavailable'));
          }
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          return InteractiveViewer(
            child: Image.memory(snapshot.requireData, fit: BoxFit.contain),
          );
        },
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Close'),
      ),
    ],
  );
}
