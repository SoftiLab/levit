import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:levit_flutter/levit_flutter.dart';

import '../harness/benchmark.dart';
import '../harness/benchmark_config.dart';
import '../harness/benchmark_runner.dart';
import '../harness/run_order.dart';
import '../reporting/benchmark_environment.dart';
import '../reporting/benchmark_reporter.dart';
import '../reporting/benchmark_result.dart';
import '../workloads/catalog.dart';
import 'timings.dart';

/// What the sheet shows where a workload row meets a framework column.
enum CellState { excluded, planned, queued, running, measured, failed }

/// How the last run ended.
class RunOutcome {
  const RunOutcome({
    required this.workloads,
    required this.completed,
    required this.total,
    required this.failed,
    required this.elapsed,
  });

  final int workloads;

  /// Finished rounds out of the [total] that the run planned.
  final int completed;
  final int total;

  /// Results that failed, each on one workload and framework.
  final int failed;
  final Duration elapsed;

  bool get stoppedEarly => completed < total;
}

/// Owns the run selection, the run itself, and what the sheet has open.
class AppBenchmarkController extends LevitController {
  final runner = BenchmarkRunner();
  final List<Benchmark> availableBenchmarks = BenchmarkCatalog.allBenchmarks;

  /// Applies to the next run. A run in progress keeps the steps it began with.
  final selectedFrameworks = LxSet<Framework>(
    initial: Framework.values.toSet(),
  );
  final selectedBenchmarks = LxSet<Benchmark>(
    initial: BenchmarkCatalog.allBenchmarks.toSet(),
  );

  final results = LxMap<String, List<BenchmarkResult>>();
  final lastEnvironment = LxVar<BenchmarkEnvironment?>(null);
  final lastOutcome = LxVar<RunOutcome?>(null);

  final isRunning = LxVar(false);
  final stopRequested = LxVar(false);
  final currentStatus = LxVar('');

  /// Empty when automation drives [runner] without calling [runAll].
  final steps = LxVar<List<RunStep>>(const []);
  final completedSteps = LxVar(0);

  /// The UI workload being measured. The sheet is unmounted while this is set.
  final activeBenchmarkWidget = LxVar<WidgetBuilder?>(null);

  final expandedBenchmark = LxVar<Benchmark?>(null);
  final uiMetric = LxVar(TimingMetric.build);

  bool get hasSelection =>
      selectedFrameworks.isNotEmpty && selectedBenchmarks.isNotEmpty;

  /// Fraction of the current run that is finished, or null outside [runAll].
  double? get progress => isRunning.value && steps.value.isNotEmpty
      ? completedSteps.value / steps.value.length
      : null;

  Future<void> mountBenchmarkWidget(WidgetBuilder builder) async {
    activeBenchmarkWidget.value = builder;
    // Give the frame that mounts the workload time to complete.
    await Future.delayed(const Duration(milliseconds: 50));
  }

