import 'dart:convert';
import 'package:levit_flutter/levit_flutter.dart';
import 'package:sembast/sembast.dart';
import 'work_order.dart';

typedef ImportResult = ({int added, int skipped, List<String> conflicts});

/// Metadata kept in picker order. The payload is stored separately by order and ID.
final class Evidence {
  const Evidence(this.id, this.name, this.position, this.photo);
  final String id, name;
  final int position;
  final bool photo;
  Json toJson() => {
    'id': id,
    'name': name,
    'position': position,
    'photo': photo,
  };
  factory Evidence.fromJson(Json row) => Evidence(
    row['id'] as String,
    row['name'] as String,
    row['position'] as int,
    row['photo'] as bool,
  );
}

abstract interface class WorkRepository implements LevitDisposable {
  Stream<List<WorkOrder>> watchOrders();
  Stream<List<Evidence>> watchFiles(String id);
  Future<WorkOrder> get(String id);
  Future<String> note(String id);
  Future<void> save(WorkOrder order, String privateNote);
  Future<int> reservePositions(String id, int count);
  Future<void> addAttachment(
    String id,
    Attachment file,
    int position, {
    required bool photo,
  });
  Future<void> removeAttachment(String id, String fileId);
  Future<Attachment> attachment(String id, String fileId);
  Future<Map<String, List<Evidence>>> filesFor(List<String> ids);
  Future<WorkOrder> reportOrder(String id, Map<String, String> requiredFiles);
  Future<void> delete(String id);
  Future<ImportResult> importReport(String text);
}

final class LocalRepository implements WorkRepository {
  LocalRepository._(this.db);
  final Database db;
  static final _orders = stringMapStoreFactory.store('orders');
  static final _notes = StoreRef<String, String>('private_notes');
  static final _meta = StoreRef<String, int>('metadata');
  static final _contents = StoreRef<String, String>('attachment_bytes');
  static RecordRef<String, String> _blob(String id, String fileId) =>
      _contents.record(jsonEncode([id, fileId]));
  static List<Evidence> _files(Json row) => [
    for (final file in row['files'] as List) Evidence.fromJson(file as Json),
  ];

  static Future<Json> _row(DatabaseClient client, String id) async =>
      await _orders.record(id).get(client) ??
      (throw StateError('Work order $id was removed'));

  static Future<LocalRepository> open(
    DatabaseFactory factory,
    String path,
  ) async {
    final db = await factory.openDatabase(path);
    try {
      await db.transaction((txn) async {
        final seed = _meta.record('seedVersion');
        if (!await seed.exists(txn)) {
          for (final order in seedOrders) {
            await _orders.record(order.id).put(txn, order.toJson());
          }
          await seed.put(txn, 1);
        }
        final schema = _meta.record('evidenceVersion');
        if (!await schema.exists(txn)) {
          for (final row in await _orders.find(txn)) {
            await _storeOrder(txn, WorkOrder.parse(row.value));
          }
          await schema.put(txn, 1);
        }
      });
      return LocalRepository._(db);
    } catch (_) {
      await db.close();
      rethrow;
    }
  }

  static Future<void> _storeOrder(DatabaseClient txn, WorkOrder order) async {
    final files = <Evidence>[];
    for (final attachment in order.attachments) {
      final data = attachment.content;
      // JPEG and PNG signatures in the version 1 base64 field.
      final photo = data.startsWith('/9j/') || data.startsWith('iVBORw0KGgo');
      files.add(Evidence(attachment.id, attachment.name, files.length, photo));
      await _blob(order.id, attachment.id).put(txn, data);
    }
    await _orders.record(order.id).put(txn, {
      ...order.edit(attachments: []).toJson(),
      'files': [for (final file in files) file.toJson()],
      'nextPosition': files.length,
    });
  }

