import 'dart:async';

import '../../harness/benchmark.dart';
import '../../harness/benchmark_config.dart';

/// The consumers and completion boundary shared by every fan-out fixture, so
/// that frameworks differ only in how they reach the consumers.
abstract class FanOutWork extends BenchmarkImplementation {
  /// The last value that each consumer received.
  final lastValues = List.filled(BenchmarkConfig.fanOutDependents, 0);

  /// How often each consumer was called.
  final deliveries = List.filled(BenchmarkConfig.fanOutDependents, 0);

  int expectedSource = 0;
  int _delivered = 0;
  Completer<void>? _pending;

  int get sourceValue;

  void incrementSource();

  /// Called by consumer [index]. Source value `n` must arrive as `n + index`.
  void deliver(int index, int value) {
    lastValues[index] = value;
    deliveries[index]++;
    _delivered++;
    if (_pending != null && _delivered == _expectedDeliveries) {
      _pending!.complete();
      _pending = null;
    }
  }

  int get _expectedDeliveries => expectedSource * lastValues.length;

  @override
  Future<void> run() async {
    for (var i = 0; i < BenchmarkConfig.fanOutUpdates; i++) {
      expectedSource++;
      incrementSource();
      if (_delivered < _expectedDeliveries) {
        final pending = _pending = Completer<void>();
        await pending.future.timeout(const Duration(seconds: 5));
      }
    }
  }

  @override
  Future<void> verify() async {
    if (sourceValue != expectedSource) {
      throw StateError(
        'Fan-out source mismatch: expected $expectedSource, got $sourceValue',
      );
    }
    for (var i = 0; i < lastValues.length; i++) {
      if (lastValues[i] != expectedSource + i ||
          deliveries[i] != expectedSource) {
        throw StateError(
          'Fan-out consumer $i received ${lastValues[i]} after '
          '${deliveries[i]} deliveries, expected ${expectedSource + i} after '
          '$expectedSource',
        );
      }
    }
  }
}
