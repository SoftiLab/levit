import 'package:flutter/widgets.dart';

import '../../harness/benchmark.dart';

/// Checks that the one widget observing a value was rebuilt with it, which the
/// state alone cannot show.
abstract class RenderedValueWork<T> extends BenchmarkImplementation {
  int updates = 0;
  T? _rendered;

  @override
  int rebuilds = 0;

  /// The value that the observing widget must show after [updates] updates.
  T get expected;

  void publish(T value);

  Widget buildValue(T value);

  /// Builds the observing widget. Fixtures call this inside their framework's
  /// reactive builder.
  Widget render(T value) {
    rebuilds++;
    _rendered = value;
    return buildValue(value);
  }

  @override
  Future<void> run() async {
    updates++;
    publish(expected);
  }

  @override
  Future<void> verify() async {
    if (_rendered != expected) {
      throw StateError('Expected $expected on screen, but it is $_rendered');
    }
  }
}
