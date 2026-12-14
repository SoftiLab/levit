import 'dart:async';

import 'package:levit_dart/levit_dart.dart';
import 'package:levit_dart/utilities.dart';
import 'package:test/test.dart';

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
    final countdown = owner.startCountdown(duration: const Duration(hours: 1));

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
}
