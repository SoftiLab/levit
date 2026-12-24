import 'dart:math' as math;

/// Maps sample durations to a shared horizontal axis.
///
/// Implementations of one workload can differ by three orders of magnitude, so
/// wide ranges use a log scale. Narrow ranges stay linear.
class SampleScale {
  SampleScale._(this.isLog, this.ticks);

  factory SampleScale(Iterable<int> samples) {
    // Zero means below the clock's resolution and has no logarithm.
    final low = math.max(1, samples.reduce(math.min));
    final high = math.max(low, samples.reduce(math.max));
    return high / low >= 8
        ? SampleScale._(true, _logTicks(low, high))
        : SampleScale._(false, _linearTicks(low, high));
  }

  final bool isLog;

  /// Rounded values that span every sample, first and last included.
  final List<double> ticks;

  /// Position of [micros] between the first tick (0) and the last (1).
  double position(num micros) {
    final value = micros.clamp(ticks.first, ticks.last).toDouble();
    return isLog
        ? math.log(value / ticks.first) / math.log(ticks.last / ticks.first)
        : (value - ticks.first) / (ticks.last - ticks.first);
  }

  static List<double> _logTicks(int low, int high) {
    // Past two decades, a label per power of ten is as dense as a phone fits.
    final multiples = high / low >= 100 ? const [1] : const [1, 2, 5];
    final candidates = [
      for (var power = 1.0; power <= high * 10; power *= 10)
        for (final multiple in multiples) power * multiple,
    ];
    final first = candidates.lastIndexWhere((tick) => tick <= low);
    final last = candidates.indexWhere((tick) => tick >= high);
    return candidates.sublist(first, last + 1);
  }

  static List<double> _linearTicks(int low, int high) {
    final rough = math.max(1, high - low) / 3;
    final power = math.pow(10, (math.log(rough) / math.ln10).floor());
    final step = math.max(
      1.0,
      [1, 2, 5, 10].firstWhere((m) => m * power >= rough) * power.toDouble(),
    );
    final first = (low / step).floor();
    final last = math.max(first + 1, (high / step).ceil());
    return [for (var i = first; i <= last; i++) i * step];
  }
}
