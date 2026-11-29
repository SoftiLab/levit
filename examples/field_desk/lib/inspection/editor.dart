import 'dart:async';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/widgets.dart';
import 'package:levit_flutter/levit_flutter.dart';
import 'package:uuid/uuid.dart';
import '../data/repository.dart';
import '../data/work_order.dart';

class InspectionController extends LevitController {
  InspectionController(this.repo, WorkOrder order, String note)
    : draft = LxVar(order, name: 'draft'),
      privateNote = LxVar(note, isSensitive: true, name: 'privateNote');
  final WorkRepository repo;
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

  void changed({
    String? result,
    String? note,
    bool? closed,
    List<Attachment>? attachments,
  }) {
    Levit.batch(() {
      draft.value = draft().edit(
        result: result,
        closed: closed,
        attachments: attachments,
      );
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
      await repo.delete(draft().id);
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
      changed(
        attachments: [
          ...draft().attachments,
          Attachment.fromBytes(const Uuid().v4(), file.name, bytes),
        ],
      );
    } catch (e) {
      if (!isClosed) status.value = 'Attachment failed: $e';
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
