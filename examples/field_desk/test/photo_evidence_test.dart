// cspell:words exif Rgba
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:field_desk/data/repository.dart';
import 'package:field_desk/data/work_order.dart';
import 'package:field_desk/inspection/editor.dart';
import 'package:field_desk/photos/images.dart';
import 'package:field_desk/photos/queue.dart';
import 'package:field_desk/workspace/workspace.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:levit_flutter/levit_testing.dart';
import 'package:levit_flutter/tasks.dart';
import 'package:sembast/sembast_memory.dart';

img.Image readJpeg(Uint8List bytes) =>
    img.decodeJpg(bytes) ?? (throw StateError('Invalid encoded JPEG'));

XFile picked(int number, [String name = 'valve.png']) =>
    XFile.fromData(Uint8List.fromList([number]), name: name, path: name);
final firstOrder = seedOrders.first.id;

class _ControlledResizer extends PhotoResizer {
  _ControlledResizer(this.optimize);
  final Future<Uint8List> Function(Uint8List) optimize;
  @override
  Future<Uint8List> resize(
    Uint8List bytes,
    int edge,
    LevitTaskContext owner, {
    double progressStart = 0,
    double progressEnd = 1,
  }) => optimize(bytes);
}

class _ResizeEvents extends LevitTaskMiddleware {
  final events = <LevitTaskEvent>[];
  final firstResizeProgress = Completer<LevitTaskEvent>();

  @override
  void onTaskEvent(LevitTaskEvent event) {
    events.add(event);
    if (event.type == LevitTaskEventType.progress &&
        event.progress! > 1 / 3 &&
        !firstResizeProgress.isCompleted) {
      firstResizeProgress.complete(event);
    }
  }
}

