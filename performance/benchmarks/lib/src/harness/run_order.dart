import 'benchmark.dart';

/// One round of one framework on one workload. Only [measured] rounds count
/// towards a result.
typedef RunStep = ({Benchmark benchmark, Framework framework, bool measured});

/// Rotates the selected frameworks by one position per selected workload.
Iterable<(Benchmark, List<Framework>)> benchmarkRunOrder(
  Iterable<Benchmark> benchmarks,
  List<Framework> frameworks,
) sync* {
  if (frameworks.isEmpty) return;
  var offset = 0;
  for (final benchmark in benchmarks) {
    yield (benchmark, _rotate(frameworks, offset++));
  }
}

/// Runs every framework once per round of a workload, so that a slow drift in
/// device speed reaches all of them instead of whichever ran last.
///
/// The order also rotates between rounds. With as many rounds as frameworks,
/// each framework takes every position once.
///
/// An unmeasured round comes first. Whichever framework opened a workload was
/// otherwise up to a quarter slower for that whole round.
Iterable<RunStep> interleavedRunOrder(
  Iterable<Benchmark> benchmarks,
  List<Framework> frameworks, {
  required int rounds,
}) sync* {
  if (frameworks.isEmpty) return;
  for (final (index, benchmark) in benchmarks.indexed) {
    for (var round = 0; round <= rounds; round++) {
      for (final framework in _rotate(frameworks, index + round)) {
        yield (benchmark: benchmark, framework: framework, measured: round > 0);
      }
    }
  }
}

List<Framework> _rotate(List<Framework> frameworks, int offset) {
  final start = offset % frameworks.length;
  return [...frameworks.skip(start), ...frameworks.take(start)];
}
