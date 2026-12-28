import 'dart:async';
import 'dart:io';

import 'package:levit_dart/levit_dart.dart';
import 'package:levit_dart/tasks.dart';
import 'package:levit_dart/utilities.dart';
import 'package:levit_monitor/spi.dart';

Future<void> main() async {
  stdout.writeln('Dart ${Platform.version}');
  await _lookups();
  await _unrelatedAsyncWork();
  for (final width in [1, 4, 32, 1024]) {
    await _computed(width, passes: 1);
    await _computed(width, passes: 2);
  }
  await _listEdit();
  await _taskResults();
  await _tasks(128);
  await _tasks(4096);
  await _countdowns();
  await _monitor();
}

Future<void> _measure(
  String name,
  int operations,
  FutureOr<void> Function() run,
  bool Function() verify, {
  Future<void> Function()? afterBlock,
}) async {
  final samples = <double>[];
  for (var block = 0; block < 9; block++) {
    try {
      final timer = Stopwatch()..start();
      await run();
      timer.stop();
      if (!verify()) throw StateError('Incorrect result in $name');
      if (block >= 2) {
        samples.add(timer.elapsedTicks * 1e9 / timer.frequency / operations);
      }
    } finally {
      if (afterBlock != null) await afterBlock();
    }
  }
  samples.sort();
  final median = samples[samples.length ~/ 2];
  stdout.writeln('${name.padRight(40)} ${median.toStringAsFixed(1)} ns/op');
}

class _PendingInit extends LevitController {
  final release = Completer<void>();

  @override
  Future<void> onInit() async {
    super.onInit();
    await release.future;
  }
}

Future<void> _unrelatedAsyncWork() async {
  for (final pending in [false, true]) {
    // Start the batch in a sibling context and keep it open across all blocks.
    final release = Completer<void>();
    final batch = pending ? Levit.batchAsync(() => release.future) : null;
    try {
      for (final count in [0, 1, 2]) {
        const n = 100000;
        final source = 0.lx;
        final deliveries = List.filled(count, 0);
        for (var i = 0; i < count; i++) {
          source.addListener(() => deliveries[i]++);
        }
        try {
          await _measure(
            'Write ($count listeners), batch=$pending',
            n,
            () {
              deliveries.fillRange(0, count, 0);
              for (var i = 0; i < n; i++) {
                source.value = i + 1;
              }
            },
            () =>
                !Levit.isBatching &&
                source.value == n &&
                deliveries.every((total) => total == n),
          );
        } finally {
          await source.dispose();
        }
      }
    } finally {
      release.complete();
      await batch;
    }
  }

  for (final pending in [false, true]) {
    const n = 10000;
    final scope = Levit.createScope('allocation');
    final controller = pending ? scope.put(_PendingInit.new) : null;
    final values = <LxInt>[];
    try {
      await _measure(
        'Create reactive, onInit=$pending',
        n,
        () {
          for (var i = 0; i < n; i++) {
            values.add(i.lx);
          }
        },
        () => values.length == n && values.every((v) => v.ownerId == null),
        afterBlock: () async {
          for (final value in values) {
            await value.dispose();
          }
          values.clear();
        },
      );
    } finally {
      controller?.release.complete();
      await scope.dispose();
    }
  }
}

Future<void> _lookups() async {
  const n = 100000;
  final root = Levit.createScope('benchmark');
  try {
    root.put(() => 1);
    root.put(() => 2, tag: 'tag');
    final store = LevitStore((_) => 3);
    store.findIn(root);
    var leaf = root;
    for (var i = 0; i < 16; i++) {
      leaf = leaf.createScope('level-$i');
    }
    for (final scope in [root, leaf]) {
      final depth = identical(scope, root) ? 0 : 16;
      var sum = 0;
      await _measure('Find at depth $depth', n, () {
        sum = 0;
        for (var i = 0; i < n; i++) {
          sum += scope.find<int>();
        }
      }, () => sum == n);
      await _measure('Tagged find at depth $depth', n, () {
        sum = 0;
        for (var i = 0; i < n; i++) {
          sum += scope.find<int>(tag: 'tag');
        }
      }, () => sum == 2 * n);
      await _measure('Store at depth $depth', n, () {
        sum = 0;
        for (var i = 0; i < n; i++) {
          sum += store.findIn(scope);
        }
      }, () => sum == 3 * n);
    }
  } finally {
    await root.dispose();
  }
}

Future<void> _computed(int width, {required int passes}) async {
  final inputs = List.generate(width, (i) => i.lx);
  final sum = LxComputed(() {
    var result = 0;
    for (var pass = 0; pass < passes; pass++) {
      for (final input in inputs) {
        result += input.value;
      }
    }
    return result;
  });
  var delivered = 0;
  var observed = 0;
  sum.addListener(() {
    observed = sum.value;
    delivered++;
  });
  try {
    final n = 600000 ~/ (width + 6);
    await _measure(
      'Computed $width inputs x $passes',
      n,
      () {
        delivered = 0;
        for (var i = 0; i < n; i++) {
          inputs.first.value++;
        }
      },
      () =>
          delivered == n &&
          observed == (width * (width - 1) ~/ 2 + inputs.first.value) * passes,
    );
  } finally {
    await sum.dispose();
    for (final input in inputs) {
      await input.dispose();
    }
  }
}