void main() {
  late LocalRepository repo;
  late LevitScope scope;
  late PhotoResizer resizer;
  PhotoQueueController queue([
    Future<Uint8List> Function(Uint8List)? optimize,
  ]) {
    resizer = scope.put<PhotoResizer>(
      () => optimize == null ? PhotoResizer() : _ControlledResizer(optimize),
    );
    return scope.put(() => PhotoQueueController(repo, resizer));
  }

  WorkspaceController reports(PhotoQueueController photos) => scope.put(
    () => WorkspaceController(
      repo,
      filterStore.findIn(scope),
      selectionStore.findIn(scope),
      photos,
    ),
  );

  setUp(() async {
    Levit.enableAutoLinking();
    scope = Levit.createScope('Photo test');
    repo = await LocalRepository.open(newDatabaseFactoryMemory(), 'photos');
    scope.put<WorkRepository>(() => repo);
    addTearDown(scope.dispose);
  });

  test(
    'JPEG orientation, transparent PNG pixels and preview bounds survive optimization',
    () async {
      queue();
      final reads = LevitTaskEngine(maxConcurrent: 1);
      addTearDown(reads.dispose);
      Future<Uint8List> resize(Uint8List bytes, int edge) =>
          reads.schedule((ctx) => resizer.resize(bytes, edge, ctx));
      final scene = img.Image(width: 60, height: 2400)
        ..clear(img.ColorRgb8(30, 90, 150));
      scene.exif.imageIfd.orientation = 6;
      final result = readJpeg(await resize(img.encodeJpg(scene), 2048));
      expect((result.width, result.height), (2048, 51));
      final preview = readJpeg(await resize(img.encodeJpg(result), 256));
      expect((preview.width, preview.height), (256, 6));
      final transparent = img.Image(width: 16, height: 12, numChannels: 4)
        ..clear(img.ColorRgba8(0, 0, 0, 0));
      final small = readJpeg(await resize(img.encodePng(transparent), 2048));
      expect((small.width, small.height), (16, 12));
      expect(small.getPixel(3, 3).r, greaterThan(250));
      await expectLater(
        resize(Uint8List.fromList([1, 2, 3]), 2048),
        throwsFormatException,
      );
    },
  );

  test(
    'cancelling a running native resize releases a slot without saving the photo',
    () async {
      final monitor = LevitTaskMiddleware.add(_ResizeEvents());
      addTearDown(() => LevitTaskMiddleware.remove(monitor));
      final photos = queue();
      final png = img.encodePng(img.Image(width: 2200, height: 120));
      final jobs = photos.enqueue(firstOrder, [
        for (var i = 0; i < 3; i++)
          XFile.fromData(png, name: 'evidence-$i.png'),
      ]);
      final resize = await monitor.firstResizeProgress.future;
      expect(jobs.last.stage, PhotoStage.queued);
      expect(
        jobs.take(2).map((job) => job.stage),
        everyElement(PhotoStage.optimizing),
      );
      final cancelled = jobs.singleWhere(
        (job) => resize.taskId == 'photo-${job.id}',
      );
      expect(photos.taskProgress(resize.taskId), closeTo(4 / 9, 1e-9));
      photos.cancel(cancelled);
      await Future.wait(jobs.map((job) => job.attempt));
      expect(cancelled.stage, PhotoStage.cancelled);
      expect(
        monitor.events
            .where((e) => e.executionId == resize.executionId)
            .last
            .outcome,
        LevitTaskOutcome.cancelled,
      );
      final saved = jobs.where((job) => job != cancelled);
      for (final job in jobs) {
        final progress = monitor.events
            .where(
              (e) =>
                  e.taskId == 'photo-${job.id}' &&
                  e.type == LevitTaskEventType.progress,
            )
            .map((e) => e.progress);
        expect(
          progress,
          job == cancelled
              ? [1 / 3, closeTo(4 / 9, 1e-9)]
              : [1 / 3, closeTo(4 / 9, 1e-9), closeTo(5 / 9, 1e-9), 2 / 3, 1],
        );
      }
      expect(
        (await repo.filesFor([firstOrder]))[firstOrder]!.map((f) => f.id),
        saved.map((j) => j.id),
      );
      photos.retry(cancelled);
      expect(await cancelled.attempt, isNull);
      expect(
        (await repo.filesFor([firstOrder]))[firstOrder]!.map((f) => f.id),
        jobs.map((j) => j.id),
      );
    },
    skip: kIsWeb,
  );

  test(
    'two active slots preserve picker order through failure, cancellation and retry',
    () async {
      final starts = [for (var i = 0; i < 4; i++) Completer<void>()];
      final gates = [for (var i = 0; i < 4; i++) Completer<void>()];
      int active = 0, peak = 0;
      bool fail = true;
      final photos = queue((bytes) async {
        final index = bytes.first;
        active++;
        if (active > peak) peak = active;
        try {
          if (!starts[index].isCompleted) starts[index].complete();
          await gates[index].future;
          if (index == 2 && fail) {
            throw const FormatException('Unreadable image');
          }
          return bytes;
        } finally {
          active--;
        }
      });
      final jobs = photos.enqueue(firstOrder, [
        for (var i = 0; i < 4; i++) picked(i),
      ]);
      await Future.wait([starts[0].future, starts[1].future]);
      photos.cancel(jobs[3]);
      expect(await jobs[3].attempt, contains('Cancelled'));
      gates[1].complete();
      expect(await jobs[1].attempt, isNull);
      await starts[2].future;
      gates[2].complete();
      expect(await jobs[2].attempt, contains('Unreadable image'));
      gates[0].complete();
      expect(await jobs[0].attempt, isNull);
      fail = false;
      photos.retry(jobs[2]);
      photos.retry(jobs[3]);
      gates[3].complete();
      expect(await jobs[2].attempt, isNull);
      expect(await jobs[3].attempt, isNull);
      expect(peak, 2);
      final files = (await repo.filesFor([firstOrder])).values.single;
      expect(files.map((f) => f.id), jobs.map((j) => j.id));
      expect(files.map((f) => f.name).toSet(), {'valve.jpg'});
      expect(photos.jobs, isEmpty);
    },
  );

  test(
    'autosave and route disposal retain evidence and share one thumbnail load',
    () async {
      final photos = queue();
      final route = scope.createScope('Inspection route');
      final editor = route.put(
        () => InspectionController(repo, seedOrders.first, '', photos, resizer),
      );
      editor.changed(result: 'Written before image', note: 'private');
      final png = img.encodePng(img.Image(width: 12, height: 8));
      final job = photos.enqueue(firstOrder, [
        XFile.fromData(png, name: 'site.png'),
      ]).single;
      expect(await job.attempt, isNull);
      await editor.flush();
      final entry = editor.thumbnails.entry(job.id);
      final results = await Future.wait([
        editor.thumbnails.fetch(job.id),
        editor.thumbnails.fetch(job.id),
      ]);
      expect(identical(results.first, results.last), isTrue);
      expect(img.decodeJpg(results.first.bytes)!.width, 12);
      await route.dispose();
      expect(entry.isClosed, isTrue);
      final order = await repo.reportOrder(firstOrder, {job.id: job.name});
      expect(order.result, 'Written before image');
      expect(await repo.note(firstOrder), 'private');
      expect(order.attachments.single.id, job.id);
    },
  );

  test(
    'photo work survives route disposal and deleted orders reject late writes',
    () async {
      final start = Completer<void>(), finish = Completer<void>();
      final photos = queue((bytes) async {
        if (!start.isCompleted) start.complete();
        await finish.future;
        return bytes;
      });
      final route = scope.createScope('Inspection route');
      route.put(
        () => InspectionController(repo, seedOrders.first, '', photos, resizer),
      );
      final first = photos.enqueue(firstOrder, [picked(1)]).single;
      await start.future;
      await route.dispose();
      final deleted = photos.enqueue(seedOrders[1].id, [picked(2)]).single;
      await repo.delete(seedOrders[1].id);
      finish.complete();
      expect(await first.attempt, isNull);
      expect(await deleted.attempt, contains('removed'));
      await expectLater(repo.get(seedOrders[1].id), throwsStateError);
    },
  );

  test(
    'report waits for admitted photos and excludes later files and selection changes',
    () async {
      final hold = Completer<void>();
      final photos = queue((b) async {
        if (b.first == 1) await hold.future;
        return b;
      });
      final report = reports(photos)..toggle(firstOrder);
      final original = photos.enqueue(firstOrder, [picked(1)]).single;
      final exporting = report.export();
      report.toggle(seedOrders[1].id);
      final later = photos.enqueue(firstOrder, [picked(2)]).single;
      expect(await later.attempt, isNull);
      expect(report.report, isNull);
      hold.complete();
      await exporting;
      final orders = decodeReport(report.report!);
      expect(orders.single.id, firstOrder);
      expect(orders.single.attachments.single.id, original.id);
      expect((await repo.importReport(report.report!)).conflicts, [firstOrder]);
      await repo.delete(firstOrder);
      expect((await repo.importReport(report.report!)).added, 1);
      expect((await repo.importReport(report.report!)).skipped, 1);
    },
  );

  test(
    'cancelling report preparation leaves photos running and missing evidence cannot publish',
    () async {
      final entered = Completer<void>(), hold = Completer<void>();
      final photos = queue((b) async {
        entered.complete();
        await hold.future;
        return b;
      });
      final report = reports(photos)..toggle(firstOrder);
      final job = photos.enqueue(firstOrder, [picked(1)]).single;
      await entered.future;
      final exporting = report.export();
      report.cancel();
      await exporting;
      expect(report.message(), 'Export cancelled');
      expect(job.canCancel, isTrue);
      hold.complete();
      expect(await job.attempt, isNull);
      report.holdNext();
      final next = report.export();
      while (report.progress() != 1) {
        await Future<void>.delayed(Duration.zero);
      }
      await repo.removeAttachment(firstOrder, job.id);
      report.release();
      await next;
      expect(report.report, isNull);
      expect(report.message(), contains('valve.jpg'));
    },
  );

  test(
    'a required photo failure blocks publication until retry or dismissal',
    () async {
      final hold = Completer<void>();
      var fail = true;
      final photos = queue((bytes) async {
        await hold.future;
        if (fail) throw const FormatException('Damaged image');
        return bytes;
      });
      final report = reports(photos)..toggle(firstOrder);
      final job = photos.enqueue(firstOrder, [picked(1, 'pump.png')]).single;
      final first = report.export();
      hold.complete();
      await first;
      expect(report.report, isNull);
      expect(report.message(), contains('pump.png'));
      fail = false;
      photos.retry(job);
      await report.export();
      expect(decodeReport(report.report!).single.attachments.single.id, job.id);

      fail = true;
      final broken = photos.enqueue(firstOrder, [picked(2, 'seal.png')]).single;
      await broken.attempt;
      photos.dismiss(broken);
      await report.export();
      expect(decodeReport(report.report!).single.attachments.single.id, job.id);
    },
  );

  test(
    'version one storage migrates evidence once without altering bytes or seeding deleted orders',
    () async {
      final factory = newDatabaseFactoryMemory();
      final db = await factory.openDatabase('legacy');
      await StoreRef<String, int>('metadata').record('seedVersion').put(db, 1);
      final original = seedOrders.first.edit(
        attachments: [
          Attachment.fromBytes(
            'old',
            'field.bin',
            Uint8List.fromList([0, 255, 9]),
          ),
          Attachment.fromBytes(
            'second',
            'other.bin',
            Uint8List.fromList([1, 3]),
          ),
        ],
      );
      await stringMapStoreFactory
          .store('orders')
          .record(firstOrder)
          .put(db, original.toJson());
      await db.close();
      for (var i = 0; i < 2; i++) {
        final migrated = await LocalRepository.open(factory, 'legacy');
        expect(
          (await migrated.watchOrders().first).single.attachments,
          isEmpty,
        );
        final order = await migrated.reportOrder(firstOrder, {
          'old': 'field.bin',
          'second': 'other.bin',
        });
        expect(jsonEncode(order.toJson()), jsonEncode(original.toJson()));
        expect(
          (await migrated.importReport(encodeReport([original]))).skipped,
          1,
        );
        await migrated.dispose();
      }
    },
  );
}
