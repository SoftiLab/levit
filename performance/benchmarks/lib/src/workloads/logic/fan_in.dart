import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:levit_flutter/levit_flutter.dart';
import '../../harness/benchmark_config.dart';
import '../../harness/benchmark_observer.dart';
import '../../harness/benchmark.dart';
import '../counter_state.dart';

class FanInBenchmark extends Benchmark {
  @override
  String get name => 'Fan In Update';

  @override
  String get description =>
      'Changes one of ${BenchmarkConfig.fanInInputs} inputs ${BenchmarkConfig.fanInUpdates} times per sample; waits for the observed sum of all inputs after each change.';

  @override
  bool get isUI => false;

  @override
  BenchmarkImplementation createImplementation(Framework framework) {
    switch (framework) {
      case Framework.levit:
        return LevitFanInBenchmark();
      case Framework.vanilla:
        return VanillaFanInBenchmark();
      case Framework.getx:
        return GetXFanInBenchmark();
      case Framework.bloc:
        return BlocFanInBenchmark();
      case Framework.riverpod:
        return RiverpodFanInBenchmark();
    }
  }
}

// --- Levit ---
class LevitFanInBenchmark extends BenchmarkImplementation {
  LevitFanInBenchmark({this.staticDeps = false});

  final bool staticDeps;
  final List<LxVar<int>> inputs = [];
  late LxComputed<int> output;
  late VoidCallback listener;
  final observed = BenchmarkObserver<int>();
  int expectedOutput = BenchmarkConfig.fanInInputs;

  @override
  Future<void> setup() async {
    inputs.clear();
    for (int i = 0; i < BenchmarkConfig.fanInInputs; i++) {
      inputs.add(LxVar(1));
    }

    // Create one computed that depends on all 1000 inputs
    output = LxComputed(() {
      int sum = 0;
      for (final input in inputs) {
        sum += input.value;
      }
      return sum;
    }, staticDeps: staticDeps);

    // Keep it active
    listener = () => observed.record(output.value);
    output.addListener(listener);
    expectedOutput = BenchmarkConfig.fanInInputs;
  }

  @override
  Future<void> run() async {
    for (var i = 0; i < BenchmarkConfig.fanInUpdates; i++) {
      // Update one input. This should trigger re-evaluation of output.
      inputs[0].value++;
      expectedOutput++;
      await observed.waitFor(expectedOutput);
    }
  }

  @override
  Future<void> verify() async {
    if (observed.count != expectedOutput - BenchmarkConfig.fanInInputs) {
      throw StateError('Incomplete fan-in consumer delivery');
    }
    if (observed.value != expectedOutput) {
      throw StateError(
        'Levit fan-in mismatch: expected $expectedOutput, got ${observed.value}',
      );
    }
  }

  @override
  Future<void> teardown() async {
    output.removeListener(listener);
    await output.dispose();
    for (final input in inputs) {
      await input.dispose();
    }
  }
}

// --- Vanilla (ChangeNotifier) ---
class VanillaFanInBenchmark extends BenchmarkImplementation {
  final List<ValueNotifier<int>> inputs = [];
  late ValueNotifier<int> output;
  final observed = BenchmarkObserver<int>();
  final List<VoidCallback> cleanup = [];
  int expectedOutput = BenchmarkConfig.fanInInputs;

  @override
  Future<void> setup() async {
    inputs.clear();
    cleanup.clear();
    for (int i = 0; i < BenchmarkConfig.fanInInputs; i++) {
      inputs.add(ValueNotifier(1));
    }

    output = ValueNotifier(BenchmarkConfig.fanInInputs);

    void update() {
      int sum = 0;
      for (final input in inputs) {
        sum += input.value;
      }
      output.value = sum;
      observed.record(sum);
    }

    // output depends on all inputs
    // In Vanilla, we must manually listen to all
    for (final input in inputs) {
      input.addListener(update);
      cleanup.add(() => input.removeListener(update));
    }
    expectedOutput = BenchmarkConfig.fanInInputs;
  }

  @override
  Future<void> run() async {
    for (var i = 0; i < BenchmarkConfig.fanInUpdates; i++) {
      inputs[0].value++;
      expectedOutput++;
      await observed.waitFor(expectedOutput);
    }
  }

  @override
  Future<void> verify() async {
    if (observed.count != expectedOutput - BenchmarkConfig.fanInInputs) {
      throw StateError('Incomplete fan-in consumer delivery');
    }
    if (observed.value != expectedOutput) {
      throw StateError(
        'Vanilla fan-in mismatch: expected $expectedOutput, got ${output.value}',
      );
    }
  }

  @override
  Future<void> teardown() async {
    for (final fn in cleanup) {
      fn();
    }
    for (final i in inputs) {
      i.dispose();
    }
    output.dispose();
  }
}

