import 'dart:async';
import 'package:field_desk/data/repository.dart';
import 'package:field_desk/data/work_order.dart';
import 'package:field_desk/inspection/editor.dart';
import 'package:field_desk/photos/images.dart';
import 'package:field_desk/photos/queue.dart';
import 'package:field_desk/workspace/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter/levit_testing.dart';

class _LiveRepository extends Fake implements WorkRepository {
  final orders = StreamController<List<WorkOrder>>.broadcast(sync: true);
  final files = StreamController<List<Evidence>>.broadcast(sync: true);
  @override
  Stream<List<WorkOrder>> watchOrders() => orders.stream;
  @override
  Stream<List<Evidence>> watchFiles(String id) => files.stream;
  @override
  Future<void> dispose() async {
    await orders.close();
    await files.close();
  }
}

void main() {
  test(
    'live queries retain rows through errors and unsubscribe at their owning boundary',
    () async {
      Levit.enableAutoLinking();
      final repo = _LiveRepository();
      addTearDown(repo.dispose);
      final scope = Levit.createScope('Work orders');
      addTearDown(scope.dispose);
      final resizer = scope.put(PhotoResizer.new);
      final photos = scope.put(() => PhotoQueueController(repo, resizer));
      final workspace = scope.put(
        () => WorkspaceController(
          repo,
          filterStore.findIn(scope),
          selectionStore.findIn(scope),
          photos,
        ),
      );
      final order = seedOrders.first;
      expect(workspace.orderSnapshots.isLoading, isTrue);
      repo.orders.add([order]);
      workspace.toggle(order.id);
      final entry = workspace.orderEntry(order.id);
      repo.orders.addError(StateError('Offline'));
      expect(workspace.orderSnapshots.isError, isTrue);
      expect(entry.value, same(order));
      expect(workspace.selected, contains(order.id));
      repo.orders.add([]);
      expect(workspace.orderSnapshots.isSuccess, isTrue);
      expect(entry.value, isNull);
      expect(workspace.selected, isEmpty);

      final route = scope.createScope('Inspection');
      final editor = route.put(
        () => InspectionController(repo, order, '', photos, resizer),
      );
      void observe() {}
      expect(repo.files.hasListener, isFalse);
      editor.files.addListener(observe);
      const file = Evidence('valve', 'valve.jpg', 0, true);
      repo.files.add([file]);
      repo.files.addError(StateError('Evidence offline'));
      expect(editor.files.isError, isTrue);
      expect(editor.files.status.lastValue, [file]);
      expect(editor.status(), 'Saved locally');
      editor.files.removeListener(observe);
      expect(repo.files.hasListener, isFalse);
      editor.files.addListener(observe);
      repo.files.add([]);
      expect(editor.files.status.valueOrNull, isEmpty);
      await route.dispose();
      expect(repo.files.hasListener, isFalse);
      expect(repo.orders.hasListener, isTrue);
      await scope.dispose();
      expect(repo.orders.hasListener, isFalse);
    },
  );
}
