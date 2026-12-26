import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:get/get.dart';
import 'package:levit_flutter/levit_flutter.dart';
import 'package:material_ui/material_ui.dart';

import '../../harness/benchmark.dart';
import 'rendered_value.dart';

/// Benchmark for one state-driven progress-bar rebuild per iteration.
class AnimatedStateBenchmark extends Benchmark {
  @override
  String get name => 'Progress Bar State Update (UI)';

  @override
  String get description =>
      'State update triggering widget rebuild. No fixed animation rate is claimed.';

  @override
  bool get isUI => true;

  @override
  BenchmarkImplementation createImplementation(Framework framework) =>
      switch (framework) {
        Framework.levit => LevitAnimatedBenchmark(),
        Framework.vanilla => VanillaAnimatedBenchmark(),
        Framework.getx => GetXAnimatedBenchmark(),
        Framework.bloc => BlocAnimatedBenchmark(),
        Framework.riverpod => RiverpodAnimatedBenchmark(),
      };
}

abstract class _ProgressBar extends RenderedValueWork<double> {
  @override
  double get expected => (updates % 120) / 120;

  @override
  Widget buildValue(double value) => Container(
    width: 200,
    height: 20,
    decoration: BoxDecoration(border: Border.all(color: Colors.blue)),
    child: FractionallySizedBox(
      widthFactor: value,
      alignment: Alignment.centerLeft,
      child: Container(color: Colors.blue),
    ),
  );

  @override
  Future<void> setup() async {}
}

class LevitAnimatedBenchmark extends _ProgressBar {
  final progress = LxVar(0.0);

  @override
  void publish(double value) => progress.value = value;

  @override
  Widget build(BuildContext context) => LWatch.value(progress, render);

  @override
  Future<void> teardown() async => progress.dispose();
}

class VanillaAnimatedBenchmark extends _ProgressBar {
  final progress = ValueNotifier(0.0);

  @override
  void publish(double value) => progress.value = value;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: progress,
    builder: (context, value, _) => render(value),
  );

  @override
  Future<void> teardown() async => progress.dispose();
}

class GetXAnimatedBenchmark extends _ProgressBar {
  final progress = 0.0.obs;

  @override
  void publish(double value) => progress.value = value;

  @override
  Widget build(BuildContext context) => Obx(() => render(progress.value));

  @override
  Future<void> teardown() async => progress.close();
}

class _ProgressNotifier extends Notifier<double> {
  @override
  double build() => 0;

  void update(double value) => state = value;
}

class RiverpodAnimatedBenchmark extends _ProgressBar {
  final container = ProviderContainer();
  final provider = NotifierProvider<_ProgressNotifier, double>(
    _ProgressNotifier.new,
  );

  @override
  void publish(double value) => container.read(provider.notifier).update(value);

  @override
  Widget build(BuildContext context) => UncontrolledProviderScope(
    container: container,
    child: Consumer(builder: (context, ref, _) => render(ref.watch(provider))),
  );

  @override
  Future<void> teardown() async => container.dispose();
}

class _ProgressCubit extends Cubit<double> {
  _ProgressCubit() : super(0);

  void update(double value) => emit(value);
}

class BlocAnimatedBenchmark extends _ProgressBar {
  final cubit = _ProgressCubit();

  @override
  void publish(double value) => cubit.update(value);

  @override
  Widget build(BuildContext context) => BlocProvider.value(
    value: cubit,
    child: BlocBuilder<_ProgressCubit, double>(
      builder: (context, value) => render(value),
    ),
  );

  @override
  Future<void> teardown() async => cubit.close();
}
