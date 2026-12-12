import 'dart:async';
import 'dart:io';

import 'package:levit_dart/levit_dart.dart';
import 'package:levit_dart/tasks.dart';
import 'package:levit_dart/utilities.dart';
import 'package:levit_monitor/spi.dart';

Future<void> main() async {
  stdout.writeln('Dart ${Platform.version}');
  await _lookups();
  for (final width in [4, 1024]) {
    await _computed(width, passes: 1);
    await _computed(width, passes: 2);
  }
  await _listEdit();
  await _tasks();
  await _countdowns();
  await _monitor();
}

Future<void> _measure(
  String name,
  int operations,
  FutureOr<void> Function() run,
  bool Function() verify,
) async {
  final samples = <double>[];
  for (var block = 0; block < 9; block++) {
    final timer = Stopwatch()..start();
    await run();
    timer.stop();
    if (!verify()) throw StateError('Incorrect result in $name');
    if (block >= 2) {
      samples.add(timer.elapsedTicks * 1e9 / timer.frequency / operations);
    }
  }
  samples.sort();
  final median = samples[samples.length ~/ 2];
  stdout.writeln('${name.padRight(40)} ${median.toStringAsFixed(1)} ns/op');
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
    final n = width > 100 ? 120 : 50000;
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
    await sum.close();
    for (final input in inputs) {
      await input.close();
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
    await list.close();
  }
}

Future<void> _tasks() async {
  const n = 5000;
  final tracker = LevitTaskTracker(maxHistory: 128);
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
    );
    await _measure(
      'Progress with 128 completed tasks',
      n,
      () {
        for (var i = 0; i < n; i++) {
          tracker.onTaskEvent(event);
        }
      },
      () =>
          tracker.executions.length == 129 &&
          tracker.executions['active']?.progress == 0.5,
    );
    await _measure(
      'Complete with 128 retained tasks',
      n,
      () {
        for (var i = 0; i < n; i++) {
          complete();
        }
      },
      () =>
          tracker.executions.length == 129 &&
          tracker.executions.containsKey('active') &&
          tracker.executions.containsKey('task-${id - 1}'),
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
