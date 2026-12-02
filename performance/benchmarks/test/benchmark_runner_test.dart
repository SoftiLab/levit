@Timeout(Duration(minutes: 5))
library;

import 'package:benchmarks/src/harness/benchmark.dart';
import 'package:benchmarks/src/harness/benchmark_config.dart';
import 'package:benchmarks/src/harness/run_order.dart';
import 'package:benchmarks/src/reporting/benchmark_environment.dart';
import 'package:benchmarks/src/reporting/benchmark_reporter.dart';
import 'package:benchmarks/src/reporting/benchmark_result.dart';
import 'package:benchmarks/src/workloads/catalog.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test_support/headless_benchmark_runner.dart';

void main() {
  BenchmarkConfig.useTestProfile();
  final runner = HeadlessBenchmarkRunner(iterations: 100, warmupIterations: 50);
  final environment = BenchmarkEnvironment.capture(
    executionContext: 'flutter_test',
    benchmarkProfile: BenchmarkConfig.profileName,
    iterations: runner.iterations,
    warmupIterations: runner.warmupIterations,
    frameworks: Framework.values,
    benchmarks: BenchmarkCatalog.allBenchmarks,
    frameworkOrderRotation: true,
  );

  final results = <String, List<BenchmarkResult>>{};

  group('Headless Benchmarks', () {
    for (final (benchmark, frameworks) in benchmarkRunOrder(
      BenchmarkCatalog.allBenchmarks,
      Framework.values,
    )) {
      group(benchmark.name, () {
        for (final framework in frameworks) {
          if (benchmark.isUI) {
            testWidgets(framework.label, (tester) async {
              final result = await runner.runUIBenchmark(
                tester,
                benchmark,
                framework,
              );
              _printResult(result);
              _addResult(results, result);
              expect(result.success, true, reason: result.error);
            });
          } else {
            test(framework.label, () async {
              final result = await runner.runLogicBenchmark(
                benchmark,
                framework,
              );
              _printResult(result);
              _addResult(results, result);
              expect(result.success, true, reason: result.error);
            });
          }
        }
      });
    }

    tearDownAll(() {
      BenchmarkConfig.useProductionProfile();
      print(
        BenchmarkReporter.generateConsoleReport(
          results: results,
          title: 'Benchmark Consolidated Report',
          environment: environment,
        ),
      );
    });
  });
}

void _addResult(
  Map<String, List<BenchmarkResult>> results,
  BenchmarkResult result,
) {
  if (!results.containsKey(result.benchmarkName)) {
    results[result.benchmarkName] = [];
  }
  results[result.benchmarkName]!.add(result);
}

void _printResult(BenchmarkResult result) {
  if (result.success) {
    print(
      'RESULT: ${result.benchmarkName} [${result.framework.label}]: ${result.durationMicros}µs (${result.durationMs.toStringAsFixed(3)}ms)',
    );
  } else {
    print(
      'ERROR: ${result.benchmarkName} [${result.framework.label}]: ${result.error}',
    );
  }
}
