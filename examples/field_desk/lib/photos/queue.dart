import 'dart:async';
import 'package:file_selector/file_selector.dart';
import 'package:levit_flutter/levit_flutter.dart';
import 'package:uuid/uuid.dart';
import '../data/repository.dart';
import '../data/work_order.dart';
import 'images.dart';

enum PhotoStage {
  queued,
  reading,
  optimizing,
  saving,
  failed,
  cancelled,
  ready,
}

class PhotoJob {
  PhotoJob(this.orderId, XFile source, this.position)
    : id = const Uuid().v4(),
      file = source,
      name = source.name;
  final String id, orderId, name;
  final Future<int> Function() position;
  XFile? file;
  PhotoStage stage = PhotoStage.queued;
  String? error;
  late Future<String?> attempt;
  bool get canRetry =>
      stage == PhotoStage.failed || stage == PhotoStage.cancelled;
  bool get canCancel =>
      stage == PhotoStage.queued ||
      stage == PhotoStage.reading ||
      stage == PhotoStage.optimizing;
}

class PhotoQueueController extends LevitController
    with LevitReactiveTasksMixin {
  PhotoQueueController(this.repo, this.resizer);
  final WorkRepository repo;
  final PhotoResizer resizer;
  final jobs = <String, PhotoJob>{}.lx.named('photoQueue');
  @override
  int get maxConcurrentTasks => 2;

  List<PhotoJob> forOrder(String id) =>
      jobs.values.where((j) => j.orderId == id).toList();

  List<PhotoJob> enqueue(String orderId, List<XFile> files) {
    // Every attempt in this selection shares its original reserved positions.
    final count = files.length;
    Future<int>? reservation;
    Future<int> firstPosition() => reservation ??= repo
        .reservePositions(orderId, count)
        .catchError((Object e) {
          reservation = null;
          throw e;
        });
    final added = <PhotoJob>[];
    for (var i = 0; i < files.length; i++) {
      final offset = i;
      final job = PhotoJob(
        orderId,
        files[i],
        () async => await firstPosition() + offset,
      );
      added.add(job);
      jobs[job.id] = job;
      job.attempt = _run(job);
    }
    return added;
  }

  void _stage(PhotoJob job, PhotoStage stage) {
    job.stage = stage;
    jobs.refresh();
  }

  Future<String?> _run(PhotoJob job) async {
    try {
      await runTask<void>(
        (ctx) async {
          _stage(job, PhotoStage.reading);
          final position = await job.position();
          ctx.throwIfCancelled();
          final bytes = await job.file!.readAsBytes();
          ctx.throwIfCancelled();
          ctx.reportProgress(1 / 3);
          _stage(job, PhotoStage.optimizing);
          final jpeg = await resizer.resize(
            bytes,
            2048,
            ctx,
            progressStart: 1 / 3,
            progressEnd: 2 / 3,
          );
          ctx.throwIfCancelled();
          ctx.reportProgress(2 / 3);
          _stage(job, PhotoStage.saving);
          final name = job.name.replaceFirst(RegExp(r'\.[^.]*$'), '');
          await repo.addAttachment(
            job.orderId,
            Attachment.fromBytes(job.id, '$name.jpg', jpeg),
            position,
            photo: true,
          );
          ctx.reportProgress(1);
        },
        id: 'photo-${job.id}',
        debugName: 'Prepare inspection photo',
      );
      job.file = null;
      job.stage = PhotoStage.ready;
      jobs.remove(job.id);
      return null;
    } on LevitTaskCancelledException {
      _stage(job, PhotoStage.cancelled);
      return 'Cancelled: ${job.name}';
    } catch (e) {
      job.error = e.toString();
      _stage(job, PhotoStage.failed);
      return '${job.name}: $e';
    }
  }

  void cancel(PhotoJob job) {
    if (job.canCancel) cancelTask('photo-${job.id}');
  }

  void retry(PhotoJob job) {
    if (!job.canRetry || !jobs.containsKey(job.id)) return;
    job.error = null;
    _stage(job, PhotoStage.queued);
    job.attempt = _run(job);
  }

  void dismiss(PhotoJob job) {
    if (job.canRetry) {
      job.file = null;
      jobs.remove(job.id);
    }
  }

  Future<void> discardOrder(String orderId) async {
    final pending = forOrder(orderId);
    for (final job in pending) {
      cancel(job);
    }
    await Future.wait(pending.map((j) => j.attempt));
    for (final job in pending) {
      dismiss(job);
    }
  }
}
