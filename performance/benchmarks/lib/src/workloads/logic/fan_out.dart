import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:get/get.dart';
import 'package:levit_flutter/levit_flutter.dart';

import '../../harness/benchmark.dart';
import '../../harness/benchmark_config.dart';
import '../counter_state.dart';
import 'fan_out_work.dart';

/// Every framework keeps one derived value per consumer, as in the chain and
/// the diamond.
class FanOutBenchmark extends Benchmark {
  @override
  String get name => 'Fan Out to Computed Values';

  @override
  String get description =>
      'One source updates ${BenchmarkConfig.fanOutDependents} derived values, each with its own consumer, ${BenchmarkConfig.fanOutUpdates} times per sample.';

  @override
  bool get isUI => false;

  @override
  BenchmarkClassification get classification =>
      BenchmarkClassification.approximate;

  @override
  String get comparisonNote =>
      'Levit and Riverpod use their computed primitive. Vanilla, GetX and BLoC store each derived value in a holder that listens to the source.';

  @override
  BenchmarkImplementation createImplementation(Framework framework) =>
      switch (framework) {
        Framework.levit => LevitFanOutBenchmark(),
        Framework.vanilla => VanillaFanOutBenchmark(),
        Framework.getx => GetXFanOutBenchmark(),
        Framework.bloc => BlocFanOutBenchmark(),
        Framework.riverpod => RiverpodFanOutBenchmark(),
      };
}

class LevitFanOutBenchmark extends FanOutWork {
  LevitFanOutBenchmark({this.staticDeps = false});

  final bool staticDeps;
  final source = LxVar(0);
  final dependents = <LxComputed<int>>[];

  @override
  int get sourceValue => source.value;

  @override
  void incrementSource() => source.value++;

  @override
  Future<void> setup() async {
    for (var i = 0; i < BenchmarkConfig.fanOutDependents; i++) {
      final dependent = LxComputed(
        () => source.value + i,
        staticDeps: staticDeps,
      );
      dependent.addListener(() => deliver(i, dependent.value));
      dependents.add(dependent);
    }
  }

  @override
  Future<void> teardown() async {
    for (final dependent in dependents) {
      await dependent.dispose();
    }
    await source.dispose();
  }
}

class VanillaFanOutBenchmark extends FanOutWork {
  final source = ValueNotifier(0);
  final dependents = <ValueNotifier<int>>[];

  @override
  int get sourceValue => source.value;

  @override
  void incrementSource() => source.value++;

  @override
  Future<void> setup() async {
    for (var i = 0; i < BenchmarkConfig.fanOutDependents; i++) {
      final dependent = ValueNotifier(i);
      source.addListener(() => dependent.value = source.value + i);
      dependent.addListener(() => deliver(i, dependent.value));
      dependents.add(dependent);
    }
  }

  @override
  Future<void> teardown() async {
    source.dispose();
    for (final dependent in dependents) {
      dependent.dispose();
    }
  }
}

class GetXFanOutBenchmark extends FanOutWork {
  final source = 0.obs;
  final dependents = <RxInt>[];
  final _subscriptions = <StreamSubscription<int>>[];

  @override
  int get sourceValue => source.value;

  @override
  void incrementSource() => source.value++;

  @override
  Future<void> setup() async {
    for (var i = 0; i < BenchmarkConfig.fanOutDependents; i++) {
      final dependent = i.obs;
      _subscriptions
        ..add(source.listen((value) => dependent.value = value + i))
        ..add(dependent.listen((value) => deliver(i, value)));
      dependents.add(dependent);
    }
  }

  @override
  Future<void> teardown() async {
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    source.close();
    for (final dependent in dependents) {
      dependent.close();
    }
  }
}

class BlocFanOutBenchmark extends FanOutWork {
  final source = CounterCubit();
  final dependents = <CounterCubit>[];
  final _subscriptions = <StreamSubscription<int>>[];

  @override
  int get sourceValue => source.state;

  @override
  void incrementSource() => source.increment();

  @override
  Future<void> setup() async {
    for (var i = 0; i < BenchmarkConfig.fanOutDependents; i++) {
      final dependent = CounterCubit(i);
      _subscriptions
        ..add(source.stream.listen((value) => dependent.update(value + i)))
        ..add(dependent.stream.listen((value) => deliver(i, value)));
      dependents.add(dependent);
    }
  }

  @override
  Future<void> teardown() async {
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    await source.close();
    for (final dependent in dependents) {
      await dependent.close();
    }
  }
}

class RiverpodFanOutBenchmark extends FanOutWork {
  final container = ProviderContainer();
  final source = counterProvider();

  @override
  int get sourceValue => container.read(source);

  @override
  void incrementSource() => container.read(source.notifier).increment();

  @override
  Future<void> setup() async {
    for (var i = 0; i < BenchmarkConfig.fanOutDependents; i++) {
      final dependent = Provider((ref) => ref.watch(source) + i);
      container.listen(dependent, (_, value) => deliver(i, value));
    }
  }

  @override
  Future<void> teardown() async => container.dispose();
}
