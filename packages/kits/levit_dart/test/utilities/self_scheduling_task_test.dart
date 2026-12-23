import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:levit_dart/levit_dart.dart';
import 'package:levit_dart/tasks.dart';
import 'package:test/test.dart';

int _depth(Zone zone) {
  var depth = 0;
  for (Zone? current = zone; current != null; current = current.parent) {
    depth++;
  }
  return depth;
}

void main() {
  // Long enough to overflow the stack if each task nested its own zones.
  const runs = 20000;

  test('cancellation and group completion follow a fake clock', () {
    fakeAsync((clock) {
      final engine = LevitTaskEngine(maxConcurrent: 1);
      final events = <String>[];
      final group = LevitTaskGroup(engine: engine);
      group.run((group) async {
        await group.schedule((context) async {
          await context.cancelled;
          events.add('cancelled');
        });
      }).ignore();
      group.done.then((_) => events.add('done'));

      clock.flushMicrotasks();
      group.cancel();
      clock.flushMicrotasks();

      expect(events, ['cancelled', 'done']);
    });
  });

  group('Tasks that schedule their own successor', () {
    late LevitTaskEngine engine;
    setUp(() => engine = LevitTaskEngine(maxConcurrent: 1));
    tearDown(() => engine.dispose());

    test('from onSuccess keep their zone depth', () async {
      final depths = <int>{};
      final done = Completer<void>();
      var completed = 0;
      void next() {
        engine.schedule((_) async => depths.add(_depth(Zone.current)),
            onSuccess: (_) => ++completed < runs ? next() : done.complete());
      }

      next();
      await done.future;

      // The first task starts outside any other one.
      expect(depths, hasLength(lessThanOrEqualTo(2)));
    });

    test('through a worker they feed keep their zone depth', () async {
      final tick = 0.lx;
      final depths = <int>{};
      final done = Completer<void>();
      final worker = LxWorker(tick, (int value) async {
        depths.add(_depth(Zone.current));
        if (value == runs) return done.complete();
        await engine.schedule((_) async {
          await null;
          tick.value++;
        });
      });

      tick.value++;
      await done.future;

      expect(depths, hasLength(lessThanOrEqualTo(2)));
      await worker.close();
    });

    test('through a worker bound to a scope keep their zone depth', () async {
      final scope = LevitScope.root('jobs');
      final tick = 0.lx;
      final depths = <int>{};
      final done = Completer<void>();
      final worker = LxWorker(tick, (int value) async {
        depths.add(_depth(Zone.current));
        if (value == runs) return done.complete();
        await scope.run(() async {
          await null;
          tick.value++;
        });
      });

      tick.value++;
      await done.future;

      expect(depths, hasLength(lessThanOrEqualTo(2)));
      await worker.close();
      await scope.dispose();
    });
  });
}
