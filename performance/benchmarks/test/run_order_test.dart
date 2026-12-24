import 'package:benchmarks/src/harness/benchmark.dart';
import 'package:benchmarks/src/harness/run_order.dart';
import 'package:benchmarks/src/reporting/benchmark_result.dart';
import 'package:benchmarks/src/workloads/catalog.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final benchmarks = BenchmarkCatalog.allBenchmarks.take(2).toList();

  test('each round runs every framework before the next round starts', () {
    final steps = interleavedRunOrder(
      benchmarks,
      Framework.values,
      rounds: 5,
    ).toList();
    expect(steps, hasLength(2 * (1 + 5) * 5));
    for (var start = 0; start < steps.length; start += 5) {
      final round = steps.sublist(start, start + 5);
      expect(round.map((s) => s.framework).toSet(), Framework.values.toSet());
      expect(round.map((s) => (s.benchmark, s.measured)).toSet(), hasLength(1));
    }
  });

  test('every workload opens with one unmeasured round', () {
    final steps = interleavedRunOrder(benchmarks, Framework.values, rounds: 5);
    for (final benchmark in benchmarks) {
      final own = steps.where((step) => step.benchmark == benchmark);
      expect(own.take(5).map((step) => step.measured), everyElement(isFalse));
      expect(own.skip(5).map((step) => step.measured), everyElement(isTrue));
    }
  });

  test('five measured rounds put each framework in every position once', () {
    final steps = interleavedRunOrder(
      benchmarks.take(1),
      Framework.values,
      rounds: 5,
    ).where((step) => step.measured).toList();
    for (final framework in Framework.values) {
      expect({
        for (final (index, step) in steps.indexed)
          if (step.framework == framework) index % 5,
      }, hasLength(5));
    }
  });

  test('an empty framework selection plans nothing', () {
    expect(interleavedRunOrder(benchmarks, const [], rounds: 5), isEmpty);
  });

  test('a failed round rejects the samples of the earlier ones', () {
    BenchmarkResult round(List<int> samples, {String? error}) =>
        BenchmarkResult(
          framework: Framework.levit,
          benchmarkName: 'Workload',
          classification: BenchmarkClassification.comparative,
          samplesMicros: samples,
          warmupIterations: 5,
          success: error == null,
          error: error,
        );

    final merged = round([1, 2]).withRound(round([3, 4]));
    expect(merged.samplesMicros, [1, 2, 3, 4]);
    expect(merged.rounds, 2);

    final failed = merged.withRound(round([], error: 'stale value'));
    expect(failed.success, isFalse);
    expect(failed.samplesMicros, isEmpty);
    expect(failed.error, 'stale value');
  });
}
