import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:levit_flutter/levit_flutter.dart';

import '../benchmark_config.dart';
import '../benchmark_environment.dart';
import '../benchmark_engine.dart';
import '../runners/benchmark_runner.dart';
import '../runners/benchmark_reporter.dart';
import 'benchmark_settings_controller.dart';

class AppBenchmarkController extends LevitController {
  AppBenchmarkController(this.settings);

  final BenchmarkSettingsController settings;
  final runner = BenchmarkRunner();
  final results = LxMap<String, List<BenchmarkResult>>(name: 'results');
  final lastEnvironment = LxVar<BenchmarkEnvironment?>(
    null,
    name: 'environment',
  );
  final isRunning = false.lx.named('isRunning');
  final currentStatus = 'Ready'.lx.named('status');
  final progress = 0.0.lx.named('progress');
  final activeBenchmarkWidget = LxVar<WidgetBuilder?>(
    null,
    name: 'activeWorkload',
  );

  List<Benchmark> get availableBenchmarks => settings.benchmarks.options;
  LxSet<Benchmark> get selectedBenchmarks => settings.benchmarks.selected;
  LxSet<Framework> get selectedFrameworks => settings.frameworks.selected;

  Iterable<BenchmarkResultGroup> get resultGroups sync* {
    for (final benchmark in availableBenchmarks) {
      final entries = results[benchmark.name];
      if (entries != null && entries.isNotEmpty) {
        yield BenchmarkResultGroup(benchmark, entries);
      }
    }
  }

  Future<void> _mountWidget(WidgetBuilder builder) async {
    if (isClosed) return;
    activeBenchmarkWidget.value = builder;
    await Future.delayed(const Duration(milliseconds: 50));
  }

  Future<void> runAll() async {
    if (isClosed || isRunning.value) return;
    isRunning.value = true;
    results.clear();
    progress.value = 0.0;

    final benchmarks = availableBenchmarks
        .where(selectedBenchmarks.contains)
        .toList();
    final sortedFrameworks = selectedFrameworks.toList()
      ..sort((a, b) => a.index.compareTo(b.index));
    lastEnvironment.value = BenchmarkEnvironment.capture(
      executionContext: 'app',
      benchmarkProfile: BenchmarkConfig.profileName,
      iterations: BenchmarkRunner.defaultIterations,
      warmupIterations: BenchmarkRunner.defaultWarmupIterations,
      frameworks: sortedFrameworks,
      benchmarks: benchmarks,
      frameworkOrderRotation: true,
    );
    final totalSteps = selectedFrameworks.length * benchmarks.length;
    int completedSteps = 0;

    for (
      int benchmarkIndex = 0;
      benchmarkIndex < benchmarks.length;
      benchmarkIndex++
    ) {
      final benchmark = benchmarks[benchmarkIndex];
      final frameworks = _frameworkOrderForBenchmark(benchmarkIndex);
      currentStatus.value = 'Benchmark: ${benchmark.name}';

      for (final fw in frameworks) {
        currentStatus.value = 'Running ${benchmark.name} on ${fw.label}...';

        final result = await runner.runBenchmark(
          benchmark,
          fw,
          mountWidget: _mountWidget,
        );

        if (isClosed) return;
        final currentResults = results[benchmark.name] ?? [];
        results[benchmark.name] = [...currentResults, result];

        completedSteps++;
        progress.value = completedSteps / totalSteps;
      }
    }

    activeBenchmarkWidget.value = null;
    isRunning.value = false;
    currentStatus.value = 'Done!';
    progress.value = 1.0;
  }

  List<Framework> _frameworkOrderForBenchmark(int benchmarkIndex) {
    final frameworks = selectedFrameworks.toList()
      ..sort((a, b) => a.index.compareTo(b.index));
    if (frameworks.isEmpty) return frameworks;

    final offset = benchmarkIndex % frameworks.length;
    return [...frameworks.skip(offset), ...frameworks.take(offset)];
  }

  Future<void> copyResults({bool json = false}) async {
    final report = json
        ? BenchmarkReporter.generateJsonReport(
            results: results,
            environment: lastEnvironment.value,
          )
        : BenchmarkReporter.generateMarkdownReport(
            results: results,
            title: 'Benchmark Results',
            environment: lastEnvironment.value,
          );

    await Clipboard.setData(ClipboardData(text: report));

    if (isClosed) return;
    currentStatus.value = 'Copied to clipboard!';
    await Future.delayed(const Duration(seconds: 2));
    if (!isClosed && !isRunning.value) {
      currentStatus.value = 'Ready';
    }
  }
}

class BenchmarkResultGroup {
  BenchmarkResultGroup(this.benchmark, this.entries)
    : ranked = [...entries]
        ..sort((a, b) => a.durationMs.compareTo(b.durationMs));

  final Benchmark benchmark;
  final List<BenchmarkResult> entries;
  final List<BenchmarkResult> ranked;

  double get chartMaximum {
    final longest = ranked.last.durationMs;
    return longest == 0 ? 1 : longest * 1.2;
  }
}
