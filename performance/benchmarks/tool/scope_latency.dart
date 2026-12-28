import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:levit_dart/levit_dart.dart';

const _warmups = 60;
const _samples = 2400;
const _pairs = 12;

class _Resource extends LevitScopeDisposable {
  _Resource(this.release);
  final void Function() release;

  @override
  Future<void> onClose() async {
    release();
    await Future<void>.sync(super.onClose);
  }
}

// Match scope_lifetime_100, including its asynchronous close and final drain.
Future<void> _measure() async {
  Levit.enableAutoLinking();
  Levit.enableWorkerStats = false;
  var closed = 0;
  Future<void> runBatch() async {
    final before = closed;
    for (var i = 0; i < 100; i++) {
      final scope = LevitScope.root('performance');
      final resource = scope.put(() => _Resource(() => closed++));
      if (!identical(scope.find<_Resource>(), resource)) {
        throw StateError('Scope lookup failed');
      }
      await Future<void>.sync(scope.dispose);
    }
    if (closed != before + 100) throw StateError('Incomplete scope cleanup');
  }

  final timer = Stopwatch();
  final body = <int>[];
  final elapsed = <int>[];
  for (var i = -_warmups; i < _samples; i++) {
    timer
      ..reset()
      ..start();
    await runBatch();
    final bodyUs = timer.elapsedMicroseconds;
    await Future<void>.delayed(Duration.zero);
    timer.stop();
    if (i >= 0) {
      body.add(bodyUs);
      elapsed.add(timer.elapsedMicroseconds);
    }
  }
  stdout.writeln(jsonEncode({'bodyUs': body, 'elapsedUs': elapsed}));
}

int _percentile(List<int> sorted, int p) =>
    sorted[(sorted.length * p / 100).ceil() - 1];

class _Series {
  final _samplesUs = <int>[];
  final _p99s = <int>[];

  void add(List<int> samples) {
    if (samples.length != _samples) throw StateError('Incomplete run');
    samples.sort();
    _samplesUs.addAll(samples);
    _p99s.add(_percentile(samples, 99));
  }

  Map<String, Object> summary() {
    _samplesUs.sort();
    return {
      'p50': _percentile(_samplesUs, 50),
      'p95': _percentile(_samplesUs, 95),
      'p99': _percentile(_samplesUs, 99),
      'p99ByProcess': _p99s,
    };
  }
}

/// With no arguments, emits one process's raw samples. With two compiled
/// executables, compares their results in alternating order on this machine.
Future<void> main(List<String> args) async {
  if (args.isEmpty) return _measure();
  if (args.length != 2) {
    throw ArgumentError('Expected paths to the before and after executables');
  }
  final runs = [
    for (final _ in args) {'bodyUs': _Series(), 'elapsedUs': _Series()},
  ];
  for (var pair = 0; pair < _pairs; pair++) {
    for (final index in pair.isEven ? const [0, 1] : const [1, 0]) {
      final result = await Process.run(File(args[index]).absolute.path, []);
      if (result.exitCode != 0) throw StateError(result.stderr.toString());
      final data = jsonDecode(result.stdout as String) as Map;
      runs[index].forEach((key, series) {
        series.add(List<int>.from(data[key] as List));
      });
    }
  }
  stdout.writeln(
    jsonEncode({
      'samplesPerProcess': _samples,
      'executables': args,
      'results': [
        for (final run in runs)
          run.map((key, series) => MapEntry(key, series.summary())),
      ],
    }),
  );
}
