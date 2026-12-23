import 'dart:async';

import 'package:levit_reactive/levit_reactive.dart';
import 'package:levit_reactive/spi.dart';
import 'package:test/test.dart';

int _depth(Zone zone) {
  var depth = 0;
  for (Zone? current = zone; current != null; current = current.parent) {
    depth++;
  }
  return depth;
}

void main() {
  // Long enough to overflow the stack if each run nested its own zone.
  const runs = 20000;

  group('Work that triggers its own next run', () {
    test('a worker keeps its zone depth', () async {
      final tick = 0.lx;
      final unrelated = 1.lx;
      final depths = <int>{};
      final done = Completer<void>();
      final worker = LxWorker(tick, (int value) async {
        depths.add(_depth(Zone.current));
        await null;
        expect(LxComputed(() => unrelated.value).value, 1);
        value < runs ? tick.value++ : done.complete();
      });

      tick.value++;
      await done.future;

      expect(depths, hasLength(1));
      await worker.close();
    });

    test('an async computed keeps its zone depth', () async {
      final tick = 0.lx;
      final depths = <int>{};
      final done = Completer<void>();
      final computed = LxComputed.async(() async {
        final value = tick.value;
        depths.add(_depth(Zone.current));
        await null;
        value < runs ? tick.value++ : done.complete();
      });
      computed.addListener(() {});

      await done.future;

      expect(depths, hasLength(1));
      await computed.close();
    });

    test('a worker writing in async batches keeps its zone depth', () async {
      final tick = 0.lx;
      final depths = <int>{};
      final done = Completer<void>();
      final worker = LxWorker(tick, (int value) async {
        depths.add(_depth(Zone.current));
        if (value == runs) return done.complete();
        await Lx.batchAsync(() async {
          await null;
          tick.value++;
        });
      });

      tick.value++;
      await done.future;

      expect(depths, hasLength(1));
      await worker.close();
    });
  });

  group('A run started inside another run', () {
    test('inherits application zone values and error handling', () async {
      final key = Object();
      final first = 0.lx;
      final second = 0.lx;
      final errors = <Object>[];
      final values = <Object?>[];
      final done = Completer<void>();
      final workers = [
        LxWorker(first, (int _) async {
          await null;
          runZoned(() => second.value++, zoneValues: {key: 'inner'});
        }),
        LxWorker(second, (int _) async {
          await null;
          values.add(Zone.current[key]);
          done.complete();
          throw 'reported';
        }),
      ];

      runZonedGuarded(() => first.value++, (error, _) => errors.add(error));
      await done.future;
      await pumpEventQueue();

      expect(values, ['inner']);
      expect(errors, ['reported']);
      for (final worker in workers) {
        await worker.close();
      }
    });

    test('keeps the tracking and batch of the run around it', () async {
      final tracked = 0.lx;
      final computed = LxComputed.async(() async {
        await Lx.batchAsync(() async {
          await null;
          tracked();
        });
        return 0;
      });
      computed.addListener(() {});
      await pumpEventQueue();

      expect(tracked.hasListener, isTrue);
      await computed.close();
    });

    test('cannot close a producer that is still waiting for it', () async {
      final outer = 0.lx;
      final inner = 0.lx;
      Object? error;
      late final LxWorker<int> outerWorker;
      final innerWorker = LxWorker(inner, (int _) async {
        await null;
        try {
          await outerWorker.close();
        } catch (e) {
          error = e;
        }
      });
      final release = Completer<void>();
      outerWorker = LxWorker(outer, (int _) async {
        inner.value++;
        await release.future;
      });

      outer.value++;
      await pumpEventQueue();
      expect(error, isStateError);

      release.complete();
      await innerWorker.close();
      await outerWorker.close();
    });

    test('does not count a finished run as still executing', () async {
      final outer = 0.lx;
      final executing = <bool>[];
      late final LxWorker<int> worker;
      final done = Completer<void>();
      worker = LxWorker(outer, (int _) async {
        Timer.run(() {
          executing.add(LxSpi.isExecuting(worker));
          done.complete();
        });
        executing.add(LxSpi.isExecuting(worker));
      });

      outer.value++;
      await done.future;

      expect(executing, [true, false]);
      await worker.close();
    });
  });

  group('A zone forked for a runtime owner', () {
    test('replaces the Levit zone it starts in and keeps its values', () {
      final application = Zone.current.fork();
      final first = LxSpi.forkZone(application, {#first: 1, #shared: 1});
      final second = LxSpi.forkZone(first, {#second: 2, #shared: 2});

      expect(second.parent, same(application));
      expect([second[#first], second[#second], second[#shared]], [1, 2, 2]);
    });

    test('stays inside a zone that the application opened', () {
      final first = LxSpi.forkZone(Zone.current, {#first: 1});
      final application = first.fork(zoneValues: {#application: true});
      final second = LxSpi.forkZone(application, {#second: 2});

      expect(second.parent, same(application));
      expect([second[#first], second[#application]], [1, true]);
    });

    test('is left out of the application zone', () {
      final application = Zone.current.fork();
      final owner = LxSpi.forkZone(application, {#owner: 1});

      expect(owner.run(() => LxSpi.applicationZone), same(application));
      expect(
        application.run(() => LxSpi.applicationZone),
        same(application),
      );
    });
  });
}
