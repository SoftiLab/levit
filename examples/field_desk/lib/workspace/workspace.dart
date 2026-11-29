import 'dart:async';
import 'dart:convert';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:levit_flutter/levit_flutter.dart';
import 'package:levit_flutter/tasks.dart';
import 'package:levit_monitor/levit_monitor.dart';
import '../data/platform.dart';
import '../data/repository.dart';
import '../data/work_order.dart';

final filterStore = LevitStore((_) => ''.lx.named('search'));

final selectionStore = LevitStore((_) => <String>{}.lx.named('selectedOrders'));

class WorkspaceController extends LevitController with LevitTasksMixin {
  WorkspaceController(this.repository, this.search, this.selected);
  final WorkRepository repository;
  final LxVar<String> search;
  final orders = <String, WorkOrder>{}.lx.named('orders');
  final LxSet<String> selected;
  final _entries = <String, LxMapEntry<WorkOrder>>{};
  LxMapEntry<WorkOrder> orderEntry(String id) =>
      _entries.putIfAbsent(id, () => orders.entry(id));
  final loading = true.lx, reports = false.lx;
  final loadError = LxVar<String?>(null);
  final busy = false.lx.named('exporting');
  final progress = 0.0.lx.named('progress');
  final message = ''.lx.named('reportStatus');
  final published = <String>[].lx.named('publishedOrders');
  String? _report;
  String? get report => _report;
  late final visible = computed(() {
    final query = search().trim().toLowerCase();
    return orders.values
        .where(
          (o) => '${o.id} ${o.title} ${o.site}'.toLowerCase().contains(query),
        )
        .toList();
  }, name: 'visibleOrders');
  late final closedCount = computed(
    () => orders.values.where((o) => o.closed).length,
    name: 'closedCount',
  );

  LevitTaskGroup? _export;
  bool _failNext = false;
  Completer<void>? _hold;
  void stageRetry() {
    if (kDebugMode) _failNext = true;
  }

  void holdNext() {
    if (kDebugMode) _hold ??= Completer<void>();
  }

  void release() {
    _hold?.complete();
    _hold = null;
  }

  @override
  void onInit() {
    super.onInit();
    own(
      repository.watchOrders().listen(
        (rows) {
          Levit.batch(() {
            orders.value = {for (final row in rows) row.id: row};
            selected.removeWhere((id) => !orders.containsKey(id));
            _entries.removeWhere((id, _) => !orders.containsKey(id));
            loading.value = false;
            loadError.value = null;
          });
        },
        onError: (Object e) {
          loading.value = false;
          loadError.value = e.toString();
        },
      ),
    );
  }

  void toggle(String id) {
    if (!selected.remove(id)) selected.add(id);
  }

  void cancel() => _export?.cancel();
  Future<void> export() async {
    final ids = selected.toList()..sort();
    if (_export != null || ids.isEmpty) return;
    final group = _export = LevitTaskGroup(
      engine: taskEngine,
      parent: taskGroup,
      name: 'Field report',
    );
    busy.value = true;
    progress.value = 0;
    message.value = 'Preparing report';
    try {
      final prepared = await group.run(
        (g) => g.schedule(
          (ctx) async {
            if (kDebugMode && _failNext) {
              _failNext = false;
              throw const _RetryExport();
            }
            final records = <WorkOrder>[];
            for (final id in ids) {
              ctx.throwIfCancelled();
              records.add(await repository.get(id));
              ctx.throwIfCancelled();
              final fraction = records.length / ids.length;
              ctx.reportProgress(fraction);
              progress.value = fraction;
              final hold = _hold;
              if (kDebugMode && records.length == 1 && hold != null) {
                await Future.any([hold.future, ctx.cancelled]);
                ctx.throwIfCancelled();
              }
            }
            return encodeReport(records);
          },
          id: 'prepare-report',
          retryPolicy: LevitRetryPolicy(
            maxRetries: 1,
            initialDelay: Duration.zero,
            jitter: 0,
            shouldRetry: (e, _) => e is _RetryExport,
          ),
        ),
      );
      _report = prepared;
      published.value = ids;
      message.value = 'Report ready';
      LevitMonitor.log('Field report prepared');
    } on LevitTaskCancelledException {
      message.value = 'Export cancelled';
    } catch (e) {
      message.value = 'Export failed: $e';
    } finally {
      release();
      _export = null;
      busy.value = false;
    }
  }

  Future<void> saveFile() async {
    final content = _report;
    if (content == null) return;
    try {
      final file = XFile.fromData(
        Uint8List.fromList(utf8.encode(content)),
        mimeType: 'application/json',
        name: 'field-report.json',
      );
      if (await deliverReport(file)) message.value = 'Report saved';
    } catch (e) {
      message.value = 'Save failed: $e';
    }
  }

  Future<void> importFile() async {
    try {
      final file = await openFile(
        acceptedTypeGroups: [
          const XTypeGroup(
            label: 'Field report',
            extensions: ['json'],
            uniformTypeIdentifiers: ['public.json'],
          ),
        ],
      );
      if (file == null) return;
      final r = await repository.importReport(await file.readAsString());
      message.value =
          '${r.added} imported · ${r.skipped} already present${r.conflicts.isEmpty ? '' : ' · Conflicts: ${r.conflicts.join(', ')}'}';
    } catch (e) {
      message.value = 'Import failed: $e';
    }
  }

  @override
  Future<void> onBeforeClose() async {
    cancel();
    release();
    await super.onBeforeClose();
  }
}

class _RetryExport implements Exception {
  const _RetryExport();
}
