import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:get/get.dart';
import 'package:levit_flutter/levit_flutter.dart';

import '../../harness/benchmark.dart';
import '../counter_state.dart';

/// The counterpart of `LargeListBenchmark`, whose single version number makes
/// every update rebuild all visible rows.
class SelectiveListBenchmark extends Benchmark {
  @override
  String get name => 'Virtualized List: Selective Row Rebuild (UI)';

  @override
  String get description =>
      'A 1,000-item virtualized list where each row observes its own item. Each update changes one visible item and fails unless exactly that row rebuilds.';

  @override
  bool get isUI => true;

  @override
  String get comparisonNote =>
      'Every framework keeps one state holder per item. Selecting a row from one shared list state is not measured.';

  @override
  BenchmarkImplementation createImplementation(Framework framework) =>
      switch (framework) {
        Framework.levit => LevitSelectiveList(),
        Framework.vanilla => VanillaSelectiveList(),
        Framework.getx => GetXSelectiveList(),
        Framework.bloc => BlocSelectiveList(),
        Framework.riverpod => RiverpodSelectiveList(),
      };
}

abstract class _SelectiveList extends BenchmarkImplementation {
  static const count = 1000;

  /// Updates cycle through this many leading rows, which fit on every display.
  static const updatedRows = 8;

  int updates = 0;
  int _rebuildsBefore = 0;

  /// The value that each mounted row last showed.
  final rendered = <int, int>{};

  @override
  int rebuilds = 0;

  int get updatedRow => updates % updatedRows;

  void updateItem(int index, int value);

  /// Observes item [index] and builds [row] with its value.
  Widget buildRow(int index);

  Widget row(int index, int value) {
    rebuilds++;
    rendered[index] = value;
    return Text('Item $index: $value');
  }

  @override
  Future<void> setup() async {}

  @override
  Future<void> run() async {
    _rebuildsBefore = rebuilds;
    updates++;
    updateItem(updatedRow, updates);
  }

  @override
  Future<void> verify() async {
    final rebuilt = rebuilds - _rebuildsBefore;
    if (rebuilt != 1 || rendered[updatedRow] != updates) {
      throw StateError(
        'Expected only row $updatedRow to rebuild with $updates, but $rebuilt '
        'rows rebuilt and it shows ${rendered[updatedRow]}',
      );
    }
  }

  @override
  Widget build(BuildContext context) => ListView.builder(
    itemExtent: 24,
    itemCount: count,
    itemBuilder: (context, index) => buildRow(index),
  );
}

class LevitSelectiveList extends _SelectiveList {
  final items = List.generate(_SelectiveList.count, (_) => LxVar(0));

  @override
  void updateItem(int index, int value) => items[index].value = value;

  @override
  Widget buildRow(int index) =>
      LWatch.value(items[index], (value) => row(index, value));

  @override
  Future<void> teardown() async {
    for (final item in items) {
      await item.dispose();
    }
  }
}

class VanillaSelectiveList extends _SelectiveList {
  final items = List.generate(_SelectiveList.count, (_) => ValueNotifier(0));

  @override
  void updateItem(int index, int value) => items[index].value = value;

  @override
  Widget buildRow(int index) => ValueListenableBuilder(
    valueListenable: items[index],
    builder: (context, value, _) => row(index, value),
  );

  @override
  Future<void> teardown() async {
    for (final item in items) {
      item.dispose();
    }
  }
}

class GetXSelectiveList extends _SelectiveList {
  final items = List.generate(_SelectiveList.count, (_) => 0.obs);

  @override
  void updateItem(int index, int value) => items[index].value = value;

  @override
  Widget buildRow(int index) => Obx(() => row(index, items[index].value));

  @override
  Future<void> teardown() async {
    for (final item in items) {
      item.close();
    }
  }
}

class BlocSelectiveList extends _SelectiveList {
  final items = List.generate(_SelectiveList.count, (_) => CounterCubit());

  @override
  void updateItem(int index, int value) => items[index].update(value);

  @override
  Widget buildRow(int index) => BlocBuilder<CounterCubit, int>(
    bloc: items[index],
    builder: (context, value) => row(index, value),
  );

  @override
  Future<void> teardown() async {
    for (final item in items) {
      await item.close();
    }
  }
}

class RiverpodSelectiveList extends _SelectiveList {
  final container = ProviderContainer();
  final items = List.generate(_SelectiveList.count, (_) => counterProvider());

  @override
  void updateItem(int index, int value) =>
      container.read(items[index].notifier).update(value);

  @override
  Widget buildRow(int index) => Consumer(
    builder: (context, ref, _) => row(index, ref.watch(items[index])),
  );

  @override
  Widget build(BuildContext context) => UncontrolledProviderScope(
    container: container,
    child: super.build(context),
  );

  @override
  Future<void> teardown() async => container.dispose();
}
