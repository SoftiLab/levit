import 'package:flutter/widgets.dart';

/// Represents a state management framework being benchmarked.
enum Framework {
  vanilla,
  levit,
  getx,
  bloc,
  riverpod;

  String get label => switch (this) {
    levit => 'Levit',
    vanilla => 'Vanilla',
    getx => 'GetX',
    bloc => 'BLoC',
    riverpod => 'Riverpod',
  };
}

/// Indicates how strongly a benchmark supports cross-framework comparison.
enum BenchmarkClassification {
  comparative,
  approximate,
  featureDemo;

  String get label => switch (this) {
    comparative => 'Comparative',
    approximate => 'Approximate',
    featureDemo => 'Feature Demo',
  };
}

/// Abstract base class for all benchmarks.
abstract class Benchmark {
  String get name;
  String get description;

  /// Whether this benchmark measures UI performance or pure logic.
  bool get isUI;

  /// Indicates whether the benchmark is suitable for headline rankings.
  BenchmarkClassification get classification =>
      BenchmarkClassification.comparative;

  /// Short caveat to print alongside the benchmark results when needed.
  String? get comparisonNote => null;

  /// Names substitute primitives explicitly instead of attributing them to a
  /// framework that is not used by this fixture.
  String implementationLabel(Framework framework) => framework.label;

  /// Creates the framework-specific implementation.
  BenchmarkImplementation createImplementation(Framework framework);
}

/// Framework-specific implementation of a benchmark.
abstract class BenchmarkImplementation {
  /// Setup any necessary state.
  Future<void> setup();

  /// Run a full benchmark iteration and await any framework-specific settling.
  Future<void> run();

  /// Inspect post-conditions after an iteration. Do not trigger lazy computation
  /// or await delivery here: that work must complete inside [run].
  Future<void> verify() async {}

  /// Teardown/Cleanup.
  Future<void> teardown();

  /// For UI benchmarks, how many times the widgets that show the measured state
  /// have been built since [setup].
  int get rebuilds => 0;

  /// For UI benchmarks, provides the widget tree to render.
  Widget build(BuildContext context) => const SizedBox();
}
