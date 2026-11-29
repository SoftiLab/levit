import 'dart:convert';
import 'package:levit_flutter/levit_flutter.dart';
import 'package:sembast/sembast.dart';
import 'work_order.dart';

typedef ImportResult = ({int added, int skipped, List<String> conflicts});

abstract interface class WorkRepository implements LevitDisposable {
  Stream<List<WorkOrder>> watchOrders();
  Future<WorkOrder> get(String id);
  Future<String> note(String id);
  Future<void> save(WorkOrder order, String privateNote);
  Future<void> delete(String id);
  Future<ImportResult> importReport(String text);
}

final class LocalRepository implements WorkRepository {
  LocalRepository._(this.db);
  final Database db;
  static final _orders = stringMapStoreFactory.store('orders');
  static final _notes = StoreRef<String, String>('private_notes');
  static final _meta = StoreRef<String, int>('metadata');

  static Future<LocalRepository> open(
    DatabaseFactory factory,
    String path,
  ) async {
    final db = await factory.openDatabase(path);
    try {
      await db.transaction((txn) async {
        final seed = _meta.record('seedVersion');
        if (await seed.exists(txn)) return;
        for (final order in seedOrders) {
          await _orders.record(order.id).put(txn, order.toJson());
        }
        await seed.put(txn, 1);
      });
      return LocalRepository._(db);
    } catch (_) {
      await db.close();
      rethrow;
    }
  }

  @override
  Stream<List<WorkOrder>> watchOrders() => _orders
      .query()
      .onSnapshots(db)
      .map((rows) => [for (final row in rows) WorkOrder.parse(row.value)]);
  @override
  Future<WorkOrder> get(String id) async {
    final row = await _orders.record(id).get(db);
    if (row == null) throw StateError('Work order $id was removed');
    return WorkOrder.parse(row);
  }

  @override
  Future<String> note(String id) async => await _notes.record(id).get(db) ?? '';
  @override
  Future<void> save(WorkOrder order, String privateNote) => db.transaction((
    txn,
  ) async {
    final record = _orders.record(order.id);
    if (!await record.exists(txn)) throw StateError('Work order was removed');
    await record.put(txn, order.toJson());
    await _notes.record(order.id).put(txn, privateNote);
  });
  @override
  Future<void> delete(String id) => db.transaction((txn) async {
    await _orders.record(id).delete(txn);
    await _notes.record(id).delete(txn);
  });
  @override
  Future<ImportResult> importReport(String text) async {
    final orders = decodeReport(text);
    return db.transaction((txn) async {
      var added = 0, skipped = 0;
      final conflicts = <String>[];
      for (final order in orders) {
        final record = _orders.record(order.id),
            existing = await record.get(txn);
        if (existing == null) {
          await record.put(txn, order.toJson());
          added++;
        } else if (jsonEncode(WorkOrder.parse(existing).toJson()) ==
            jsonEncode(order.toJson())) {
          skipped++;
        } else {
          conflicts.add(order.id);
        }
      }
      return (added: added, skipped: skipped, conflicts: conflicts);
    });
  }

  @override
  Future<void> dispose() => db.close();
}
