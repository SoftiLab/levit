import 'benchmark.dart';

/// Rotates the selected frameworks by one position per selected workload.
Iterable<(Benchmark, List<Framework>)> benchmarkRunOrder(
  Iterable<Benchmark> benchmarks,
  List<Framework> frameworks,
) sync* {
  if (frameworks.isEmpty) return;
  var offset = 0;
  for (final benchmark in benchmarks) {
    yield (benchmark, [...frameworks.skip(offset), ...frameworks.take(offset)]);
    offset = (offset + 1) % frameworks.length;
  }
}