  @override
  Stream<List<WorkOrder>> watchOrders() => _orders
      .query()
      .onSnapshots(db)
      .map((rows) => [for (final row in rows) WorkOrder.parse(row.value)]);
  @override
  Stream<List<Evidence>> watchFiles(String id) => _orders
      .record(id)
      .onSnapshot(db)
      .map((row) => row == null ? <Evidence>[] : _files(row.value));
  @override
  Future<WorkOrder> get(String id) async => WorkOrder.parse(await _row(db, id));
  @override
  Future<String> note(String id) async => await _notes.record(id).get(db) ?? '';
  @override
  Future<void> save(WorkOrder order, String privateNote) =>
      db.transaction((txn) async {
        await _row(txn, order.id);
        await _orders.record(order.id).update(txn, {
          'result': order.result,
          'closed': order.closed,
        });
        await _notes.record(order.id).put(txn, privateNote);
      });

  @override
  Future<int> reservePositions(String id, int count) =>
      db.transaction((txn) async {
        final row = await _row(txn, id);
        final first = row['nextPosition'] as int;
        await _orders.record(id).update(txn, {'nextPosition': first + count});
        return first;
      });

  @override
  Future<void> addAttachment(
    String id,
    Attachment file,
    int position, {
    required bool photo,
  }) => db.transaction((txn) async {
    final files = _files(await _row(txn, id));
    if (files.any((f) => f.id == file.id)) return;
    files.add(Evidence(file.id, file.name, position, photo));
    files.sort((a, b) => a.position.compareTo(b.position));
    await _blob(id, file.id).put(txn, file.content);
    await _orders.record(id).update(txn, {
      'files': [for (final f in files) f.toJson()],
    });
  });
  @override
  Future<void> removeAttachment(String id, String fileId) =>
      db.transaction((txn) async {
        final files = _files(await _row(txn, id));
        await _orders.record(id).update(txn, {
          'files': [
            for (final f in files)
              if (f.id != fileId) f.toJson(),
          ],
        });
        await _blob(id, fileId).delete(txn);
      });

  static Future<Attachment> _load(
    DatabaseClient client,
    String id,
    Evidence file,
  ) async {
    final content = await _blob(id, file.id).get(client);
    if (content == null) throw StateError('Missing attachment: ${file.name}');
    return Attachment(file.id, file.name, content);
  }

  @override
  Future<Attachment> attachment(String id, String fileId) =>
      db.transaction((txn) async {
        final file = _files(
          await _row(txn, id),
        ).where((f) => f.id == fileId).firstOrNull;
        if (file == null) throw StateError('Attachment was removed: $fileId');
        return _load(txn, id, file);
      });

  @override
  Future<Map<String, List<Evidence>>> filesFor(List<String> ids) =>
      db.transaction(
        (txn) async => {for (final id in ids) id: _files(await _row(txn, id))},
      );

  static Future<WorkOrder> _hydrate(
    DatabaseClient txn,
    Json row, [
    Map<String, String>? requiredFiles,
  ]) async {
    final order = WorkOrder.parse(row), files = _files(row);
    if (requiredFiles != null) {
      final saved = files.map((file) => file.id).toSet();
      for (final item in requiredFiles.entries) {
        if (!saved.contains(item.key)) {
          throw StateError('Attachment was removed: ${item.value}');
        }
      }
    }
    return order.edit(
      attachments: [
        for (final file in files)
          if (requiredFiles == null || requiredFiles.containsKey(file.id))
            await _load(txn, order.id, file),
      ],
    );
  }

  @override
  Future<WorkOrder> reportOrder(String id, Map<String, String> requiredFiles) =>
      db.transaction(
        (txn) async => _hydrate(txn, await _row(txn, id), requiredFiles),
      );

  @override
  Future<void> delete(String id) => db.transaction((txn) async {
    for (final f in _files(await _row(txn, id))) {
      await _blob(id, f.id).delete(txn);
    }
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
        final existing = await _orders.record(order.id).get(txn);
        if (existing == null) {
          await _storeOrder(txn, order);
          added++;
        } else if (jsonEncode((await _hydrate(txn, existing)).toJson()) ==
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
