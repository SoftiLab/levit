// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../harness/benchmark.dart';
import '../reporting/benchmark_reporter.dart';
import 'dashboard_host.dart';

/// Runs the selection through the interactive dashboard and emits its report.
Future<void> runDashboardComparison({
  required int expectedResults,
  bool Function(Benchmark)? includeWorkload,
  List<Framework> frameworks = Framework.values,
}) async {
  if (kDebugMode) throw StateError('Use a profile or release build.');
  var failed = false;
  try {
    final controller = await mountBenchmarkDashboard();
    if (includeWorkload != null) {
      controller.selectedBenchmarks.removeWhere((b) => !includeWorkload(b));
    }
    controller.selectedFrameworks.removeWhere((fw) => !frameworks.contains(fw));
    await controller.runAll();
    final results = controller.results.values.expand((r) => r).toList();
    failed =
        results.length != expectedResults ||
        results.any((r) => !r.success || r.iterations != 50);
    final json = BenchmarkReporter.generateJsonReport(
      results: controller.results,
      environment: controller.lastEnvironment.value,
    );
    print('APP_COMPARISON_JSON:${jsonEncode(jsonDecode(json))}');
  } catch (error, stack) {
    failed = true;
    print('APP_COMPARISON_FAILED: $error\n$stack');
  } finally {
    await unmountBenchmarkDashboard();
  }
  exit(failed ? 1 : 0);
}
