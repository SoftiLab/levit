import 'package:flutter/material.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:get/get.dart';
import 'package:levit_flutter/levit_flutter.dart';

import '../../harness/benchmark.dart';

class DeepTreeBenchmark extends Benchmark {
  @override
  String get name => 'Nested Leaf Rebuild (UI)';

  @override
  String get description =>
      'Rebuilds one observed leaf below 100 static containers; ancestors do not observe the value.';

  @override
  bool get isUI => true;

  @override
  BenchmarkImplementation createImplementation(Framework framework) {
    switch (framework) {
      case Framework.levit:
        return LevitDeepTree();
      case Framework.vanilla:
        return VanillaDeepTree();
      case Framework.getx:
        return GetXDeepTree();
      case Framework.bloc:
        return BlocDeepTree();
      case Framework.riverpod:
        return RiverpodDeepTree();
    }
  }
}

// Helper to build deep tree
Widget buildDeepTree(int depth, Widget leaf) {
  if (depth <= 0) return leaf;
  return Container(
    padding: EdgeInsets.zero,
    child: buildDeepTree(depth - 1, leaf),
  );
}

// --- Levit ---
class LevitDeepTree extends BenchmarkImplementation {
  late LxVar<int> counter;
  int expectedValue = 0;

  @override
  Future<void> setup() async {
    counter = LxVar(0);
    expectedValue = 0;
  }

  @override
  Future<void> run() async {
    counter.value++;
    expectedValue++;
  }

  @override
  Future<void> verify() async {
    if (counter.value != expectedValue) {
      throw StateError(
        'Levit deep tree mismatch: expected $expectedValue, got ${counter.value}',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return buildDeepTree(
      100,
      LWatch(() {
        // Access value to subscribe
        return Text('Value: ${counter.value}');
      }),
    );
  }

  @override
  Future<void> teardown() async {
    await counter.close();
  }
}

// --- Vanilla ---
class VanillaDeepTree extends BenchmarkImplementation {
  late ValueNotifier<int> counter;
  int expectedValue = 0;

  @override
  Future<void> setup() async {
    counter = ValueNotifier(0);
    expectedValue = 0;
  }

  @override
  Future<void> run() async {
    counter.value++;
    expectedValue++;
  }

  @override
  Future<void> verify() async {
    if (counter.value != expectedValue) {
      throw StateError(
        'Vanilla deep tree mismatch: expected $expectedValue, got ${counter.value}',
      );
    }
  }

  @override
  Future<void> teardown() async {
    counter.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return buildDeepTree(
      100,
      ValueListenableBuilder<int>(
        valueListenable: counter,
        builder: (context, value, _) {
          return Text('Value: $value');
        },
      ),
    );
  }
}

// --- GetX ---
class GetXDeepTree extends BenchmarkImplementation {
  late RxInt counter;
  int expectedValue = 0;

  @override
  Future<void> setup() async {
    counter = 0.obs;
    expectedValue = 0;
  }

  @override
  Future<void> run() async {
    counter.value++;
    expectedValue++;
  }

  @override
  Future<void> verify() async {
    if (counter.value != expectedValue) {
      throw StateError(
        'GetX deep tree mismatch: expected $expectedValue, got ${counter.value}',
      );
    }
  }

  @override
  Future<void> teardown() async {
    counter.close();
  }

  @override
  Widget build(BuildContext context) {
    return buildDeepTree(
      100,
      Obx(() {
        return Text('Value: ${counter.value}');
      }),
    );
  }
}

// --- BLoC ---
class DeepCounterCubit extends Cubit<int> {
  DeepCounterCubit() : super(0);
  void increment() => emit(state + 1);
}

class BlocDeepTree extends BenchmarkImplementation {
  late DeepCounterCubit cubit;
  int expectedValue = 0;

  @override
  Future<void> setup() async {
    cubit = DeepCounterCubit();
    expectedValue = 0;
  }

  @override
  Future<void> run() async {
    cubit.increment();
    expectedValue++;
  }

  @override
  Future<void> verify() async {
    if (cubit.state != expectedValue) {
      throw StateError(
        'BLoC deep tree mismatch: expected $expectedValue, got ${cubit.state}',
      );
    }
  }

  @override
  Future<void> teardown() async {
    await cubit.close();
  }

  @override
  Widget build(BuildContext context) {
    return BlocProvider.value(
      value: cubit,
      child: buildDeepTree(
        100,
        BlocBuilder<DeepCounterCubit, int>(
          builder: (context, state) {
            return Text('Value: $state');
          },
        ),
      ),
    );
  }
}

// --- Riverpod ---
final deepProvider = StateProvider<int>((ref) => 0);

class RiverpodDeepTree extends BenchmarkImplementation {
  late ProviderContainer container;
  int expectedValue = 0;

  @override
  Future<void> setup() async {
    container = ProviderContainer();
    expectedValue = 0;
  }

  @override
  Future<void> run() async {
    container.read(deepProvider.notifier).state++;
    expectedValue++;
  }

  @override
  Future<void> verify() async {
    final value = container.read(deepProvider);
    if (value != expectedValue) {
      throw StateError(
        'Riverpod deep tree mismatch: expected $expectedValue, got $value',
      );
    }
  }

  @override
  Future<void> teardown() async {
    container.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return UncontrolledProviderScope(
      container: container,
      child: buildDeepTree(
        100,
        Consumer(
          builder: (context, ref, _) {
            final val = ref.watch(deepProvider);
            return Text('Value: $val');
          },
        ),
      ),
    );
  }
}
