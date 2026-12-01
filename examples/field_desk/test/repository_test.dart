import 'dart:typed_data';
import 'package:field_desk/data/repository.dart';
import 'package:field_desk/data/work_order.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sembast/sembast_memory.dart';

void main() {
  test(
    'report round trip preserves bytes, skips duplicates and keeps conflicting edits and private notes',
    () async {
      final repo = await LocalRepository.open(
        newDatabaseFactoryMemory(),
        'dispatch',
      );
      addTearDown(repo.dispose);
      final order = seedOrders.first.edit(
        result: 'Pressure checked',
        closed: true,
        attachments: [
          Attachment.fromBytes(
            'a1',
            'gauge.bin',
            Uint8List.fromList([0, 255, 8]),
          ),
        ],
      );
      await repo.save(order, 'private reading');
      await repo.addAttachment(
        order.id,
        order.attachments.single,
        await repo.reservePositions(order.id, 1),
        photo: false,
      );
      final report = encodeReport([order]);
      expect(report, isNot(contains('private reading')));
      expect((await repo.importReport(report)).skipped, 1);
      await repo.save(
        order.edit(result: 'Locally corrected'),
        'private reading',
      );
      final r = await repo.importReport(report);
      expect(r.conflicts, [order.id]);
      expect((await repo.get(order.id)).result, 'Locally corrected');
      expect(await repo.note(order.id), 'private reading');
      await repo.delete(order.id);
      expect((await repo.importReport(report)).added, 1);
      expect(
        (await repo.reportOrder(order.id, {'a1': 'gauge.bin'})).toJson(),
        order.toJson(),
      );
      expect(await repo.note(order.id), '');
    },
  );
  test(
    'invalid and duplicate records reject the whole import before any insert',
    () async {
      final repo = await LocalRepository.open(
        newDatabaseFactoryMemory(),
        'dispatch',
      );
      addTearDown(repo.dispose);
      final o = seedOrders.first;
      await repo.delete(o.id);
      for (final payload in [
        encodeReport([o, o]),
        encodeReport([o]).replaceFirst('"closed": false', '"closed": "false"'),
        encodeReport([o]).replaceFirst('"version": 1', '"version": 2'),
      ]) {
        await expectLater(repo.importReport(payload), throwsFormatException);
        await expectLater(repo.get(o.id), throwsStateError);
      }
    },
  );
}
