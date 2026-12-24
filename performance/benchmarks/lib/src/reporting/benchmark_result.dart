import 'dart:math' as math;

import '../harness/benchmark.dart';

/// Samples and verification outcome for one workload and framework.
class BenchmarkResult {
  final Framework framework;
  final String benchmarkName;
  final BenchmarkClassification classification;
  final String? comparisonNote;
  final String? implementationLabel;
  final String measurement;
  final List<Map<String, int>> frameTimings;
  final List<int> samplesMicros;
  final int warmupIterations;

  /// Equal blocks that the samples were taken in, in order. Other frameworks
  /// ran between them.
  final int rounds;
  final bool success;
  final String? error;

  BenchmarkResult({
    required this.framework,
    required this.benchmarkName,
    required this.classification,
    required this.samplesMicros,
    required this.warmupIterations,
    this.rounds = 1,
    this.success = true,
    this.error,
    this.comparisonNote,
    this.implementationLabel,
    this.measurement = 'Completed logic work (wall time)',
    this.frameTimings = const [],
  });

  /// Adds the samples of a later [round] of the same work. A failure in either
  /// one rejects them all.
  BenchmarkResult withRound(BenchmarkResult round) {
    final valid = success && round.success;
    return BenchmarkResult(
      framework: framework,
      benchmarkName: benchmarkName,
      classification: classification,
      comparisonNote: comparisonNote,
      implementationLabel: implementationLabel,
      measurement: measurement,
      samplesMicros: valid
          ? [...samplesMicros, ...round.samplesMicros]
          : const [],
      frameTimings: valid ? [...frameTimings, ...round.frameTimings] : const [],
      warmupIterations: warmupIterations,
      rounds: rounds + round.rounds,
      success: valid,
      error: error ?? round.error,
    );
  }

  String get displayLabel => implementationLabel ?? framework.label;

  /// Describes run validity, independently of how fast the implementation was.
  String get statusAssessment => success
      ? 'The benchmark completed successfully, its results passed verification, '
            'and its resources were cleaned up successfully.'
      : 'The benchmark could not complete all execution, verification, and '
            'cleanup checks successfully. Its timings are invalid for performance comparisons.';

  String get statusDescription =>
      '${success ? 'OK' : 'Error'} — $statusAssessment';

  int get p95Micros => percentile(95);

  /// Nearest-rank percentile; frame metrics use matched engine frames only.
  int percentile(int percent, {String? frameMetric}) {
    final values = frameMetric == null
        ? [...samplesMicros]
        : frameTimings.map((sample) => sample[frameMetric]!).toList();
    if (values.isEmpty) return 0;
    values.sort();
    return values[(values.length * percent / 100).ceil().clamp(
          1,
          values.length,
        ) -
        1];
  }

  Map<String, Object?> toJson() => {
    'framework': framework.name,
    'implementation': displayLabel,
    'benchmark': benchmarkName,
    'classification': classification.name,
    'comparisonNote': comparisonNote,
    'measurement': measurement,
    'warmupIterations': warmupIterations,
    'rounds': rounds,
    'samplesMicros': samplesMicros,
    'frameTimings': frameTimings,
    'success': success,
    'statusAssessment': statusAssessment,
    'error': error,
  };

  int get iterations => samplesMicros.length;

  int get durationMicros => medianMicros;

  double get durationMs => durationMicros / 1000.0;

  double get meanMicros {
    if (samplesMicros.isEmpty) return 0;
    final total = samplesMicros.fold<int>(0, (sum, value) => sum + value);
    return total / samplesMicros.length;
  }

  int get medianMicros {
    if (samplesMicros.isEmpty) return 0;
    final sorted = [...samplesMicros]..sort();
    final middle = sorted.length ~/ 2;
    if (sorted.length.isOdd) {
      return sorted[middle];
    }
    return ((sorted[middle - 1] + sorted[middle]) / 2).round();
  }

  int get minMicros => samplesMicros.isEmpty ? 0 : samplesMicros.reduce(_min);

  int get maxMicros => samplesMicros.isEmpty ? 0 : samplesMicros.reduce(_max);

  double get stdDevMicros {
    if (samplesMicros.length < 2) return 0;
    final mean = meanMicros;
    final squaredDiffs = samplesMicros.fold<double>(
      0,
      (sum, value) => sum + (value - mean) * (value - mean),
    );
    return math.sqrt(squaredDiffs / samplesMicros.length);
  }

  @override
  String toString() =>
      '$framework - $benchmarkName: ${durationMs.toStringAsFixed(2)}ms';
}

int _min(int a, int b) => a < b ? a : b;

int _max(int a, int b) => a > b ? a : b;
