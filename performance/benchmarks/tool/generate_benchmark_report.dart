// ignore_for_file: avoid_print

import 'dart:io';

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
    executionContext: 'flutter_test_report',
    benchmarkProfile: BenchmarkConfig.profileName,
    iterations: runner.iterations,
    warmupIterations: runner.warmupIterations,
    frameworks: Framework.values,
    benchmarks: BenchmarkCatalog.allBenchmarks,
    frameworkOrderRotation: true,
    includeHostName: false,
  );
  final results = <String, List<BenchmarkResult>>{};

  // Deep Riverpod chains take longer than the default limit of 30 seconds.
  const timeout = Timeout(Duration(minutes: 5));

  group('Benchmark report generation', () {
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
              _addResult(results, result);
              expect(result.success, true, reason: result.error);
            });
          } else {
            test(framework.label, () async {
              final result = await runner.runLogicBenchmark(
                benchmark,
                framework,
              );
              _addResult(results, result);
              expect(result.success, true, reason: result.error);
            }, timeout: timeout);
          }
        }
      });
    }

    tearDownAll(() async {
      BenchmarkConfig.useProductionProfile();
      final report = BenchmarkReporter.generateMarkdownReport(
        results: results,
        title: 'Benchmark Results',
        environment: environment,
      );
      final reportFile = File('../reports/benchmark_report.md');
      await reportFile.parent.create(recursive: true);
      await reportFile.writeAsString(report);
      print('Benchmark report generated: ${reportFile.absolute.path}');
    });
  });
}

void _addResult(
  Map<String, List<BenchmarkResult>> results,
  BenchmarkResult result,
) {
  results.putIfAbsent(result.benchmarkName, () => []).add(result);
}
