// ignore_for_file: avoid_print

import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../reporting/benchmark_result.dart';
import 'benchmark.dart';
import 'measured_frames.dart';

class BenchmarkRunner {
  static const int defaultIterations = 50;
  static const int defaultWarmupIterations = 5;

  /// Lets the dashboard paint its status before a synchronous workload blocks
  /// the UI isolate. This is a delay because an occluded window has no frames.
  static const _statusPaintDelay = Duration(milliseconds: 50);
  static const _logicSampleGap = Duration(milliseconds: 10);

  /// Runs a specific benchmark for a specific framework.
  /// Measures each iteration in the runner to keep timing consistent.
  Future<BenchmarkResult> runBenchmark(
    Benchmark benchmark,
    Framework framework, {
    int iterations = defaultIterations,
    int warmupIterations = defaultWarmupIterations,
    Future<void> Function(WidgetBuilder builder)? mountWidget,
  }) async {
    final impl = benchmark.createImplementation(framework);
    final samples = <int>[];
    bool success = true;
    String? error;
    MeasuredFrames? frames;
    List<Map<String, int>> frameTimings = const [];

    try {
      print('Running ${benchmark.name} for ${framework.label}...');
      await Future.delayed(_statusPaintDelay);
      await impl.setup();

      if (benchmark.isUI) {
        if (mountWidget == null) {
          throw 'UI Benchmark requires mountWidget callback';
        }

        // Mount the widget once for the session (or per iteration? Per session is better for "update" benchmarks)
        // For these benchmarks (list update), we want to measure the update on an already mounted widget.
        await mountWidget((context) => impl.build(context));
        frames = MeasuredFrames(iterations);
        SchedulerBinding.instance.addTimingsCallback(frames.receive);

        // Allow layout/paint to settle
        await Future.delayed(const Duration(milliseconds: 200));

        for (int i = 0; i < warmupIterations; i++) {
          await impl.run();
          await _waitForFrame();
          await impl.verify();
        }

        for (int i = 0; i < iterations; i++) {
          // Ensure we are stable
          await Future.delayed(const Duration(milliseconds: 16));

          final stopwatch = Stopwatch()..start();
          await impl.run(); // Triggers setState/notifyListeners

          await _waitForFrame(); // Build completion; raster timing is separate.
          stopwatch.stop();
          frames.measure(
            WidgetsBinding.instance.platformDispatcher.frameData.frameNumber,
          );

          await impl.verify();
          samples.add(stopwatch.elapsedMicroseconds);
        }
        await frames.complete.timeout(const Duration(seconds: 5));
        frameTimings = frames.samples;
      } else {
        for (int i = 0; i < warmupIterations; i++) {
          await impl.run();
          await impl.verify();
          await Future.delayed(_logicSampleGap);
        }

        for (int i = 0; i < iterations; i++) {
          final stopwatch = Stopwatch()..start();
          await impl.run();
          stopwatch.stop();
          await impl.verify();
          samples.add(stopwatch.elapsedMicroseconds);
          await Future.delayed(_logicSampleGap);
        }
      }
    } catch (e, stack) {
      success = false;
      error = '$e\n$stack';
      print('Error running ${benchmark.name} for ${framework.label}: $e');
    } finally {
      if (frames != null) {
        SchedulerBinding.instance.removeTimingsCallback(frames.receive);
      }
      if (benchmark.isUI && mountWidget != null) {
        try {
          await mountWidget((context) => const SizedBox.shrink());
        } catch (e, stack) {
          success = false;
          error = [if (error != null) error, 'Unmount: $e\n$stack'].join('\n');
        }
      }
      try {
        await impl.teardown();
      } catch (e, stack) {
        success = false;
        error = [if (error != null) error, 'Teardown: $e\n$stack'].join('\n');
        print('Error tearing down ${benchmark.name}: $e');
      }
    }

    return BenchmarkResult(
      framework: framework,
      benchmarkName: benchmark.name,
      classification: benchmark.classification,
      comparisonNote: benchmark.comparisonNote,
      implementationLabel: benchmark.implementationLabel(framework),
      measurement: benchmark.isUI
          ? 'Update to frame end (wall time, includes frame wait; excludes raster completion)'
          : 'Completed logic work (wall time)',
      frameTimings: success ? frameTimings : const [],
      samplesMicros: success ? samples : const [],
      warmupIterations: warmupIterations,
      success: success,
      error: error,
    );
  }

  Future<void> _waitForFrame() =>
      SchedulerBinding.instance.endOfFrame.timeout(const Duration(seconds: 5));
}
