# Levit Stress Tests

High-volume stability and load-behavior suite exercising Levit's reactive graph,
scoped dependency injection, and Flutter widget lifecycle under sustained churn
alongside plain Dart/Flutter baselines.

## Scenarios Covered

- **Levit Reactive (`levit_reactive`):** Rapid `LxVar` updates (1M writes),
  50k-listener fan-out/churn, deep `LxComputed` chains (5k nodes), diamond
  glitch-freedom graphs, 5k-source fan-in, bulk `LxList`/`LxMap` mutations,
  high-throughput `LxStream`/`LxFuture`/`LxAsyncComputed` races, `LxWorker`
  floods, and 100-middleware pipelines.
- **Levit DI (`levit_scope`):** 1,000-layer scope nesting and shadowing,
  bulk `put`/`find` (500k services), lazy instantiation bursts, factory churn,
  concurrent async resolutions, and 10k disposable cleanups.
- **Levit Flutter (`levit_flutter_core`):** 5k-source `LWatch` fan-in,
  60 fps rebuild simulation, 500-layer `LScope` trees, `LStatusBuilder` floods,
  and 100 `LScopedView` mount/unmount lifecycle cycles.

## Running & Regenerating the Report

From the repository root (on an idle machine):

```bash
melos run stress --no-select
```

This runs the `flutter test` stress suite and writes the latest summary to
[`performance/reports/stress_test_report.md`](../reports/stress_test_report.md).

Because these tests execute under `flutter test` (debug/JIT mode), compare each
Levit scenario against its in-process **Baseline** row rather than reading
absolute timings in isolation. For native AOT release timings, see
[`performance/reports/release_benchmark_report.md`](../reports/release_benchmark_report.md),
[`performance/benchmarks/README.md`](../benchmarks/README.md), and
[Development tools and reports](../../docs/contributing/DEVELOPMENT_AND_TESTING.md#development-tools-and-reports).