// --- GetX ---
class GetXFanInBenchmark extends BenchmarkImplementation {
  final List<RxInt> inputs = [];
  final List<StreamSubscription> subs = [];
  final RxInt sum = 0.obs;
  int expectedOutput = BenchmarkConfig.fanInInputs;
  final observed = BenchmarkObserver<int>();

  @override
  Future<void> run() async {
    for (var i = 0; i < BenchmarkConfig.fanInUpdates; i++) {
      inputs[0].value++;
      expectedOutput++;
      await observed.waitFor(expectedOutput);
    }
  }

  @override
  Future<void> setup() async {
    inputs.clear();
    subs.clear();
    for (int i = 0; i < BenchmarkConfig.fanInInputs; i++) {
      inputs.add(1.obs);
    }

    void update() {
      int val = 0;
      for (final i in inputs) {
        val += i.value;
      }
      sum.value = val;
      observed.record(val);
    }

    for (final i in inputs) {
      subs.add(i.listen((_) => update()));
    }
    sum.value = BenchmarkConfig.fanInInputs;
    expectedOutput = BenchmarkConfig.fanInInputs;
  }

  @override
  Future<void> verify() async {
    if (observed.count != expectedOutput - BenchmarkConfig.fanInInputs) {
      throw StateError('Incomplete fan-in consumer delivery');
    }
    if (sum.value != expectedOutput) {
      throw StateError(
        'GetX fan-in mismatch: expected $expectedOutput, got ${sum.value}',
      );
    }
  }

  @override
  Future<void> teardown() async {
    for (final s in subs) {
      await s.cancel();
    }
    for (final input in inputs) {
      input.close();
    }
    sum.close();
  }
}

// --- Riverpod ---
class RiverpodFanInBenchmark extends BenchmarkImplementation {
  late ProviderContainer container;
  final observed = BenchmarkObserver<int>();
  final List<CounterProvider> inputProviders = [];
  late Provider<int> outputProvider;
  int expectedOutput = BenchmarkConfig.fanInInputs;

  @override
  Future<void> setup() async {
    container = ProviderContainer();
    inputProviders.clear();
    for (int i = 0; i < BenchmarkConfig.fanInInputs; i++) {
      inputProviders.add(counterProvider(1));
    }

    outputProvider = Provider((ref) {
      int sum = 0;
      for (final p in inputProviders) {
        sum += ref.watch(p);
      }
      return sum;
    });

    // Keep alive
    container.listen(outputProvider, (_, value) => observed.record(value));
    expectedOutput = BenchmarkConfig.fanInInputs;
  }

  @override
  Future<void> run() async {
    for (var i = 0; i < BenchmarkConfig.fanInUpdates; i++) {
      final notifier = container.read(inputProviders[0].notifier);
      notifier.increment();
      expectedOutput++;
      await observed.waitFor(expectedOutput);
    }
  }

  @override
  Future<void> verify() async {
    if (observed.count != expectedOutput - BenchmarkConfig.fanInInputs) {
      throw StateError('Incomplete fan-in consumer delivery');
    }
    final output = observed.value;
    if (output != expectedOutput) {
      throw StateError(
        'Riverpod fan-in mismatch: expected $expectedOutput, got $output',
      );
    }
  }

  @override
  Future<void> teardown() async {
    container.dispose();
  }
}

// --- BLoC ---
class BlocFanInBenchmark extends BenchmarkImplementation {
  final List<CounterCubit> inputs = [];
  final List<StreamSubscription<int>> subs = [];
  late CounterCubit output;
  int expectedOutput = BenchmarkConfig.fanInInputs;
  final observed = BenchmarkObserver<int>();

  @override
  Future<void> setup() async {
    inputs.clear();
    subs.clear();
    for (int i = 0; i < BenchmarkConfig.fanInInputs; i++) {
      inputs.add(CounterCubit(1));
    }
    output = CounterCubit(BenchmarkConfig.fanInInputs);

    void update(int _) {
      int sum = 0;
      for (final input in inputs) {
        sum += input.state;
      }
      output.update(sum);
    }

    for (final input in inputs) {
      subs.add(input.stream.listen(update));
    }
    subs.add(output.stream.listen(observed.record));
    expectedOutput = BenchmarkConfig.fanInInputs;
  }

  @override
  Future<void> run() async {
    for (var i = 0; i < BenchmarkConfig.fanInUpdates; i++) {
      inputs[0].increment();
      expectedOutput++;
      await observed.waitFor(expectedOutput);
    }
  }

  @override
  Future<void> verify() async {
    if (observed.count != expectedOutput - BenchmarkConfig.fanInInputs) {
      throw StateError('Incomplete fan-in consumer delivery');
    }
    if (observed.value != expectedOutput) {
      throw StateError(
        'BLoC fan-in mismatch: expected $expectedOutput, got ${observed.value}',
      );
    }
  }

  @override
  Future<void> teardown() async {
    for (final s in subs) {
      await s.cancel();
    }
    for (final i in inputs) {
      await i.close();
    }
    await output.close();
  }
}
