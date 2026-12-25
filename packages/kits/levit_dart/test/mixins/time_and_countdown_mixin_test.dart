import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:levit_dart/levit_dart.dart';
import 'package:levit_dart/utilities.dart';
import 'package:test/test.dart';

class TestTimeController extends LevitController with LevitTimeMixin {}

LevitCountdown countdown(
  FakeAsync time, {
  Duration duration = const Duration(seconds: 5),
  Duration interval = const Duration(seconds: 1),
  void Function(Duration)? onTick,
  void Function()? onFinish,
}) =>
    LevitCountdown(
      totalDuration: duration,
      interval: interval,
      stopwatch: time.getClock(DateTime(2026)).stopwatch(),
      onTick: onTick,
      onFinish: onFinish,
    );

class _TimeOwner extends LevitController with LevitTimeMixin {}

class _FailingPreparationOwner extends LevitController {
  @override
  FutureOr<void> onBeforeClose() async {
    await super.onBeforeClose();
    throw StateError('earlier cleanup failed');
  }
}

class _FailingTimeOwner extends _FailingPreparationOwner with LevitTimeMixin {}

mixin _Search on LevitController, LevitTimeMixin, LevitTasksMixin {
  final started = Completer<void>();
  final release = Completer<void>();

  /// Runs a task that keeps the engine draining until [release] completes.
  Future<void> holdOpen() async {
    await runLatestOrNull<void>('hold', (_) {
      started.complete();
      return release.future;
    });
  }

  void search() => unawaited(runLatestOrNull<void>('search', (_) {}));
}

class _TimeFirst extends LevitController
    with LevitTimeMixin, LevitTasksMixin, _Search {}

class _TasksFirst extends LevitController
    with LevitTasksMixin, LevitTimeMixin, _Search {}

class _Timers extends LevitController with LevitTimeMixin {}

class _SlowToClose extends LevitController {
  final release = Completer<void>();

  @override
  FutureOr<void> onBeforeClose() async {
    await super.onBeforeClose();
    await release.future;
  }
}

const _delay = Duration(milliseconds: 5);
const _pastDelay = Duration(milliseconds: 40);

final _schedulers = <String, void Function(LevitTimeMixin, void Function())>{
  'debounce': (owner, run) => owner.debounce('timer', _delay, run),
  'interval': (owner, run) =>
      owner.startInterval('timer', _delay, (_) => run()),
  'countdown': (owner, run) => owner.startCountdown(
        duration: _delay,
        interval: _delay,
        onTick: (_) => run(),
        onFinish: run,
      ),
};

