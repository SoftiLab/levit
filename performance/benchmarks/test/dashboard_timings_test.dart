import 'package:benchmarks/src/dashboard/sample_scale.dart';
import 'package:benchmarks/src/dashboard/timings.dart';
import 'package:benchmarks/src/harness/benchmark.dart';
import 'package:benchmarks/src/reporting/benchmark_result.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  BenchmarkResult result(
    Framework framework,
    List<int> samples, {
    bool success = true,
    int rounds = 1,
  }) => BenchmarkResult(
    framework: framework,
    benchmarkName: 'Workload',
    classification: BenchmarkClassification.comparative,
    samplesMicros: samples,
    warmupIterations: 0,
    rounds: rounds,
    success: success,
  );

  /// One sample per round for each framework.
  Comparison compareRounds(List<List<int>> samples) => Comparison([
    for (final (index, rounds) in samples.indexed)
      result(Framework.values[index], rounds, rounds: rounds.length),
  ], TimingMetric.wall);

  List<String?> roundLabels(List<List<int>> samples) {
    final comparison = compareRounds(samples);
    return [
      for (final (index, _) in samples.indexed)
        comparison.ratioLabel(comparison[Framework.values[index]]!),
    ];
  }

  /// Every round agrees on these medians.
  List<String?> labels(List<int> medians) =>
      roundLabels([for (final median in medians) List.filled(3, median)]);

  group('ratio labels', () {
    test('name the fastest and scale the others from it', () {
      expect(labels([20, 10, 125, 12340]), [
        '2.0×',
        'fastest',
        '13×',
        '1,234×',
      ]);
    });

    test('name no fastest when another median is within five percent', () {
      expect(labels([16400, 16600, 33000]), ['1.0×', '1.0×', '2.0×']);
    });

    test('are lower bounds when the fastest is below clock resolution', () {
      expect(labels([0, 12]), ['fastest', '>12×']);
      expect(labels([0, 0]), ['1.0×', '~1.0×']);
    });

    test('name no fastest when one round contradicts the medians', () {
      final samples = [
        [10, 10, 10, 10, 30],
        [20, 20, 20, 20, 20],
      ];
      expect(roundLabels(samples), ['1.0×', '~2.0×']);
      final comparison = compareRounds(samples);
      expect(comparison.heat(comparison.timings.last), 0);
    });

    test('need three rounds that both results completed', () {
      expect(
        roundLabels([
          [10, 10],
          [20, 20],
        ]),
        ['1.0×', '~2.0×'],
      );
      expect(
        roundLabels([
          [10, 10, 10, 10],
          [20, 20, 20],
        ]),
        ['1.0×', '~2.0×'],
      );
    });

    test('are absent without a second result', () {
      expect(labels([10]), [null]);
    });
  });

  test('failed results take no part in a comparison', () {
    final comparison = Comparison([
      result(Framework.levit, [50]),
      result(Framework.vanilla, [], success: false),
    ], TimingMetric.wall);
    expect(comparison.timings, hasLength(1));
    expect(comparison[Framework.vanilla], isNull);
  });

  test('round medians keep the order in which the rounds ran', () {
    final timings = Timings(
      result(Framework.levit, [9, 1, 5, 40, 20, 30], rounds: 2),
      TimingMetric.wall,
    );
    expect(timings.roundMedians, [5, 30]);
    expect(timings.samples, [9, 1, 5, 40, 20, 30]);
  });

  test('durations keep three significant digits across units', () {
    expect(
      [
        0,
        0.4,
        7,
        999,
        1000,
        9996,
        80671,
        108999,
        999499,
        999500,
        2500000,
      ].map(formatMicros),
      [
        '<1 µs',
        '0.4 µs',
        '7 µs',
        '999 µs',
        '1.00 ms',
        '10.0 ms',
        '80.7 ms',
        '109 ms',
        '999 ms',
        '1.00 s',
        '2.50 s',
      ],
    );
  });

  group('sample scale', () {
    test('spans every sample with rounded ticks', () {
      for (final samples in [
        [0, 0],
        [5, 5],
        [1, 1000000],
        [497, 108999],
        [16400, 17100],
        [3, 25],
        [100, 10000],
      ]) {
        final scale = SampleScale(samples);
        expect(scale.ticks.length, inInclusiveRange(2, 8), reason: '$samples');
        expect(scale.position(scale.ticks.first), 0);
        expect(scale.position(scale.ticks.last), closeTo(1, 1e-9));
        for (final sample in samples.where((sample) => sample > 0)) {
          expect(sample, greaterThanOrEqualTo(scale.ticks.first));
          expect(sample, lessThanOrEqualTo(scale.ticks.last));
        }
      }
    });

    test('uses a log axis only for wide ranges', () {
      expect(SampleScale([497, 108999]).isLog, isTrue);
      expect(SampleScale([16400, 17100]).isLog, isFalse);
    });
  });
}
