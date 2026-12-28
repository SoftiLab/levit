import '../harness/benchmark.dart';
import 'logic/async_computed.dart';
import 'logic/batch_benchmark.dart';
import 'logic/complex_graph.dart';
import 'logic/computed_chain.dart';
import 'logic/fan_in.dart';
import 'logic/fan_out.dart';
import 'logic/fan_out_listeners.dart';
import 'logic/rapid_mutation.dart';
import 'logic/scoped_di.dart';
import 'ui/animated_state.dart';
import 'ui/deep_tree.dart';
import 'ui/dynamic_grid.dart';
import 'ui/large_list.dart';
import 'ui/selective_list.dart';

class BenchmarkCatalog {
  static final List<Benchmark> allBenchmarks = [
    // Logic Benchmarks
    RapidMutationBenchmark(),
    ComplexGraphBenchmark(),
    FanOutListenersBenchmark(),
    FanOutBenchmark(),
    FanInBenchmark(),
    AsyncComputedBenchmark(),
    BatchVsUnBatchedBenchmark(),
    ScopedDIBenchmark(),
    ComputedChainBenchmark(),

    // UI Benchmarks
    LargeListBenchmark(),
    SelectiveListBenchmark(),
    DeepTreeBenchmark(),
    DynamicGridBenchmark(),
    AnimatedStateBenchmark(),
  ];
}
