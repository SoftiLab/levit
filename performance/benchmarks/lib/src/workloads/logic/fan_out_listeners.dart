import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:get/get.dart';
import 'package:levit_flutter/levit_flutter.dart';

import '../../harness/benchmark.dart';
import '../../harness/benchmark_config.dart';
import '../counter_state.dart';
import 'fan_out_work.dart';

/// Broadcast cost alone. `FanOutBenchmark` adds a derived value per consumer.
class FanOutListenersBenchmark extends Benchmark {
  @override
  String get name => 'Fan Out to Listeners';

  @override
  String get description =>
      'One source notifies ${BenchmarkConfig.fanOutDependents} plain listeners, ${BenchmarkConfig.fanOutUpdates} times per sample. Nothing is derived.';

  @override
  bool get isUI => false;

  @override
  BenchmarkImplementation createImplementation(Framework framework) =>
      switch (framework) {
        Framework.levit => LevitFanOutListeners(),
        Framework.vanilla => VanillaFanOutListeners(),
        Framework.getx => GetXFanOutListeners(),
        Framework.bloc => BlocFanOutListeners(),
        Framework.riverpod => RiverpodFanOutListeners(),
      };
}

class LevitFanOutListeners extends FanOutWork {
  final source = LxVar(0);

  @override
  int get sourceValue => source.value;

  @override
  void incrementSource() => source.value++;

  @override
  Future<void> setup() async {
    for (var i = 0; i < BenchmarkConfig.fanOutDependents; i++) {
      source.addListener(() => deliver(i, source.value + i));
    }
  }

  @override
  Future<void> teardown() async => source.dispose();
}

class VanillaFanOutListeners extends FanOutWork {
  final source = ValueNotifier(0);

  @override
  int get sourceValue => source.value;

  @override
  void incrementSource() => source.value++;

  @override
  Future<void> setup() async {
    for (var i = 0; i < BenchmarkConfig.fanOutDependents; i++) {
      source.addListener(() => deliver(i, source.value + i));
    }
  }

  @override
  Future<void> teardown() async => source.dispose();
}

class GetXFanOutListeners extends FanOutWork {
  final source = 0.obs;
  final _subscriptions = <StreamSubscription<int>>[];

  @override
  int get sourceValue => source.value;

  @override
  void incrementSource() => source.value++;

  @override
  Future<void> setup() async {
    for (var i = 0; i < BenchmarkConfig.fanOutDependents; i++) {
      _subscriptions.add(source.listen((value) => deliver(i, value + i)));
    }
  }

  @override
  Future<void> teardown() async {
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    source.close();
  }
}

class BlocFanOutListeners extends FanOutWork {
  final source = CounterCubit();
  final _subscriptions = <StreamSubscription<int>>[];

  @override
  int get sourceValue => source.state;

  @override
  void incrementSource() => source.increment();

  @override
  Future<void> setup() async {
    for (var i = 0; i < BenchmarkConfig.fanOutDependents; i++) {
      _subscriptions.add(
        source.stream.listen((value) => deliver(i, value + i)),
      );
    }
  }

  @override
  Future<void> teardown() async {
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    await source.close();
  }
}

class RiverpodFanOutListeners extends FanOutWork {
  final container = ProviderContainer();
  final source = counterProvider();

  @override
  int get sourceValue => container.read(source);

  @override
  void incrementSource() => container.read(source.notifier).increment();

  @override
  Future<void> setup() async {
    for (var i = 0; i < BenchmarkConfig.fanOutDependents; i++) {
      container.listen(source, (_, value) => deliver(i, value + i));
    }
  }

  @override
  Future<void> teardown() async => container.dispose();
}