Future<void> _listEdit() async {
  const n = 2000;
  final list = List.filled(1024, 0).lx;
  var hits = 0;
  for (var i = 0; i < list.length; i++) {
    list.entry(i).addListener(() => hits += i == 10 ? 1 : n + 1);
  }
  try {
    await _measure('Fill one of 1024 observed rows', n, () {
      hits = 0;
      for (var i = 0; i < n; i++) {
        list.fillRange(10, 11, i);
      }
    }, () => hits == n && list[10] == n - 1);
  } finally {
    await list.dispose();
  }
}

Future<void> _taskResults() async {
  const n = 3000;
  for (final join in [false, true]) {
    final engine = LevitTaskEngine(maxConcurrent: 4);
    var total = 0;
    try {
      await _measure(
        join ? 'Schedule and join via submit.result' : 'Await submit.result',
        n,
        () async {
          total = 0;
          for (var i = 0; i < n; i++) {
            if (join) {
              final first = engine.schedule<int>((_) => 1, id: 'shared');
              final joined = engine.submit<int>(
                (_) => throw StateError('Expected a joined task'),
                id: 'shared',
                conflictPolicy: LevitTaskPolicy.join,
              );
              total += await first;
              total += await joined.result;
            } else {
              total += await engine.submit<int>((_) => 1).result;
            }
          }
        },
        () => total == (join ? 2 * n : n) && engine.runningCount == 0,
      );
    } finally {
      await engine.dispose();
    }
  }
}

Future<void> _tasks(int history) async {
  final n = history > 1024 ? 1000 : 5000;
  const progressUpdates = 100000;
  final tracker = LevitTaskTracker(maxHistory: history);
  var id = 0;
  void complete() => tracker.onTaskEvent(
    LevitTaskEvent(type: LevitTaskEventType.finished, taskId: 'task-${id++}'),
  );
  try {
    for (var i = 0; i < tracker.maxHistory; i++) {
      complete();
    }
    final event = LevitTaskEvent(
      type: LevitTaskEventType.progress,
      taskId: 'active',
      progress: 0.5,
      metadata: const LevitTaskMeta(blocksUserInteraction: true),
    );
    await _measure(
      'Progress with $history completed tasks',
      progressUpdates,
      () {
        for (var i = 0; i < progressUpdates; i++) {
          tracker.onTaskEvent(event);
        }
      },
      () =>
          tracker.executions.length == history + 1 &&
          tracker.executions['active']?.progress == 0.5,
    );
    // The active task was admitted after the retained history. Reading the
    // blocking flag exercises a lookup past every completed summary.
    var blocked = 0;
    final flag = tracker.hasBlockingTasks;
    void observe() {
      if (flag.value) blocked++;
    }

    flag.addListener(observe);
    await _measure(
      'Observed busy flag with $history completed',
      n,
      () {
        blocked = 0;
        for (var i = 0; i < n; i++) {
          tracker.onTaskEvent(event);
        }
      },
      () => blocked == n && tracker.executions.length == history + 1,
    );
    flag.removeListener(observe);

    await _measure(
      'Complete with $history retained tasks',
      n,
      () {
        for (var i = 0; i < n; i++) {
          complete();
        }
      },
      () =>
          tracker.executions.length == history + 1 &&
          tracker.executions.containsKey('active') &&
          tracker.executions.containsKey('task-${id - history}') &&
          !tracker.executions.containsKey('task-${id - history - 1}') &&
          tracker.executions.containsKey('task-${id - 1}'),
    );

    // Alternate IDs and progress values. Each update should benefit from
    // reusing its own lookup even when the previous task was different.
    const active = 16;
    final updates = List.generate(
      active * 2,
      (i) => LevitTaskEvent(
        type: LevitTaskEventType.progress,
        taskId: 'worker-${i % active}',
        progress: i / (active * 2),
      ),
    );
    await _measure(
      'Rotating $active tasks with $history completed',
      progressUpdates,
      () {
        for (var i = 0; i < progressUpdates; i++) {
          tracker.onTaskEvent(updates[i % updates.length]);
        }
      },
      () =>
          tracker.executions.length == history + 1 + active &&
          updates
              .skip(active)
              .every(
                (e) =>
                    tracker.executions[e.executionId]?.progress == e.progress,
              ),
    );
  } finally {
    tracker.dispose();
  }
}

class _Clock extends LevitController with LevitTimeMixin {}

Future<void> _countdowns() async {
  const n = 2500;
  final clock = _Clock();
  try {
    late List<LevitCountdown> timers;
    await _measure(
      'Start and dispose 2500 countdowns',
      n,
      () async {
        timers = List.generate(
          n,
          (_) => clock.startCountdown(duration: const Duration(hours: 1)),
        );
        for (final timer in timers.reversed) {
          await timer.dispose();
        }
      },
      () => timers.every((timer) => timer.remaining.isDisposed),
    );
  } finally {
    await clock.onClose();
  }
}

Future<void> _monitor() async {
  const n = 500;
  final snapshot = LevitStateSnapshot();
  final batch = LevitEventEnvelope({
    'type': 'batch',
    'seq': 0,
    'entries': List.generate(
      128,
      (i) => {
        'reactiveId': '$i',
        'newValue': 'value-$i',
        'isSensitive': false,
        'valueType': 'String',
        'structuredValue': {'value': 'value-$i'},
      },
    ),
  });
  await _measure(
    'Replay one 128-entry batch',
    n,
    () {
      for (var i = 0; i < n; i++) {
        snapshot.applyEnvelope(batch);
      }
    },
    () =>
        snapshot.variables.length == 128 &&
        snapshot.variables[127]?.value == 'value-127',
  );
}
