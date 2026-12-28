import 'dart:async';

import 'package:benchmarks/src/harness/benchmark.dart';
import 'package:benchmarks/src/harness/benchmark_runner.dart';
import 'package:flutter_test/flutter_test.dart';

class _SynchronousBenchmark extends Benchmark {
  _SynchronousBenchmark(this.work);
  final _SynchronousWork work;
  @override
  bool get isUI => false;
  @override
  String get name => 'synchronous work';
  @override
  String get description => 'Never yields to the event loop by itself';
  @override
  BenchmarkImplementation createImplementation(Framework framework) => work;
}

/// Counts phases that began without an event-loop turn since the last one.
class _SynchronousWork extends BenchmarkImplementation {
  bool _turned = false;
  int runs = 0;
  int starved = 0;

  void _enter() {
    if (!_turned) starved++;
    _turned = false;
    Timer.run(() => _turned = true);
  }

  void watch() => Timer.run(() => _turned = true);

  @override
  Future<void> setup() async {
    if (!_turned) starved++;
  }

  @override
  Future<void> run() async {
    runs++;
    _enter();
  }

  @override
  Future<void> teardown() async {}
}

void main() {
  test('runner yields before setup and between every logic sample', () async {
    final work = _SynchronousWork()..watch();
    final result = await BenchmarkRunner().runBenchmark(
      _SynchronousBenchmark(work),
      Framework.levit,
      iterations: 2,
      warmupIterations: 3,
    );
    expect(result.success, isTrue, reason: result.error);
    expect(result.iterations, 2);
    // This work is far shorter than the minimum warmup, so it repeats.
    expect(work.runs, greaterThan(2 + 3));
    expect(work.starved, 0);
  });
}
