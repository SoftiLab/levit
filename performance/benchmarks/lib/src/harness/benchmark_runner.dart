// ignore_for_file: avoid_print

import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../reporting/benchmark_result.dart';
import 'benchmark.dart';
import 'measured_frames.dart';

class BenchmarkRunner {
  /// Samples per framework and workload, across every round.
  static const int defaultIterations = 50;

  /// Warmups before each round. Logic workloads also warm up for at least
  /// [_minimumLogicWarmup].
  static const int defaultWarmupIterations = 5;

  /// Rounds that an interleaved run splits [defaultIterations] into.
  static const int defaultRounds = 5;

  /// Lets the dashboard paint its status before a synchronous workload blocks
  /// the UI isolate. This is a delay because an occluded window has no frames.
  static const _statusPaintDelay = Duration(milliseconds: 50);

  /// The status delay leaves the CPU idle, and a few warmups of a workload that
  /// takes microseconds would end before its clock speed recovers.
  static const _minimumLogicWarmup = Duration(milliseconds: 100);

  /// Runs one uninterrupted block of samples for a specific framework.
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
    final updates = <Map<String, int>>[];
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

          final rebuildsBefore = impl.rebuilds;
          // The first widget that an update marks for rebuild would otherwise
          // pay for asking the engine for a frame. The frame cannot begin
          // before this turn of the event loop ends.
          SchedulerBinding.instance.scheduleFrame();
          final stopwatch = Stopwatch()..start();
          await impl.run(); // Triggers setState/notifyListeners
          // The update runs before its frame begins, so the engine's build
          // timing does not include it.
          final updateMicros = stopwatch.elapsedMicroseconds;

          await _waitForFrame(); // Build completion; raster timing is separate.
          stopwatch.stop();
          frames.measure(
            WidgetsBinding.instance.platformDispatcher.frameData.frameNumber,
          );

          await impl.verify();
          samples.add(stopwatch.elapsedMicroseconds);
          updates.add({
            'updateUs': updateMicros,
            'rebuilds': impl.rebuilds - rebuildsBefore,
          });
        }
        await frames.complete.timeout(const Duration(seconds: 5));
        frameTimings = [
          for (final (index, frame) in frames.samples.indexed)
            {...updates[index], ...frame},
        ];
      } else {
        final warmup = Stopwatch()..start();
        for (
          int i = 0;
          i < warmupIterations ||
              (warmupIterations > 0 && warmup.elapsed < _minimumLogicWarmup);
          i++
        ) {
          await impl.run();
          await impl.verify();
          await _yieldToUi();
        }

        for (int i = 0; i < iterations; i++) {
          final stopwatch = Stopwatch()..start();
          await impl.run();
          stopwatch.stop();
          await impl.verify();
          samples.add(stopwatch.elapsedMicroseconds);
          await _yieldToUi();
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

  /// Takes one event-loop turn, so the dashboard can paint and handle input.
  /// Waiting longer lets the CPU slow down, which made samples of the same work
  /// differ by more than two times.
  Future<void> _yieldToUi() => Future.delayed(Duration.zero);

  Future<void> _waitForFrame() =>
      SchedulerBinding.instance.endOfFrame.timeout(const Duration(seconds: 5));
}
