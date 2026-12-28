import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:get/get.dart';
import 'package:levit_flutter/levit_flutter.dart';

import '../../harness/benchmark.dart';
import '../counter_state.dart';
import 'rendered_value.dart';

class DeepTreeBenchmark extends Benchmark {
  @override
  String get name => 'Nested Leaf Rebuild (UI)';

  @override
  String get description =>
      'Rebuilds one observed leaf below 100 static containers; ancestors do not observe the value.';

  @override
  bool get isUI => true;

  @override
  BenchmarkImplementation createImplementation(Framework framework) =>
      switch (framework) {
        Framework.levit => LevitDeepTree(),
        Framework.vanilla => VanillaDeepTree(),
        Framework.getx => GetXDeepTree(),
        Framework.bloc => BlocDeepTree(),
        Framework.riverpod => RiverpodDeepTree(),
      };
}

abstract class _DeepTree extends RenderedValueWork<int> {
  @override
  int get expected => updates;

  @override
  Widget buildValue(int value) => Text('Value: $value');

  @override
  Future<void> setup() async {}
}

// Helper to build deep tree
Widget buildDeepTree(int depth, Widget leaf) {
  if (depth <= 0) return leaf;
  return Container(
    padding: EdgeInsets.zero,
    child: buildDeepTree(depth - 1, leaf),
  );
}

class LevitDeepTree extends _DeepTree {
  final counter = LxVar(0);

  @override
  void publish(int value) => counter.value = value;

  @override
  Widget build(BuildContext context) =>
      buildDeepTree(100, LWatch(() => render(counter.value)));

  @override
  Future<void> teardown() async => counter.dispose();
}

class VanillaDeepTree extends _DeepTree {
  final counter = ValueNotifier(0);

  @override
  void publish(int value) => counter.value = value;

  @override
  Widget build(BuildContext context) => buildDeepTree(
    100,
    ValueListenableBuilder(
      valueListenable: counter,
      builder: (context, value, _) => render(value),
    ),
  );

  @override
  Future<void> teardown() async => counter.dispose();
}

class GetXDeepTree extends _DeepTree {
  final counter = 0.obs;

  @override
  void publish(int value) => counter.value = value;

  @override
  Widget build(BuildContext context) =>
      buildDeepTree(100, Obx(() => render(counter.value)));

  @override
  Future<void> teardown() async => counter.close();
}

class BlocDeepTree extends _DeepTree {
  final cubit = CounterCubit();

  @override
  void publish(int value) => cubit.update(value);

  @override
  Widget build(BuildContext context) => BlocProvider.value(
    value: cubit,
    child: buildDeepTree(
      100,
      BlocBuilder<CounterCubit, int>(
        builder: (context, value) => render(value),
      ),
    ),
  );

  @override
  Future<void> teardown() async => cubit.close();
}

class RiverpodDeepTree extends _DeepTree {
  final container = ProviderContainer();
  final provider = counterProvider();

  @override
  void publish(int value) => container.read(provider.notifier).update(value);

  @override
  Widget build(BuildContext context) => UncontrolledProviderScope(
    container: container,
    child: buildDeepTree(
      100,
      Consumer(builder: (context, ref, _) => render(ref.watch(provider))),
    ),
  );

  @override
  Future<void> teardown() async => container.dispose();
}
