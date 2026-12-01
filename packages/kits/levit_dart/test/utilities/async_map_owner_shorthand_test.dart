import 'dart:async';

import 'package:levit_dart/levit_dart.dart';
import 'package:levit_dart/utilities.dart';
import 'package:test/test.dart';

class _PlainQueryController extends LevitController {
  late final items = lxAsyncMap<String, String>(
    (key, _) async => 'plain:$key',
    name: 'plainItems',
  );
}

class _TaskQueryController extends LevitController with LevitTasksMixin {
  final started = Completer<void>();
  final release = Completer<void>();
  bool sawCancelled = false;

  late final items = lxAsyncMap<String, String>(
    (key, ctx) async {
      if (!started.isCompleted) started.complete();
      await Future.any([release.future, ctx.cancelled]);
      sawCancelled = ctx.isCancelled;
      ctx.throwIfCancelled();
      return 'task:$key';
    },
    name: 'taskItems',
  );
}

void main() {
  group('lxAsyncMap owner shorthands', () {
    test('creates an owned LevitAsyncMap on a plain controller', () async {
      final scope = Levit.createScope('plain-async-map');
      final controller = scope.put(_PlainQueryController.new);

      expect(await controller.items.fetch('a'), 'plain:a');
      expect(controller.items.name, 'plainItems');

      await scope.dispose();
      expect(() => controller.items.fetch('b'), throwsStateError);
    });

    test(
      'shares taskEngine automatically on LevitTasksMixin controllers',
      () async {
        final scope = Levit.createScope('task-async-map');
        final controller = scope.put(_TaskQueryController.new);

        final pending = controller.items.fetch('a');
        pending.ignore();
        await controller.started.future;
        expect(controller.taskEngine.runningCount, 1);

        await scope.dispose();
        expect(controller.sawCancelled, isTrue);
      },
    );

    test('creates an owned LevitAsyncMap via LevitRef', () async {
      final store = LevitStore(
        (ref) => ref.lxAsyncMap<int, String>(
          (id, _) async => 'item:$id',
          name: 'storeItems',
        ),
      );
      final scope = Levit.createScope('store-async-map');
      final map = store.findIn(scope);

      expect(await map.fetch(3), 'item:3');
      expect(map.name, 'storeItems');

      await scope.dispose();
      expect(() => map.fetch(4), throwsStateError);
    });
  });
}