  Future<void> runAll() async {
    if (isRunning.value) return;

    final benchmarks = availableBenchmarks
        .where(selectedBenchmarks.contains)
        .toList();
    final frameworks = Framework.values
        .where(selectedFrameworks.contains)
        .toList();
    final plan = interleavedRunOrder(
      benchmarks,
      frameworks,
      rounds: BenchmarkRunner.defaultRounds,
    ).toList();

    results.clear();
    lastOutcome.value = null;
    lastEnvironment.value = BenchmarkEnvironment.capture(
      executionContext: 'app',
      benchmarkProfile: BenchmarkConfig.profileName,
      iterations: BenchmarkRunner.defaultIterations,
      warmupIterations: BenchmarkRunner.defaultWarmupIterations,
      rounds: BenchmarkRunner.defaultRounds,
      frameworks: frameworks,
      benchmarks: benchmarks,
      frameworkOrderRotation: true,
    );
    steps.value = plan;
    completedSteps.value = 0;
    stopRequested.value = false;
    isRunning.value = true;

    final clock = Stopwatch()..start();
    try {
      for (final (:benchmark, :framework, :measured) in plan) {
        if (stopRequested.value) break;
        final earlier = _resultOf(benchmark, framework);
        // More rounds cannot make a rejected result valid.
        if (earlier?.success == false) {
          completedSteps.value++;
          continue;
        }
        // The framework comes first because long titles are cut on phones.
        currentStatus.value = '${framework.label}, ${benchmark.title}';
        if (!benchmark.isUI) activeBenchmarkWidget.value = null;

        final result = await runner.runBenchmark(
          benchmark,
          framework,
          iterations:
              BenchmarkRunner.defaultIterations ~/
              BenchmarkRunner.defaultRounds,
          mountWidget: mountBenchmarkWidget,
        );
        if (isClosed) return;

        // A failure rejects the result even in the unmeasured round.
        if (measured || !result.success) {
          final row = results[benchmark.name] ?? const <BenchmarkResult>[];
          results[benchmark.name] = earlier == null
              ? [...row, result]
              : [
                  for (final other in row)
                    identical(other, earlier)
                        ? earlier.withRound(result)
                        : other,
                ];
        }
        completedSteps.value++;
      }
    } finally {
      if (!isClosed) {
        lastOutcome.value = RunOutcome(
          workloads: benchmarks.length,
          completed: completedSteps.value,
          total: plan.length,
          failed: results.values
              .expand((results) => results)
              .where((result) => !result.success)
              .length,
          elapsed: clock.elapsed,
        );
        activeBenchmarkWidget.value = null;
        steps.value = const [];
        currentStatus.value = '';
        isRunning.value = false;
      }
    }
  }

  /// Ends the run after the current round, which cannot be interrupted without
  /// skipping its verification and cleanup.
  void stop() {
    if (isRunning.value) stopRequested.value = true;
  }

  Future<void> copyResults({bool json = false}) => Clipboard.setData(
    ClipboardData(
      text: json
          ? BenchmarkReporter.generateJsonReport(
              results: results,
              environment: lastEnvironment.value,
            )
          : BenchmarkReporter.generateMarkdownReport(
              results: results,
              title: 'Benchmark Results',
              environment: lastEnvironment.value,
            ),
    ),
  );

  BenchmarkResult? _resultOf(Benchmark benchmark, Framework framework) {
    for (final result in results[benchmark.name] ?? const <BenchmarkResult>[]) {
      if (result.framework == framework) return result;
    }
    return null;
  }

  /// A framework that waits for its next round shows its median so far.
  CellState cellState(Benchmark benchmark, Framework framework) {
    bool matches(RunStep step) =>
        step.benchmark == benchmark && step.framework == framework;

    final result = _resultOf(benchmark, framework);
    if (result != null && !result.success) return CellState.failed;
    final plan = steps.value;
    if (isRunning.value &&
        completedSteps.value < plan.length &&
        matches(plan[completedSteps.value])) {
      return CellState.running;
    }
    if (result != null) return CellState.measured;
    if (isRunning.value) {
      return plan.any(matches) ? CellState.queued : CellState.excluded;
    }
    return selectedBenchmarks.contains(benchmark) &&
            selectedFrameworks.contains(framework)
        ? CellState.planned
        : CellState.excluded;
  }

  /// Whether every step this run plans for [benchmark] has a result. Ratios
  /// would keep changing before then.
  bool isSettled(Benchmark benchmark) {
    if (!isRunning.value || steps.value.isEmpty) return true;
    final last = steps.value.lastIndexWhere(
      (step) => step.benchmark == benchmark,
    );
    return last < completedSteps.value;
  }

  void toggleFramework(Framework framework) {
    if (!selectedFrameworks.remove(framework)) {
      selectedFrameworks.add(framework);
    }
  }

  void toggleBenchmark(Benchmark benchmark) {
    if (!selectedBenchmarks.remove(benchmark)) {
      selectedBenchmarks.add(benchmark);
    }
  }

  /// Clears a fully selected group and otherwise selects all of it.
  void toggleGroup(List<Benchmark> group) {
    if (group.every(selectedBenchmarks.contains)) {
      selectedBenchmarks.removeAll(group);
    } else {
      selectedBenchmarks.addAll(group);
    }
  }

  void toggleExpanded(Benchmark benchmark) => expandedBenchmark.value =
      expandedBenchmark.value == benchmark ? null : benchmark;
}
