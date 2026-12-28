import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:levit_dart/levit_dart.dart' show LevitDisposalException;
import 'package:levit_dart/tasks.dart';
import 'package:test/test.dart';

void main() {
  test(
      'overlap keeps joins attached to the right task and releases keys for reuse',
      () async {
    final engine = LevitTaskEngine(maxConcurrent: 2);
    final first = Completer<int>();
    final second = Completer<int>();
    final a = engine.submit<int>((_) => first.future, id: 'a');
    final b = engine.submit<int>((_) => second.future, id: 'b');
    final joined = engine.schedule<int>((_) => fail('should join a'),
        id: 'a', conflictPolicy: LevitTaskPolicy.join);
    expect(engine.runningCount, 2);
    second.complete(2);
    expect(await b.result, 2);
    expect(engine.runningCount, 1);
    first.complete(1);
    expect(await joined, 1);
    expect(await a.result, 1);
    expect(engine.runningCount, 0);
    expect(await engine.submit<int>((_) => 3, id: 'a').result, 3);
    await engine.dispose();
  });

  test('a timed out drain leaves concurrent callers waiting for runner cleanup',
      () {
    fakeAsync((clock) {
      final engine = LevitTaskEngine(maxConcurrent: 1);
      final release = Completer<void>();
      final cleanup = Completer<void>();
      final events = <String>[];
      engine.schedule<void>((_) async {
        try {
          await release.future;
        } finally {
          await cleanup.future;
          events.add('cleanup');
        }
      }).ignore();
      clock.flushMicrotasks();
      engine
          .drain(timeout: const Duration(seconds: 1))
          .catchError((Object error) {
        expect(error, isA<LevitDisposalException>());
        events.add('timeout');
      });
      engine.drain().then((_) => events.add('drained'));
      release.complete();
      clock.elapse(const Duration(seconds: 1));
      expect(events, ['timeout']);
      engine.drain().then((_) => events.add('again'));
      clock.flushMicrotasks();
      expect(events, ['timeout']);
      cleanup.complete();
      clock.flushMicrotasks();
      expect(events, ['timeout', 'cleanup', 'drained', 'again']);
      expect(clock.pendingTimers, isEmpty);
    });
  });

  test('successive slot holders each get their own grace period', () {
    fakeAsync((clock) {
      final first = Completer<void>(), second = Completer<void>();
      final engine = LevitTaskEngine(
          maxConcurrent: 1, cancellationGrace: const Duration(seconds: 1));
      void start(FutureOr<void> Function() run) {
        engine
            .schedule<void>((_) => run(),
                id: 'one', conflictPolicy: LevitTaskPolicy.restart)
            .ignore();
        clock.flushMicrotasks();
      }

      start(() => first.future);
      start(() => second.future);
      clock.elapse(const Duration(milliseconds: 100));
      first.complete();
      clock.flushMicrotasks();
      clock.elapse(const Duration(milliseconds: 10));
      final queuedAt = clock.elapsed;
      Duration? waited;
      start(() {
        waited = clock.elapsed - queuedAt;
      });
      clock.elapse(const Duration(seconds: 2));
      second.complete();
      clock.flushMicrotasks();
      engine.dispose().ignore();
      clock.flushMicrotasks();
      expect(waited, const Duration(seconds: 1));
    });
  });

  test('withdrawing the only waiter resets the cancelled runner grace', () {
    fakeAsync((clock) {
      const grace = Duration(seconds: 1);
      final engine =
          LevitTaskEngine(maxConcurrent: 1, cancellationGrace: grace);
      final gate = Completer<void>();
      final runner = engine.submit<void>((_) => gate.future);
      clock.flushMicrotasks();
      runner.cancel();
      final waiter = engine.submit<void>((_) => fail('cancelled while queued'));
      clock.elapse(grace ~/ 2);
      waiter.cancel();
      clock.flushMicrotasks();
      expect(clock.pendingTimers, isEmpty);
      clock.elapse(grace);
      var started = false;
      engine.schedule<void>((_) => started = true).ignore();
      clock.elapse(grace ~/ 2);
      expect(started, isFalse);
      clock.elapse(grace ~/ 2);
      expect(started, isTrue);
      gate.complete();
      clock.flushMicrotasks();
      engine.dispose().ignore();
      clock.flushMicrotasks();
    });
  });

  test('concurrent cancelled runners keep independent grace deadlines', () {
    fakeAsync((clock) {
      const grace = Duration(seconds: 1);
      final engine =
          LevitTaskEngine(maxConcurrent: 2, cancellationGrace: grace);
      final gates = [Completer<void>(), Completer<void>()];
      for (final (index, gate) in gates.indexed) {
        engine.schedule<void>((_) => gate.future, id: 'runner-$index').ignore();
      }
      final started = <Duration>[];
      final finish = Completer<void>();
      for (var i = 0; i < 2; i++) {
        engine.schedule<void>((_) {
          started.add(clock.elapsed);
          return finish.future;
        }).ignore();
      }
      clock.flushMicrotasks();
      engine.cancel('runner-0');
      clock.elapse(grace ~/ 2);
      engine.cancel('runner-1');
      clock.elapse(grace ~/ 2);
      expect(started, [grace]);
      clock.elapse(grace ~/ 2);
      expect(started, [grace, grace + grace ~/ 2]);
      expect(engine.runningCount, 4);
      finish.complete();
      var drained = false;
      engine.dispose().then((_) => drained = true);
      clock.flushMicrotasks();
      expect(drained, isFalse);
      for (final gate in gates) {
        gate.complete();
      }
      clock.flushMicrotasks();
      expect(drained, isTrue);
      expect(clock.pendingTimers, isEmpty);
    });
  });

  for (final observe in ['result', 'outcome', 'neither']) {
    test('a joined submission observes $observe on shared failure', () async {
      final errors = <Object>[];
      final failure = StateError('failed');
      Object? caught;
      await runZonedGuarded(() async {
        final engine = LevitTaskEngine(maxConcurrent: 1);
        final gate = Completer<void>();
        Future<int> run(LevitTaskContext _) async {
          await gate.future;
          throw failure;
        }

        unawaited(engine.schedule<int>(run, id: 'job'));
        final join = engine.submit<int>(run,
            id: 'job', conflictPolicy: LevitTaskPolicy.join);
        gate.complete();
        if (observe == 'result') {
          try {
            await join.result;
          } catch (e) {
            caught = e;
          }
        } else if (observe == 'outcome') {
          caught = (await join.outcome as LevitTaskFailure<int>).error;
        } else {
          unawaited(join.result);
        }
        await Future<void>.delayed(Duration.zero);
        await engine.dispose();
      }, (e, _) => errors.add(e));
      expect(caught, observe == 'neither' ? isNull : same(failure));
      expect(errors, observe == 'neither' ? [same(failure)] : isEmpty);
    });
  }
}
