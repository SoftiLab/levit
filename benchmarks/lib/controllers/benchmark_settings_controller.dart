import 'package:levit_flutter/levit_flutter.dart';

import '../benchmark_discovery.dart';
import '../benchmark_engine.dart';

class BenchmarkChoices<T> {
  BenchmarkChoices(this.options, String name)
    : selected = LxSet.from(options, name: name);

  final List<T> options;
  final LxSet<T> selected;

  void toggle(T item) {
    if (!selected.remove(item)) selected.add(item);
  }

  void selectAll() => selected.addAll(options);
  void clear() => selected.clear();
}

class BenchmarkSettingsController extends LevitController {
  final frameworks = BenchmarkChoices(Framework.values, 'selectedFrameworks');
  final benchmarks = BenchmarkChoices(
    BenchmarkDiscovery.allBenchmarks,
    'selectedBenchmarks',
  );
  bool _openedSettings = false;

  bool takeInitialDrawerRequest() {
    if (_openedSettings) return false;
    _openedSettings = true;
    return true;
  }
}
