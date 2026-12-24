import 'dart:math' as math;

import '../harness/benchmark.dart';
import '../reporting/benchmark_result.dart';

/// Which recorded timing the sheet shows for UI workloads.
enum TimingMetric {
  update(
    'Update',
    'State change and its delivery, before the frame that shows it',
    'updateUs',
  ),
  build('Build', 'Build phase of each matched engine frame', 'buildUs'),
  raster('Raster', 'Raster phase of each matched engine frame', 'rasterUs'),
  wall(
    'Frame end',
    'Update to frame end, not ranked because it includes the wait for the '
        'display',
  );

  const TimingMetric(this.label, this.description, [this.frameKey]);

  final String label;
  final String description;

  /// Key in [BenchmarkResult.frameTimings], or null for wall time.
  final String? frameKey;
}

extension BenchmarkTitle on Benchmark {
  /// [name] without its suffix; the sheet already groups UI workloads.
  String get title => name.replaceFirst(RegExp(r' \(UI\)$'), '');
}

/// Statistics for one successful result under one metric.
class Timings {
  Timings(this.result, TimingMetric metric)
    : samples = metric.frameKey == null
          ? result.samplesMicros
          : [for (final frame in result.frameTimings) frame[metric.frameKey]!],
      // Match the percentiles that the copied reports print for each metric.
      median = metric.frameKey == null
          ? result.medianMicros
          : result.percentile(50, frameMetric: metric.frameKey),
      _frameKey = metric.frameKey,
      p95 = result.percentile(95, frameMetric: metric.frameKey);

  final BenchmarkResult result;
  final List<int> samples;
  final int median;
  final int p95;
  final String? _frameKey;

  /// The median of each round, in the order the rounds ran.
  late final List<int> roundMedians = () {
    final size = samples.length ~/ result.rounds;
    return [
      for (var round = 0; round < result.rounds; round++)
        _middle(samples.sublist(round * size, (round + 1) * size)),
    ];
  }();

  /// Widgets under test that each update rebuilt, for UI frame metrics.
  int? get rebuilds => _frameKey == null
      ? null
      : result.frameTimings.first.containsKey('rebuilds')
      ? result.percentile(50, frameMetric: 'rebuilds')
      : null;

  static int _middle(List<int> values) {
    values.sort();
    final half = values.length ~/ 2;
    return values.length.isOdd
        ? values[half]
        : ((values[half - 1] + values[half]) / 2).round();
  }

  late final int min = samples.reduce(math.min);
  late final int max = samples.reduce(math.max);
  late final double mean = samples.reduce((a, b) => a + b) / samples.length;
  late final double stdDev = math.sqrt(
    samples.fold(0.0, (sum, v) => sum + (v - mean) * (v - mean)) /
        samples.length,
  );
}

/// The successful results of one workload, fastest first.
class Comparison {
  Comparison(Iterable<BenchmarkResult> results, TimingMetric metric)
    : timings = [
        for (final result in results)
          if (result.success) Timings(result, metric),
      ]..removeWhere((t) => t.samples.isEmpty) {
    timings.sort((a, b) => a.median.compareTo(b.median));
  }

  final List<Timings> timings;

  Timings? operator [](Framework framework) =>
      timings.where((t) => t.result.framework == framework).firstOrNull;

  /// Null when there is nothing to compare with.
  double? ratio(Timings timing) => timings.length < 2
      ? null
      : timing.median / math.max(1, timings.first.median);

  /// Fewer rounds than this agree too easily by chance.
  static const minimumRounds = 3;

  /// Whether the fastest result beat [timing] in every round, not only in the
  /// medians of all samples.
  bool isConfirmed(Timings timing) {
    final fastest = timings.first.roundMedians;
    final other = timing.roundMedians;
    if (fastest.length != other.length || other.length < minimumRounds) {
      return false;
    }
    for (var round = 0; round < other.length; round++) {
      if (fastest[round] >= other[round]) return false;
    }
    return true;
  }

  /// Names the fastest only when it leads every other result by at least five
  /// percent and in every round. A multiple that some round contradicts is
  /// marked as approximate.
  String? ratioLabel(Timings timing) {
    final value = ratio(timing);
    if (value == null) return null;
    if (timing == timings.first) {
      final wins = timings
          .skip(1)
          .every((other) => ratio(other)! >= 1.05 && isConfirmed(other));
      return wins ? 'fastest' : formatRatio(1);
    }
    final label = formatRatio(math.max(1, value));
    if (!isConfirmed(timing)) return '~$label';
    // Below the clock's resolution, only a lower bound is known.
    return timings.first.median == 0 && timing.median > 0 ? '>$label' : label;
  }

  /// Step on the slowness ramp, from 0 (close to the fastest, or not confirmed
  /// to be slower) to 4.
  int heat(Timings timing) {
    if (!isConfirmed(timing)) return 0;
    final value = ratio(timing) ?? 1;
    return heatThresholds.where((threshold) => value >= threshold).length;
  }

  static const heatThresholds = [1.5, 3, 10, 100];
}

String formatRatio(double value) =>
    '${value < 9.95 ? value.toStringAsFixed(1) : _grouped(value.round())}×';

/// Splits a duration into its number and unit so each can be styled.
(String, String) splitMicros(num micros) {
  if (micros < 1) return (micros == 0 ? '<1' : micros.toStringAsFixed(1), 'µs');
  if (micros < 999.5) return (micros.round().toString(), 'µs');
  final (value, unit) = micros < 999500
      ? (micros / 1000, 'ms')
      : (micros / 1000000, 's');
  final digits = value < 9.995
      ? 2
      : value < 99.95
      ? 1
      : 0;
  return (value.toStringAsFixed(digits), unit);
}

String formatMicros(num micros) {
  final (value, unit) = splitMicros(micros);
  return '$value $unit';
}

String formatElapsed(Duration elapsed) => elapsed.inMinutes == 0
    ? '${elapsed.inSeconds} s'
    : '${elapsed.inMinutes} min ${elapsed.inSeconds % 60} s';

String _grouped(int value) =>
    value.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+$)'), (_) => ',');
