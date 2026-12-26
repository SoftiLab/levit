import 'dart:async';

import 'package:levit_dart/testing.dart';
import 'package:test/test.dart';

class _Parent extends LevitController with LevitTasksMixin {
  @override
  int get maxConcurrentTasks => 1;
}

class _Child extends LevitController {
  @override
  void onInit() {
    super.onInit();
    final parent = Levit.find<_Parent>();
    parent.isBusy();
    parent.hasBlockingTasks();
    parent.totalProgress();
  }
}

void main() {
  late LevitScope root;
  late _Parent parent;
  setUp(() {
    root = Levit.createScope('session');
    parent = root.put(_Parent.new);
  });
  tearDown(() => root.dispose());

  for (final observe in [false, true]) {
    test(
        'a one-slot restart waits for the old runner with observation $observe',
        () async {
      final started = Completer<void>();
      final release = Completer<void>();
      final order = <String>[];
      final old = parent.runLatestOrNull<int>('write', (_) async {
        started.complete();
        await release.future;
        order.add('finished');
        return 1;
      });
      await started.future;
      if (observe) {
        parent.isBusy.addListener(() {});
        expect(parent.isBusy(), isTrue);
        expect(parent.tasks['write']?.started, isTrue);
      }
      final next = parent.runLatest<int>('write', (_) {
        order.add('replacement');
        return 2;
      });
      await Future<void>.delayed(Duration.zero);
      expect(order, isEmpty);
      release.complete();
      expect(await old, isNull);
      expect(await next, 2);
      expect(order, ['finished', 'replacement']);
      expect(parent.taskStatus<int>('write').lastValue, 2);
      expect(parent.isBusy(), isFalse);
      await root.dispose();
      expect(parent.tasks.isDisposed, isTrue);
    });
  }

  test('first access after disposal cannot recreate task state', () async {
    await root.dispose();
    expect(() => parent.tasks, throwsStateError);
    expect(() => parent.isBusy, throwsStateError);
    expect(() => parent.totalProgress, throwsStateError);
    expect(() => parent.hasBlockingTasks, throwsStateError);
  });

  test(
      'submitting work tracks only requested inputs after observing task history',
      () async {
    expect(parent.isBusy(), isFalse);
    final input = 1.lx;
    var runs = 0;
    final result = LxAsyncComputed<int>(() async {
      // Bound an accidental feedback loop so the test can still finish.
      if (++runs > 3) return -1;
      final request = input();
      return parent.runTask((_) => request);
    });
    addTearDown(input.dispose);
    addTearDown(result.dispose);
    result.addListener(() {});
    await result.wait;
    await Future<void>.delayed(Duration.zero);
    expect(runs, 1);
    input.value = 2;
    await Future<void>.delayed(Duration.zero);
    expect(await result.wait, 2);
    expect(runs, 2);
  });

  test(
      'a restarted task keeps its successful status after the previous runner exits',
      () async {
    parent.taskEngine.cancellationGrace = Duration.zero;
    final gate = Completer<int>();
    final started = Completer<void>();
    final old = parent.runLatestOrNull<int>('search', (_) {
      started.complete();
      return gate.future;
    });
    await started.future;
    try {
      expect(await parent.runLatest<int>('search', (_) => 42), 42);
      expect(parent.taskStatus<int>('search'), isA<LxSuccess<int>>());
      expect(parent.isBusy(), isTrue);
    } finally {
      gate.complete(1);
      await old;
    }
    await parent.taskEngine.drain();
    expect(parent.taskStatus<int>('search').lastValue, 42);
    expect(parent.isBusy(), isFalse);
  });

  test('first reading task state from a child leaves ownership with the parent',
      () async {
    final child = root.createScope('child');
    child.put(_Child.new);
    await child.dispose();
    expect(parent.tasks.isDisposed, isFalse);
    expect(parent.isBusy.isDisposed, isFalse);
    expect(parent.hasBlockingTasks.isDisposed, isFalse);
    expect(parent.totalProgress.isDisposed, isFalse);
    expect(await parent.runTask((_) => 42, id: 'load'), 42);
    expect(parent.taskStatus<int>('load').lastValue, 42);
    final history = parent.tasks;
    await root.dispose();
    expect(history.isDisposed, isTrue);
  });
}
