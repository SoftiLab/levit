import 'dart:async';

import 'package:levit_flutter/levit_flutter.dart';
import 'package:levit_flutter/utilities.dart';

/// A borrowed catalog. A search can finish after cancellation is requested.
abstract interface class CatalogRepository {
  /// Changes that may require a fresh read of the current query.
  Stream<({String label, bool hasUpdates})> get syncEvents;

  /// Returns matching names. Abort the transport on [cancelled] when supported.
  Future<List<String>> search(String text, {required Future<void> cancelled});
}

/// The latest query or refresh owns the results, loading state and error.
class CatalogSyncController extends LevitController
    with LevitTasksMixin, LevitTimeMixin {
  CatalogSyncController(this.repo);
  final CatalogRepository repo;

  final query = ''.lx;
  final items = <String>[].lx;
  final syncStatus = 'Synced'.lx;
  final loading = false.lx;
  final error = LxVar<String?>(null);
  int _revision = 0;

  @override
  void onInit() {
    super.onInit();
    LxWorker(query, (text) {
      final revision = ++_revision;
      taskEngine.cancel('catalog');
      debounce('typing', const Duration(milliseconds: 300), () {
        unawaited(_load(text, revision));
      });
    });
    own(repo.syncEvents.listen((event) {
      if (isClosed) return;
      syncStatus.value = event.label;
      if (event.hasUpdates) unawaited(refresh());
    }));
    unawaited(refresh());
  }

  /// Immediately refreshes the current query, superseding pending typing.
  Future<void> refresh() {
    cancelTimer('typing');
    return _load(query(), ++_revision);
  }

  Future<void> _load(String text, int revision) async {
    bool current() => !isClosed && revision == _revision;
    if (!current()) return;
    Levit.batch(() {
      loading.value = true;
      error.value = null;
    });
    if (!current()) return;
    List<String>? result;
    String? failure;
    try {
      result = await runLatestOrNull<List<String>>('catalog', (task) async {
        final List<String> names;
        try {
          names = await repo.search(text, cancelled: task.cancelled);
        } on Exception {
          task.throwIfCancelled();
          rethrow;
        }
        task.throwIfCancelled();
        return names;
      });
    } catch (e) {
      failure = e.toString();
    }
    if (!current()) return;
    Levit.batch(() {
      if (result != null) items.value = result;
      error.value = failure;
      loading.value = false;
    });
  }
}
