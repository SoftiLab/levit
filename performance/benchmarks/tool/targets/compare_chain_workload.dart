import 'package:benchmarks/src/automation/dashboard_comparison.dart';
import 'package:benchmarks/src/harness/benchmark.dart';
import 'package:benchmarks/src/workloads/logic/computed_chain.dart';

Future<void> main() => runDashboardComparison(
  expectedResults: 2,
  includeWorkload: (benchmark) => benchmark is ComputedChainBenchmark,
  frameworks: [Framework.vanilla, Framework.levit],
);
