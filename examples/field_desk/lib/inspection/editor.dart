import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/widgets.dart';
import 'package:levit_flutter/levit_flutter.dart';
import 'package:uuid/uuid.dart';
import 'package:levit_flutter/utilities.dart';
import '../photos/images.dart';
import '../photos/queue.dart';
import '../data/repository.dart';
import '../data/work_order.dart';

/// Keeps image data opaque in monitor snapshots.
final class PhotoPreview {
  const PhotoPreview(this.bytes);
  final Uint8List bytes;
}

class InspectionController extends LevitController {
  InspectionController(
    this.repo,
    WorkOrder order,
    String note,
    this.photos,
    this.resizer,
  ) : orderId = order.id,
      draft = LxVar(order, name: 'draft'),
      privateNote = LxVar(note, isSensitive: true, name: 'privateNote');
  final WorkRepository repo;
  final PhotoQueueController photos;
  final PhotoResizer resizer;
  final String orderId;
  late final LxStream<List<Evidence>> files;
  late final LevitAsyncMap<String, PhotoPreview> thumbnails;
  Future<Uint8List> photoBytes(String id) async =>
      base64Decode((await repo.attachment(orderId, id)).content);

  final LxVar<WorkOrder> draft;
  final LxVar<String> privateNote;
  final revision = 0.lx.named('draftRevision');
  final status = 'Saved locally'.lx;
  final refreshResult = LxFuture<WorkOrder>.idle().named('inspectionQuery');
  Future<void> _writes = Future.value();
  int _saved = 0;
  late final resultInput = own(TextEditingController(text: draft().result));
  late final noteInput = own(TextEditingController(text: privateNote()));
  @override
  void onInit() {
    super.onInit();
    files = own(
      LxStream<List<Evidence>>.defer(
        () => repo.watchFiles(orderId),
      ).named('evidenceFiles'),
    );
    thumbnails = own(
      LevitAsyncMap<String, PhotoPreview>(
        (id, ctx) async {
          final bytes = await photoBytes(id);
          ctx.throwIfCancelled();
          return PhotoPreview(await resizer.resize(bytes, 256, ctx));
        },
        name: 'thumbnail',
        debugKey: (id) => id,
      ),
    );
    own(
      LxWorker.debounce<int>(revision, const Duration(milliseconds: 350), (
        _,
      ) async {
        try {
          await flush();
        } catch (_) {
          /* The draft remains dirty and the view offers retry. */
        }
      }).named('autosaveWorker'),
    );
  }

  void changed({String? result, String? note, bool? closed}) {
    Levit.batch(() {
      draft.value = draft().edit(result: result, closed: closed);
      if (note != null) privateNote.value = note;
      revision.value++;
      status.value = 'Saving changes';
    });
  }

  bool get dirty => revision() != _saved;

  Future<bool> saveBeforeLeaving() async {
    try {
      await flush();
      return !dirty;
    } catch (_) {
      return false;
    }
  }

  Future<bool> deleteOrder() async {
    if (!await saveBeforeLeaving()) return false;
    try {
      await photos.discardOrder(orderId);
      await repo.delete(orderId);
      return true;
    } catch (e) {
      status.value = 'Delete failed: $e';
      return false;
    }
  }

  Future<void> flush() {
    final version = revision(), snapshot = draft(), note = privateNote();
    final next = _writes.then((_) async {
      if (_saved >= version) return;
      try {
        await repo.save(snapshot, note);
        _saved = version;
        if (revision() == version) status.value = 'Saved locally';
      } catch (e) {
        status.value = 'Save failed: $e';
        rethrow;
      }
    });
    _writes = next.catchError((Object _) {});
    return next;
  }

  Future<void> refresh() async {
    try {
      await flush();
      final version = revision();
      refreshResult.restart(repo.get(draft().id));
      final restored = await refreshResult.wait;
      if (!isClosed && revision() == version) {
        draft.value = restored;
        if (resultInput.text != restored.result) {
          resultInput.text = restored.result;
        }
      }
    } catch (e) {
      if (!isClosed) status.value = 'Refresh failed: $e';
    }
  }

  Future<void> attachFile() async {
    try {
      final file = await openFile();
      if (file == null || isClosed) return;
      final bytes = await file.readAsBytes();
      if (isClosed) return;
      final position = await repo.reservePositions(orderId, 1);
      await repo.addAttachment(
        orderId,
        Attachment.fromBytes(const Uuid().v4(), file.name, bytes),
        position,
        photo: false,
      );
    } catch (e) {
      if (!isClosed) status.value = 'Attachment failed: $e';
    }
  }

  Future<void> pickPhotos() async {
    try {
      final picked = await openFiles(
        acceptedTypeGroups: [
          const XTypeGroup(
            label: 'Photos',
            extensions: ['jpg', 'jpeg', 'png'],
            mimeTypes: ['image/jpeg', 'image/png'],
            uniformTypeIdentifiers: ['public.jpeg', 'public.png'],
          ),
        ],
      );
      if (!isClosed) photos.enqueue(orderId, picked);
    } catch (e) {
      if (!isClosed) status.value = 'Photo selection failed: $e';
    }
  }

  Future<void> removeFile(String id) async {
    try {
      await repo.removeAttachment(orderId, id);
    } catch (e) {
      if (!isClosed) status.value = 'Remove failed: $e';
    }
  }

  @override
  Future<void> onBeforeClose() async {
    try {
      await flush();
    } finally {
      await super.onBeforeClose();
    }
  }
}
