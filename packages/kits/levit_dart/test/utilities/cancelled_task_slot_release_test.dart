import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:levit_dart/levit_dart.dart';
import 'package:levit_dart/tasks.dart';
import 'package:test/test.dart';

class _Search extends LevitController with LevitTasksMixin {}

void main() {
  /// Fills every slot of [engine] with running work that ignores cancellation.
  List<Completer<void>> occupy(FakeAsync clock, LevitTaskEngine engine) {
    final gates = [
      for (var i = 0; i < engine.maxConcurrent; i++) Completer<void>(),
    ];
    for (final (i, gate) in gates.indexed) {
      engine.schedule<void>((_) => gate.future, id: 'work-$i').ignore();
    }
    clock.flushMicrotasks();
    return gates;
  }

  group('Cancelled work that does not stop', () {
    test('lets the newest search start after superseded ones hang', () {
      fakeAsync((clock) {
        final controller = _Search()..onInit();
        for (var i = 0; i < 8; i++) {
          controller
              .runLatestOrNull('search', (_) => Completer<int>().future)
              .ignore();
          clock.flushMicrotasks();
        }
        int? result;
        controller.runLatest('search', (_) async => 42).then((value) {
          result = value;
        });

        clock.elapse(const Duration(milliseconds: 999));
        expect(result, isNull);
        clock.elapse(const Duration(milliseconds: 1));
        expect(result, 42);
      });
    });

    test('releases its slot when it is cancelled while others wait', () {
      fakeAsync((clock) {
        final engine = LevitTaskEngine(maxConcurrent: 2);
        occupy(clock, engine);
        var started = 0;
        for (var i = 0; i < 2; i++) {
          engine.schedule<void>((_) => started++);
        }
        clock.elapse(const Duration(minutes: 1));
        expect(started, 0);

        engine.cancel('work-0');
        clock.elapse(const Duration(seconds: 1));

        expect(started, 2);
        expect(engine.runningCount, 2);
      });
    });

    test('keeps its slot while nothing waits, without a timer', () {
      fakeAsync((clock) {
        final engine = LevitTaskEngine(maxConcurrent: 1);
        occupy(clock, engine);
        engine.cancelAll();
        clock.flushMicrotasks();

        expect(clock.pendingTimers, isEmpty);
      });
    });

    test('ends without affecting the work that took its slot', () {
      fakeAsync((clock) {
        final engine = LevitTaskEngine(maxConcurrent: 1);
        final old = occupy(clock, engine).single;
        engine.cancel('work-0');
        final gate = Completer<void>();
        engine.schedule<void>((_) => gate.future);
        clock.elapse(const Duration(seconds: 1));
        expect(engine.runningCount, 2);

        old.complete();
        clock.flushMicrotasks();
        expect(engine.runningCount, 1);

        var started = false;
        engine.schedule<void>((_) => started = true);
        clock.elapse(const Duration(minutes: 1));
        expect(started, isFalse, reason: 'the only slot is in use');

        gate.complete();
        clock.flushMicrotasks();
        expect(started, isTrue);
      });
    });

    test('that stops in time never overlaps its replacement', () {
      fakeAsync((clock) {
        final engine = LevitTaskEngine(maxConcurrent: 1);
        final old = occupy(clock, engine).single;
        final events = <String>[];
        old.future.then((_) => events.add('old ended'));
        engine.schedule<void>(
          (_) => events.add('new started'),
          id: 'work-0',
          conflictPolicy: LevitTaskConflictPolicy.restart,
        );

        clock.elapse(const Duration(milliseconds: 900));
        old.complete();
        clock.flushMicrotasks();

        expect(events, ['old ended', 'new started']);
        clock.elapse(const Duration(seconds: 1));
        expect(clock.pendingTimers, isEmpty);
      });
    });

    test('keeps its slot for as long as the engine is told to wait', () {
      fakeAsync((clock) {
        final engine =
            LevitTaskEngine(maxConcurrent: 1, cancellationGrace: null);
        occupy(clock, engine);
        engine.cancelAll();
        var started = false;
        engine.schedule<void>((_) => started = true);
        clock.elapse(const Duration(hours: 1));
        expect(started, isFalse);

        engine.cancellationGrace = const Duration(seconds: 5);
        clock.elapse(const Duration(seconds: 5));
        expect(started, isTrue);
      });
    });

    test('is still awaited when the engine closes', () {
      fakeAsync((clock) {
        final engine = LevitTaskEngine(maxConcurrent: 1);
        final old = occupy(clock, engine).single;
        engine.cancelAll();
        engine.schedule<void>((_) {}).ignore();
        var closed = false;
        engine.dispose().then((_) => closed = true);
        clock.elapse(const Duration(minutes: 1));
        expect(closed, isFalse);
        expect(clock.pendingTimers, isEmpty);

        old.complete();
        clock.flushMicrotasks();
        expect(closed, isTrue);
      });
    });
  });

  test('a negative cancellation grace is rejected', () {
    const negative = Duration(seconds: -1);
    expect(
      () => LevitTaskEngine(maxConcurrent: 1, cancellationGrace: negative),
      throwsArgumentError,
    );
    final engine = LevitTaskEngine(maxConcurrent: 1);
    expect(() => engine.cancellationGrace = negative, throwsArgumentError);
    expect(engine.cancellationGrace, const Duration(seconds: 1));
  });
}
