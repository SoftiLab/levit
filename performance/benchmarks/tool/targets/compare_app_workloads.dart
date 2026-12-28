import 'package:benchmarks/src/automation/dashboard_comparison.dart';
import 'package:benchmarks/src/harness/benchmark.dart';
import 'package:benchmarks/src/workloads/catalog.dart';

Future<void> main() => runDashboardComparison(
  expectedResults:
      BenchmarkCatalog.allBenchmarks.length * Framework.values.length,
);
