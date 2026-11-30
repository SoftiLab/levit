import 'package:benchmarks/src/automation/dashboard_comparison.dart';
import 'package:benchmarks/src/workloads/ui/dynamic_grid.dart';

Future<void> main() => runDashboardComparison(
  expectedResults: 5,
  includeWorkload: (benchmark) => benchmark is DynamicGridBenchmark,
);
