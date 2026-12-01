@TestOn('vm')
library;

import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:field_desk/data/repository.dart';
import 'package:field_desk/data/work_order.dart';
import 'package:field_desk/inspection/editor.dart';
import 'package:field_desk/photos/images.dart';
import 'package:field_desk/photos/native_images.dart' as native;
import 'package:field_desk/photos/queue.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter/levit_testing.dart';
import 'package:levit_flutter/tasks.dart';
import 'package:sembast/sembast_memory.dart';

// Only the send port crosses into the worker. Hold the codec until the test
// releases it, or until the real task context delivers cancellation.
class _HeldCodec {
  const _HeldCodec(this.host);
  final SendPort host;

  Future<Uint8List> render(
    (Uint8List, int) image,
    LevitIsolateTaskContext ctx,
  ) async {
    final (bytes, edge) = image;
    final control = ReceivePort();
    host.send((bytes.first, edge, control.sendPort));
    try {
      await Future.any([control.first, ctx.cancelled]);
      ctx.throwIfCancelled();
      return bytes;
    } finally {
      control.close();
      host.send(bytes.first);
    }
  }
}

class _ObservedResizer extends Fake implements PhotoResizer {
  _ObservedResizer(this.delegate);
  final native.PhotoResizer delegate;
  final requested = <int, Completer<void>>{};

  @override
  Future<Uint8List> resize(
    Uint8List bytes,
    int edge,
    LevitTaskContext owner, {
    double progressStart = 0,
    double progressEnd = 1,
  }) {
    requested.putIfAbsent(bytes.first, Completer.new).complete();
    return delegate.resize(
      bytes,
      edge,
      owner,
      progressStart: progressStart,
      progressEnd: progressEnd,
    );
  }

  Future<void> waitForRequest(int id) =>
      requested.putIfAbsent(id, Completer.new).future;
}

void main() {
  test(
    'uploads and gallery thumbnails share two native resize slots across task engines',
    () async {
      Levit.enableAutoLinking();
      final host = ReceivePort();
      addTearDown(host.close);
      final started = <int, Completer<(int, SendPort)>>{};
      Future<(int, SendPort)> worker(int id) =>
          started.putIfAbsent(id, Completer.new).future;
      final active = <int>{};
      var peak = 0;
      host.listen((message) {
        if (message case (int id, int edge, SendPort control)) {
          active.add(id);
          if (active.length > peak) peak = active.length;
          started.putIfAbsent(id, Completer.new).complete((edge, control));
        } else {
          active.remove(message as int);
        }
      });
      final scope = Levit.createScope('Photo workspace');
      addTearDown(scope.dispose);
      final repo = await LocalRepository.open(
        newDatabaseFactoryMemory(),
        'shared-resize',
      );
      scope.put<WorkRepository>(() => repo);
      final resizer = _ObservedResizer(
        scope.put(
          () => native.PhotoResizer(render: _HeldCodec(host.sendPort).render),
        ),
      );
      final photos = scope.put(() => PhotoQueueController(repo, resizer));
      final order = seedOrders.first;
      for (final id in [1, 2]) {
        await repo.addAttachment(
          order.id,
          Attachment.fromBytes(
            'thumb-$id',
            '$id.jpg',
            Uint8List.fromList([id]),
          ),
          id,
          photo: true,
        );
      }
      final route = scope.createScope('Gallery');
      final editor = route.put(
        () => InspectionController(repo, order, '', photos, resizer),
      );
      PhotoJob upload(int id) => photos.enqueue(order.id, [
        XFile.fromData(Uint8List.fromList([id]), name: '$id.png'),
      ]).single;

      final first = upload(3);
      final thumbnail = editor.thumbnails.fetch('thumb-1');
      final (uploadEdge, finishUpload) = await worker(3);
      final (thumbEdge, finishThumb) = await worker(1);
      expect((uploadEdge, thumbEdge), (2048, 256));

      final cancelled = upload(4);
      await resizer.waitForRequest(4);
      photos.cancel(cancelled);
      expect(await cancelled.attempt, contains('Cancelled'));
      final nextThumb = editor.thumbnails.fetch('thumb-2');
      await resizer.waitForRequest(2);
      final last = upload(5);
      await resizer.waitForRequest(5);

      finishUpload.send(true);
      expect(await first.attempt, isNull);
      final (_, finishNextThumb) = await worker(2);
      expect(active, {1, 2});
      finishThumb.send(true);
      expect((await thumbnail).bytes, [1]);
      final (_, finishLast) = await worker(5);
      expect(active, {2, 5});
      finishNextThumb.send(true);
      finishLast.send(true);
      expect((await nextThumb).bytes, [2]);
      expect(await last.attempt, isNull);
      expect(started.containsKey(4), isFalse);
      expect(peak, 2);
    },
  );
}