void main() {
  group('time mixin', () {
    group('LevitTimeMixin', () {
      test('Debounce logic works', () {
        fakeAsync((async) {
          final controller = TestTimeController();
          controller.onInit();
          int callCount = 0;

          controller.debounce(
            'test',
            const Duration(milliseconds: 50),
            () => callCount++,
          );
          controller.debounce(
            'test',
            const Duration(milliseconds: 50),
            () => callCount++,
          );
          controller.debounce(
            'test',
            const Duration(milliseconds: 50),
            () => callCount++,
          );

          expect(callCount, 0);
          async.elapse(const Duration(milliseconds: 49));
          expect(callCount, 0);
          async.elapse(const Duration(milliseconds: 1));
          expect(callCount, 1);

          controller.onClose();
          async.flushMicrotasks();
        });
      });

      test('Throttle logic works', () {
        fakeAsync((async) {
          final controller = TestTimeController();
          controller.onInit();
          int callCount = 0;

          controller.throttle(
            'test',
            const Duration(milliseconds: 100),
            () => callCount++,
          );
          expect(callCount, 1);

          controller.throttle(
            'test',
            const Duration(milliseconds: 100),
            () => callCount++,
          );
          expect(callCount, 1);

          async.elapse(const Duration(milliseconds: 100));

          controller.throttle(
            'test',
            const Duration(milliseconds: 100),
            () => callCount++,
          );
          expect(callCount, 2);

          controller.onClose();
          async.flushMicrotasks();
        });
      });

      test('Countdown logic ticks deterministically', () {
        fakeAsync((async) {
          final controller = TestTimeController();
          controller.onInit();

          final countdown = controller.startCountdown(
            duration: const Duration(seconds: 3),
            interval: const Duration(milliseconds: 100),
          );

          expect(countdown.remaining.value.inSeconds, 3);
          async.elapse(const Duration(milliseconds: 100));
          expect(
              countdown.remaining.value < const Duration(seconds: 3), isTrue);

          controller.onClose();
          async.flushMicrotasks();
        });
      });

      test('Countdown finishes on the zero tick', () async {
        final controller = TestTimeController();
        controller.onInit();
        int finished = 0;
        Duration? lastTick;
        final done = Completer<void>();

        final countdown = controller.startCountdown(
          duration: const Duration(milliseconds: 20),
          interval: const Duration(milliseconds: 10),
          onTick: (remaining) => lastTick = remaining,
          onFinish: () {
            finished++;
            if (!done.isCompleted) done.complete();
          },
        );

        await done.future.timeout(const Duration(seconds: 2));

        expect(countdown.remaining.value, Duration.zero);
        expect(lastTick, Duration.zero);
        expect(finished, 1);

        await controller.onClose();
      });

      test('Countdown pause, resume, and stop control remaining time', () {
        fakeAsync((async) {
          final controller = TestTimeController();
          controller.onInit();

          final timer = countdown(
            async,
            duration: const Duration(milliseconds: 300),
            interval: const Duration(milliseconds: 50),
          )..start();

          async.elapse(const Duration(milliseconds: 100));
          timer.pause();
          final pausedRemaining = timer.remaining.value;

          async.elapse(const Duration(milliseconds: 100));
          expect(timer.remaining.value, pausedRemaining);

          timer.resume();
          async.elapse(const Duration(milliseconds: 100));
          expect(timer.remaining.value < pausedRemaining, isTrue);

          timer.stop();
          expect(timer.remaining.value, const Duration(milliseconds: 300));

          timer.dispose();
          controller.onClose();
          async.flushMicrotasks();
        });
      });
    });
  });

  group('countdown elapsed', () {
    test(
      'delayed callbacks catch up from elapsed time without replaying ticks',
      () {
        fakeAsync((time) {
          final ticks = <Duration>[];
          var finishes = 0;
          final timer = countdown(
            time,
            onTick: ticks.add,
            onFinish: () => finishes++,
          )..start();
          time.elapseBlocking(const Duration(milliseconds: 3500));
          time.elapse(Duration.zero);
          expect(timer.remaining.value, const Duration(milliseconds: 1500));
          expect(ticks, [const Duration(milliseconds: 1500)]);
          time.elapseBlocking(const Duration(seconds: 10));
          time.elapse(Duration.zero);
          expect(timer.remaining.value, Duration.zero);
          expect(ticks.last, Duration.zero);
          expect(ticks.length, 2);
          expect(finishes, 1);
          expect(timer.isRunning, isFalse);
          time.elapse(const Duration(hours: 1));
          expect(finishes, 1);
          timer.dispose();
          time.flushMicrotasks();
          expect(time.pendingTimers, isEmpty);
        });
      },
    );

    test(
      'final update uses the deadline rather than rounding up to an interval',
      () {
        fakeAsync((time) {
          var finishes = 0;
          final timer = countdown(
            time,
            duration: const Duration(milliseconds: 1250),
            onFinish: () => finishes++,
          )..start();
          time.elapse(const Duration(seconds: 1));
          expect(timer.remaining.value, const Duration(milliseconds: 250));
          time.elapse(const Duration(milliseconds: 250));
          expect(timer.remaining.value, Duration.zero);
          expect(finishes, 1);
          timer.dispose();
          time.flushMicrotasks();
        });
      },
    );

    test(
      'pause accounts for sub-tick elapsed time and excludes time spent paused',
      () {
        fakeAsync((time) {
          var ticks = 0;
          var finishes = 0;
          final timer = countdown(
            time,
            onTick: (_) => ticks++,
            onFinish: () => finishes++,
          )..start();
          time.elapse(const Duration(milliseconds: 850));
          timer.pause();
          timer.pause();
          expect(timer.remaining.value, const Duration(milliseconds: 4150));
          expect(timer.isPaused, isTrue);
          expect(timer.isRunning, isFalse);
          expect(ticks, 0);
          expect(time.pendingTimers, isEmpty);
          time.elapse(const Duration(hours: 1));
          expect(timer.remaining.value, const Duration(milliseconds: 4150));
          timer.resume();
          timer.resume();
          time.elapse(const Duration(milliseconds: 4149));
          expect(finishes, 0);
          time.elapse(const Duration(milliseconds: 1));
          expect(timer.remaining.value, Duration.zero);
          expect(finishes, 1);
          timer.resume();
          expect(time.pendingTimers, isEmpty);
          timer.dispose();
          time.flushMicrotasks();
        });
      },
    );

    test(
      'stop resets, resume stays idle, and start replaces a paused or running run',
      () {
        fakeAsync((time) {
          var finishes = 0;
          final timer = countdown(time, onFinish: () => finishes++);
          timer.pause();
          timer.resume();
          expect(time.pendingTimers, isEmpty);
          timer.start();
          time.elapse(const Duration(seconds: 2));
          timer.pause();
          timer.start();
          expect(timer.remaining.value, const Duration(seconds: 5));
          expect(timer.isPaused, isFalse);
          time.elapse(const Duration(seconds: 1));
          timer.stop();
          expect(timer.remaining.value, const Duration(seconds: 5));
          timer.resume();
          time.elapse(const Duration(seconds: 10));
          expect(finishes, 0);
          timer.start();
          time.elapse(const Duration(seconds: 1));
          timer.start();
          time.elapse(const Duration(seconds: 5));
          expect(finishes, 1);
          timer.dispose();
          time.flushMicrotasks();
        });
      },
    );

    test(
      'zero duration completes asynchronously once and invalid durations fail',
      () {
        fakeAsync((time) {
          var finishes = 0;
          final timer = countdown(
            time,
            duration: Duration.zero,
            onFinish: () => finishes++,
          )..start();
          expect(finishes, 0);
          time.elapse(Duration.zero);
          expect(finishes, 1);
          expect(time.pendingTimers, isEmpty);
          expect(
            () => countdown(time, duration: const Duration(microseconds: -1)),
            throwsArgumentError,
          );
          expect(
            () => countdown(time, interval: Duration.zero),
            throwsArgumentError,
          );
          expect(
            () => countdown(time, interval: const Duration(microseconds: -1)),
            throwsArgumentError,
          );
          timer.dispose();
          time.flushMicrotasks();
        });
      },
    );

    test(
      'restarting from onTick suppresses old completion and obsolete timers',
      () {
        fakeAsync((time) {
          var ticks = 0;
          var finishes = 0;
          late LevitCountdown timer;
          timer = countdown(
            time,
            duration: const Duration(seconds: 1),
            onTick: (_) {
              if (++ticks == 1) timer.start();
            },
            onFinish: () => finishes++,
          )..start();
          time.elapse(const Duration(seconds: 1));
          expect(finishes, 0);
          expect(time.pendingTimers.length, 1);
          time.elapse(const Duration(seconds: 1));
          expect(finishes, 1);
          expect(ticks, 2);
          timer.dispose();
          time.flushMicrotasks();
        });
      },
    );

    test(
      'disposal from a remaining listener stops further notifications immediately',
      () {
        fakeAsync((time) {
          var calls = 0;
          final timer = countdown(
            time,
            onTick: (_) => calls++,
            onFinish: () => calls++,
          );
          timer.remaining.addListener(() => timer.dispose());
          timer.start();
          time.elapse(const Duration(seconds: 1));
          expect(calls, 0);
          expect(timer.isDisposed, isTrue);
          expect(timer.remaining.isDisposed, isTrue);
          expect(time.pendingTimers, isEmpty);
          expect(() => timer.start(), throwsStateError);
          expect(() => timer.pause(), throwsStateError);
          expect(() => timer.resume(), throwsStateError);
          expect(() => timer.stop(), throwsStateError);
          time.flushMicrotasks();
        });
      },
    );

    test('controller closure awaits countdown stream cleanup', () async {
      final owner = _TimeOwner();
      final timer = owner.startCountdown(duration: const Duration(seconds: 10));
      final other = owner.startCountdown(duration: const Duration(seconds: 10));
      final release = Completer<void>();
      final stream = StreamController<Duration>(onCancel: () => release.future);
      timer.remaining.bind(stream.stream);
      var closed = false;
      final closing =
          Future<void>.sync(owner.onClose).then((_) => closed = true);
      await Future<void>.delayed(Duration.zero);
      expect(timer.isDisposed, isTrue);
      expect(other.isDisposed, isTrue);
      expect(closed, isFalse);
      expect(
        () => owner.startCountdown(duration: const Duration(seconds: 1)),
        throwsStateError,
      );
      expect(identical(timer.dispose(), timer.dispose()), isTrue);
      release.complete();
      await closing;
      await stream.close();
      expect(closed, isTrue);
    });

    test(
      'pausing after an overdue deadline completes rather than extending the run',
      () {
        fakeAsync((time) {
          var finishes = 0;
          final timer = countdown(time, onFinish: () => finishes++)..start();
          time.elapseBlocking(const Duration(seconds: 8));
          timer.pause();
          expect(timer.remaining.value, Duration.zero);
          expect(timer.isPaused, isFalse);
          expect(finishes, 1);
          time.elapse(Duration.zero);
          expect(finishes, 1);
          timer.dispose();
          time.flushMicrotasks();
        });
      },
    );

    test(
      'one failed cleanup does not prevent other countdowns from closing',
      () async {
        final owner = _TimeOwner();
        final first = owner.startCountdown(duration: const Duration(hours: 1));
        final second = owner.startCountdown(duration: const Duration(hours: 1));
        final release = Completer<void>();
        final broken = StreamController<Duration>(
          onCancel: () async => throw StateError('cancel failed'),
        );
        final draining = StreamController<Duration>(
          onCancel: () => release.future,
        );
        first.remaining.bind(broken.stream);
        second.remaining.bind(draining.stream);
        var completed = false;
        final observed = expectLater(
          Future<void>.sync(owner.onClose),
          throwsA(isA<LevitDisposalException>()),
        ).then((_) => completed = true);
        await Future<void>.delayed(Duration.zero);
        expect(first.isDisposed, isTrue);
        expect(second.isDisposed, isTrue);
        expect(completed, isFalse);
        release.complete();
        await observed;
        expect(second.remaining.isDisposed, isTrue);
        await broken.close();
        await draining.close();
      },
    );
    test(
      'preparation and countdown cleanup failures are both reported',
      () async {
        final owner = _FailingTimeOwner();
        final timer = owner.startCountdown(duration: const Duration(hours: 1));
        final broken = StreamController<Duration>(
          onCancel: () async => throw StateError('cancel failed'),
        );
        timer.remaining.bind(broken.stream);
        await expectLater(
          Future<void>.sync(owner.onClose),
          throwsA(
            isA<LevitDisposalException>()
                .having((error) => error.failures.length, 'both failures', 2)
                .having(
                  (error) => error.failures.any(
                    (failure) => failure.error.toString().contains(
                          'earlier cleanup failed',
                        ),
                  ),
                  'preparation failure',
                  isTrue,
                )
                .having(
                  (error) => error.failures.any(
                    (failure) => failure.error is LxCleanupException,
                  ),
                  'countdown failure',
                  isTrue,
                ),
          ),
        );
        expect(timer.isDisposed, isTrue);
        await broken.close();
      },
    );
  });

  group('levit time mixin lifecycle', () {
    test('closing a controller stops countdowns left after individual disposal',
        () async {
      final owner = TestTimeController();
      final timers = List.generate(
          24, (_) => owner.startCountdown(duration: const Duration(hours: 1)));
      for (var i = timers.length - 1; i >= 0; i -= 2) {
        await timers[i].dispose();
      }
      final latest = owner.startCountdown(duration: const Duration(hours: 1));
      await owner.onClose();
      expect(latest.remaining.isDisposed, isTrue);
      expect(timers.every((timer) => timer.remaining.isDisposed), isTrue);
    });

    test('time controllers initialize and dispose with their scope', () async {
      await Levit.runInScope<void>(() {
        Levit.put(() => TestTimeController());
      }, name: 'time_mixin_test');
    });
  });

  group('timer stop on close', () {
    for (final order in <String, _Search Function()>{
      'time before tasks': _TimeFirst.new,
      'tasks before time': _TasksFirst.new,
    }.entries) {
      for (final scheduler in _schedulers.entries) {
        test(
            '${scheduler.key} callbacks stop when closing begins with '
            '${order.key}', () async {
          final errors = <Object>[];
          var calls = 0;
          await runZonedGuarded(() async {
            final scope = Levit.createScope('search');
            final controller = scope.put<_Search>(order.value);
            final held = controller.holdOpen();
            await controller.started.future;
            scheduler.value(controller, () {
              calls++;
              controller.search();
            });

            final closing = scope.dispose();
            await Future<void>.delayed(_pastDelay);
            controller.release.complete();
            await held;
            await closing;
          }, (error, _) => errors.add(error));

          expect(calls, 0);
          expect(errors, isEmpty);
        });
      }
    }

    test('timer callbacks stop while a sibling controller is still closing',
        () async {
      final scope = Levit.createScope('siblings');
      final timers = scope.put(_Timers.new);
      final slow = scope.put(_SlowToClose.new);
      var calls = 0;
      for (final schedule in _schedulers.values) {
        schedule(timers, () => calls++);
      }

      final closing = scope.dispose();
      await Future<void>.delayed(_pastDelay);
      slow.release.complete();
      await closing;

      expect(calls, 0);
    });

    test('a countdown stays readable after cancellation until it is disposed',
        () async {
      final owner = _Timers();
      final countdown =
          owner.startCountdown(duration: const Duration(hours: 1));

      owner.requestCancel();
      expect(countdown.isRunning, isFalse);
      expect(countdown.remaining.isDisposed, isFalse);

      await owner.onClose();
      expect(countdown.isDisposed, isTrue);
      expect(countdown.remaining.isDisposed, isTrue);
    });

    test('closing from a countdown tick suppresses its finish callback',
        () async {
      final owner = _Timers();
      final ticked = Completer<void>();
      Future<void>? closing;
      var finished = false;
      owner.startCountdown(
        duration: _delay,
        interval: _delay,
        onTick: (_) {
          closing = Future<void>.sync(owner.onClose);
          ticked.complete();
        },
        onFinish: () => finished = true,
      );

      await ticked.future;
      await closing;
      expect(finished, isFalse);
    });
  });
}
