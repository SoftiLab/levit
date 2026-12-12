# Levit Framework Stress Test Report

> **Generated on:** 2026-12-12


## How to read these numbers

These tests check behavior under load. They run in `flutter test`, which uses a debug (JIT) build, so absolute times are several times slower than a release build. Use the [native release benchmark](release_benchmark_report.md) for release timings.

Rows that start with **Baseline** run the same scenario with plain Dart or Flutter (`List`, `Map`, `ValueNotifier`, `ValueListenableBuilder`, a `StatefulWidget`) in the same process. Compare each Levit row with its baseline rather than reading it in isolation. Widget rows include rebuilding `MaterialApp` on every cycle, in both the Levit and baseline rows.

| Environment | Value |
| --- | --- |
| Dart | `3.12.2` |
| Operating system | `Version 27.2.1 (Build 26B131)` |
| Build mode | debug (`flutter test`) |

## Performance Summary

All rows below are emitted by passing stress tests. The summary only records measured actions and omits diagnostic prints such as final status dumps.

### Levit Reactive (Core)

| Scenario | Description | Measured Action | Result |
| :--- | :--- | :--- | :--- |
| Collections LxList Bulk Assign - 5M items | Tests performance of assigning a large list. | Assigned 5M items to LxList | **1ms** |
| Collections LxList Mutation Burst - 500k random ops | Adds, removes the first item and replaces the first item in a 10k-item list. | LxList: performed 500000 mutations | **4507ms** |
| Collections LxList Mutation Burst - 500k random ops | Adds, removes the first item and replaces the first item in a 10k-item list. | Baseline plain List: performed 500000 mutations | **4324ms** |
| Collections LxMap Bulk Insert - 1M entries | Tests mass insertion into LxMap. | Inserted 1000000 entries | **484ms** |
| Collections LxMap Bulk Insert - 1M entries | Tests mass insertion into LxMap. | Baseline plain Map: inserted 1000000 entries | **478ms** |
| Collections LxMap Bulk Insert - 1M entries | Tests mass insertion into LxMap. | Cleared 1000000 entries | **65us** |
| Collections LxMap Update Flood - 100k key updates | Tests rapidly updating existing map values. | Updated 100000 keys | **20ms** |
| Collections Collection Computed Propagation | Tests computed that observes collection changes. | Added 10k items, computed sum=5000050000 | **11ms** |
| Async Types LxFuture Rapid Create - 1000 LxFuture instances | Tests rapidly creating LxFuture instances. | Created 1000 LxFuture instances | **27863us** |
| Async Types LxFuture Rapid Create - 1000 LxFuture instances | Tests rapidly creating LxFuture instances. | Resolved 1000 LxFuture instances | **7271us** |
| Async Types LxStream High Throughput - 10k events | Tests LxStream with a high-throughput stream. | Emitted and delivered 10000 events | **114ms** |
| Async Types LxStream Rapid Restart + Fan-out - 200 restarts | Tests rapid LxStream.restart calls with redundant restarts and fan-out listeners. | Restarted 200 times | **47ms** |
| Async Types LxAsyncComputed Rapid Invalidation - 500 invalidations | Tests LxAsyncComputed behavior under rapid invalidation. | Invalidated 500x and settled | **17ms** |
| Async Types Async Race - 50 concurrent LxAsyncComputed on same source | Tests many async computeds racing on the same source. | 50 async computeds, 50 resolved | **11ms** |
| Watchers (LxWorker) LxWorker Subscribe/Unsubscribe Churn - 10k cycles | Tests efficiency of creating and disposing LxWorker subscriptions. | Performed 10000 LxWorker create/dispose cycles | **449ms** |
| Watchers (LxWorker) LxWorker Callback Flood - 100k rapid updates | Tests LxWorker callback performance under flood conditions. | Flooded 100000 updates | **93ms** |
| Watchers (LxWorker) boolean value workers count alternating notifications | Tests boolean watchers under rapid toggling. | Toggled 10000 times | **18ms** |
| Middleware Middleware Pipeline Overhead - 100 middlewares, 10k updates | Measures overhead of a middleware pipeline. | Middleware Pipeline: Processed 10000 updates with 100 middlewares | **33ms** |
| Lx Core Bulk Update - 1M rapid updates to a single Lx | Measures throughput of rapid value updates on a single Lx<int>. | Performed 1000000 updates | **17ms** |
| Lx Core Listener Fan-Out - 50k listeners on a single Lx | Tests notification broadcast to 50,000 listeners. | Notified 50000 listeners | **6ms** |
| Lx Core Listener Add/Remove Churn - 50k add/remove cycles | Tests efficiency of listener management under churn. | Performed 100000 add/remove ops | **6ms** |
| LxComputed Deep Chain - 5000 LxComputed nodes | Tests propagation through a deeply chained dependency graph. | Created 5000 computed nodes | **13ms** |
| LxComputed Deep Chain - 5000 LxComputed nodes | Tests propagation through a deeply chained dependency graph. | Propagated change through 5000 nodes | **2ms** |
| LxComputed Diamond Graph - Glitch Freedom | Verifies that diamond-shaped dependencies do not cause glitches. | Diamond Graph Setup: Created 100 diamond layers | **1ms** |
| LxComputed Diamond Graph - Glitch Freedom | Verifies that diamond-shaped dependencies do not cause glitches. | Diamond Graph Update: Propagated change through 100 layers | **2ms** |
| LxComputed Fan-In - One LxComputed observing 5k sources | Tests computed that aggregates many sources. | Fan-In Setup: Initial computation with 5000 sources | **3ms** |
| LxComputed Fan-In - One LxComputed observing 5k sources | Tests computed that aggregates many sources. | Fan-In Single Update: Propagated single source change | **1ms** |

### Levit DI (Dependency Injection)

| Scenario | Description | Measured Action | Result |
| :--- | :--- | :--- | :--- |
| DI Registration Bulk Put/Find - 500k services | Tests mass registration and lookup performance. | Registered 500000 services | **1005ms** |
| DI Registration Bulk Put/Find - 500k services | Tests mass registration and lookup performance. | Resolved 500000 services | **198ms** |
| DI Registration Lazy Instantiation Burst - 50k lazy services | Tests lazy instantiation triggered all at once. | Instantiated 50000 lazy services | **79ms** |
| DI Registration Factory Create Churn - 100k factory instances | Tests factory pattern performance. | Created 100000 factory instances | **87ms** |
| DI Scoping Deep Nesting - 1000 nested scopes | Tests resolution through deeply nested scopes. | Created 1000 nested scopes | **15ms** |
| DI Scoping Deep Nesting - 1000 nested scopes | Tests resolution through deeply nested scopes. | Resolved root dependency through 1000 layers | **0ms** |
| DI Scoping Shadowing - Resolution at each level | Tests that shadowing works correctly at all levels. | Performed 1000 shadowed lookups at depth 100 | **2ms** |
| DI Lifecycle Disposable Cleanup - 10k services | Verifies onClose is called for all disposable services. | Disposed 10000 services | **79ms** |
| DI Lifecycle Concurrent Find - 10k concurrent futures | Tests concurrent resolution safety. | Resolved 10000 concurrent requests | **131ms** |
| DI Lifecycle Put/Delete Cycles - 100k iterations | Tests rapid put/delete lifecycle churn. | Performed 100000 put/delete cycles | **1761ms** |

### Levit Flutter (UI Binding)

| Scenario | Description | Measured Action | Result |
| :--- | :--- | :--- | :--- |
| LWatch Fan-In - LWatch observing 5000 sources | Tests LWatch with many dependencies. | LWatch Fan-In: 5000 sources, 40 single-source update rebuilds | **39ms** |
| LWatch Fan-In - LWatch observing 5000 sources | Tests LWatch with many dependencies. | Baseline ListenableBuilder Fan-In: 5000 sources, 40 single-source update rebuilds | **34ms** |
| LWatch Rapid Rebuild - 60fps simulation for 2 seconds | Simulates 60fps updates and measures rebuild performance. | Rapid Rebuild: 1200 frame updates | **491ms** |
| LWatch Rapid Rebuild - 60fps simulation for 2 seconds | Simulates 60fps updates and measures rebuild performance. | Baseline ValueListenableBuilder: 1200 frame updates | **492ms** |
| LWatch Subscribe Cleanup - 5000 mount/unmount cycles | Verifies LWatch cleans up subscriptions correctly. | LWatch Subscribe Cleanup: 5000 mount/unmount cycles | **1886ms** |
| LWatch Subscribe Cleanup - 5000 mount/unmount cycles | Verifies LWatch cleans up subscriptions correctly. | Baseline ValueListenableBuilder: 5000 mount/unmount cycles | **1873ms** |
| LStatusBuilder State Switch - 1000 status transitions | Tests LStatusBuilder state switching performance. | LStatusBuilder State Switch: 1000 transitions | **49ms** |
| LStatusBuilder Flood - 500 LStatusBuilder widgets | Tests many LStatusBuilder widgets in a single frame. | LStatusBuilder Flood: 500 widgets updated | **26ms** |
| LScope Deep Tree - 500 nested LScope widgets | Tests resolution through deeply nested LScope widgets. | Resolved deep scope through 500 layers | **0ms** |
| LScope Churn - 200 mount/unmount LScope cycles | Mounts an LScope that registers a controller, then unmounts it. | LScope Churn: 200 mount/unmount cycles | **426ms** |
| LScope Churn - 200 mount/unmount LScope cycles | Mounts an LScope that registers a controller, then unmounts it. | Baseline StatefulWidget owning a ChangeNotifier: 200 mount/unmount cycles | **337ms** |
| LView Lifecycle - 100 mount/unmount cycles | Mounts a screen-owned controller with LScopedView.put, then unmounts it. | LScopedView Lifecycle: 100 mount/unmount cycles | **198ms** |
| LView Lifecycle - 100 mount/unmount cycles | Mounts a screen-owned controller with LScopedView.put, then unmounts it. | Baseline StatefulWidget owning a ChangeNotifier: 100 mount/unmount cycles | **128ms** |
| LView Controller Access - 10k access calls | Measures controller access performance from LView. | Controller Access: 10k Levit.find calls | **5ms** |

## Raw Execution Logs
<details>
<summary>Click to view full logs</summary>

```text
[lib/levit_reactive/collection_stress_test.dart] [Stress Test: Collections LxList Bulk Assign - 5M items] Assigned 5M items to LxList in 1ms
[lib/levit_reactive/collection_stress_test.dart] [Stress Test: Collections LxList Mutation Burst - 500k random ops] LxList: performed 500000 mutations in 4507ms
[lib/levit_reactive/collection_stress_test.dart] [Stress Test: Collections LxList Mutation Burst - 500k random ops] Baseline plain List: performed 500000 mutations in 4324ms
[lib/levit_reactive/collection_stress_test.dart] [Stress Test: Collections LxMap Bulk Insert - 1M entries] Inserted 1000000 entries in 484ms
[lib/levit_reactive/collection_stress_test.dart] [Stress Test: Collections LxMap Bulk Insert - 1M entries] Baseline plain Map: inserted 1000000 entries in 478ms
[lib/levit_reactive/collection_stress_test.dart] [Stress Test: Collections LxMap Bulk Insert - 1M entries] Cleared 1000000 entries in 65us
[lib/levit_reactive/collection_stress_test.dart] [Stress Test: Collections LxMap Update Flood - 100k key updates] Updated 100000 keys in 20ms (100000 notifications)
[lib/levit_reactive/collection_stress_test.dart] [Stress Test: Collections Collection Computed Propagation] Added 10k items, computed sum=5000050000 in 11ms
[lib/levit_reactive/async_stress_test.dart] [Stress Test: Async Types LxFuture Rapid Create - 1000 LxFuture instances] Created 1000 LxFuture instances in 27863us
[lib/levit_reactive/async_stress_test.dart] [Stress Test: Async Types LxFuture Rapid Create - 1000 LxFuture instances] Resolved 1000 LxFuture instances in 7271us
[lib/levit_reactive/async_stress_test.dart] [Stress Test: Async Types LxStream High Throughput - 10k events] Emitted and delivered 10000 events in 114ms, received 10000 notifications
[lib/levit_reactive/async_stress_test.dart] [Stress Test: Async Types LxStream Rapid Restart + Fan-out - 200 restarts] Restarted 200 times in 47ms, per-listener counts: [10, 10, 10, 10]
[lib/levit_reactive/async_stress_test.dart] [Stress Test: Async Types LxAsyncComputed Rapid Invalidation - 500 invalidations] Invalidated 500x and settled in 17ms, compute called 1 times
[lib/levit_reactive/async_stress_test.dart] [Stress Test: Async Types Async Race - 50 concurrent LxAsyncComputed on same source] 50 async computeds, 50 resolved in 11ms
[lib/levit_reactive/watcher_stress_test.dart] [Stress Test: Watchers (LxWorker) LxWorker Subscribe/Unsubscribe Churn - 10k cycles] Performed 10000 LxWorker create/dispose cycles in 449ms (22 ops/ms)
[lib/levit_reactive/watcher_stress_test.dart] [Stress Test: Watchers (LxWorker) LxWorker Callback Flood - 100k rapid updates] Flooded 100000 updates in 93ms
[lib/levit_reactive/watcher_stress_test.dart] [Stress Test: Watchers (LxWorker) boolean value workers count alternating notifications] Toggled 10000 times in 18ms
[lib/levit_reactive/middleware_stress_test.dart] [Stress Test: Middleware Middleware Pipeline Overhead - 100 middlewares, 10k updates] Middleware Pipeline: Processed 10000 updates with 100 middlewares in 33ms
[lib/levit_reactive/lx_core_stress_test.dart] [Stress Test: Lx Core Bulk Update - 1M rapid updates to a single Lx] Performed 1000000 updates in 17ms (58824 ops/ms)
[lib/levit_reactive/lx_core_stress_test.dart] [Stress Test: Lx Core Listener Fan-Out - 50k listeners on a single Lx] Notified 50000 listeners in 6ms
[lib/levit_reactive/lx_core_stress_test.dart] [Stress Test: Lx Core Listener Add/Remove Churn - 50k add/remove cycles] Performed 100000 add/remove ops in 6ms (16667 ops/ms)
[lib/levit_reactive/computed_stress_test.dart] [Stress Test: LxComputed Deep Chain - 5000 LxComputed nodes] Created 5000 computed nodes in 13ms
[lib/levit_reactive/computed_stress_test.dart] [Stress Test: LxComputed Deep Chain - 5000 LxComputed nodes] Propagated change through 5000 nodes in 2ms
[lib/levit_reactive/computed_stress_test.dart] [Stress Test: LxComputed Diamond Graph - Glitch Freedom] Diamond Graph Setup: Created 100 diamond layers in 1ms
[lib/levit_reactive/computed_stress_test.dart] [Stress Test: LxComputed Diamond Graph - Glitch Freedom] Diamond Graph Update: Propagated change through 100 layers in 2ms
[lib/levit_reactive/computed_stress_test.dart] [Stress Test: LxComputed Fan-In - One LxComputed observing 5k sources] Fan-In Setup: Initial computation with 5000 sources in 3ms
[lib/levit_reactive/computed_stress_test.dart] [Stress Test: LxComputed Fan-In - One LxComputed observing 5k sources] Fan-In Single Update: Propagated single source change in 1ms
[lib/levit_scope/registration_stress_test.dart] [Stress Test: DI Registration Bulk Put/Find - 500k services] Registered 500000 services in 1005ms
[lib/levit_scope/registration_stress_test.dart] [Stress Test: DI Registration Bulk Put/Find - 500k services] Resolved 500000 services in 198ms
[lib/levit_scope/registration_stress_test.dart] [Stress Test: DI Registration Lazy Instantiation Burst - 50k lazy services] Instantiated 50000 lazy services in 79ms
[lib/levit_scope/registration_stress_test.dart] [Stress Test: DI Registration Factory Create Churn - 100k factory instances] Created 100000 factory instances in 87ms (1149 ops/ms)
[lib/levit_scope/scope_stress_test.dart] [Stress Test: DI Scoping Deep Nesting - 1000 nested scopes] Created 1000 nested scopes in 15ms
[lib/levit_scope/scope_stress_test.dart] [Stress Test: DI Scoping Deep Nesting - 1000 nested scopes] Resolved root dependency through 1000 layers in 0ms
[lib/levit_scope/scope_stress_test.dart] [Stress Test: DI Scoping Shadowing - Resolution at each level] Performed 1000 shadowed lookups at depth 100 in 2ms
[lib/levit_scope/lifecycle_stress_test.dart] [Stress Test: DI Lifecycle Disposable Cleanup - 10k services] Disposed 10000 services in 79ms (onClose count: 10000)
[lib/levit_scope/lifecycle_stress_test.dart] [Stress Test: DI Lifecycle Concurrent Find - 10k concurrent futures] Resolved 10000 concurrent requests in 131ms
[lib/levit_scope/lifecycle_stress_test.dart] [Stress Test: DI Lifecycle Put/Delete Cycles - 100k iterations] Performed 100000 put/delete cycles in 1761ms
[lib/levit_flutter/lwatch_stress_test.dart] [Stress Test: LWatch Fan-In - LWatch observing 5000 sources] LWatch Fan-In: 5000 sources, 40 single-source update rebuilds in 39ms
[lib/levit_flutter/lwatch_stress_test.dart] [Stress Test: LWatch Fan-In - LWatch observing 5000 sources] Baseline ListenableBuilder Fan-In: 5000 sources, 40 single-source update rebuilds in 34ms
[lib/levit_flutter/lwatch_stress_test.dart] [Stress Test: LWatch Rapid Rebuild - 60fps simulation for 2 seconds] Rapid Rebuild: 1200 frame updates in 491ms
[lib/levit_flutter/lwatch_stress_test.dart] [Stress Test: LWatch Rapid Rebuild - 60fps simulation for 2 seconds] Baseline ValueListenableBuilder: 1200 frame updates in 492ms
[lib/levit_flutter/lwatch_stress_test.dart] [Stress Test: LWatch Subscribe Cleanup - 5000 mount/unmount cycles] LWatch Subscribe Cleanup: 5000 mount/unmount cycles in 1886ms
[lib/levit_flutter/lwatch_stress_test.dart] [Stress Test: LWatch Subscribe Cleanup - 5000 mount/unmount cycles] Baseline ValueListenableBuilder: 5000 mount/unmount cycles in 1873ms
[lib/levit_flutter/status_builder_stress_test.dart] [Stress Test: LStatusBuilder State Switch - 1000 status transitions] LStatusBuilder State Switch: 1000 transitions in 49ms
[lib/levit_flutter/status_builder_stress_test.dart] [Stress Test: LStatusBuilder Flood - 500 LStatusBuilder widgets] LStatusBuilder Flood: 500 widgets updated in 26ms
[lib/levit_flutter/lscope_stress_test.dart] [Stress Test: LScope Deep Tree - 500 nested LScope widgets] Resolved deep scope through 500 layers in 0ms
[lib/levit_flutter/lscope_stress_test.dart] [Stress Test: LScope Churn - 200 mount/unmount LScope cycles] LScope Churn: 200 mount/unmount cycles in 426ms
[lib/levit_flutter/lscope_stress_test.dart] [Stress Test: LScope Churn - 200 mount/unmount LScope cycles] Baseline StatefulWidget owning a ChangeNotifier: 200 mount/unmount cycles in 337ms
[lib/levit_flutter/lview_stress_test.dart] [Stress Test: LView Lifecycle - 100 mount/unmount cycles] LScopedView Lifecycle: 100 mount/unmount cycles in 198ms
[lib/levit_flutter/lview_stress_test.dart] [Stress Test: LView Lifecycle - 100 mount/unmount cycles] Baseline StatefulWidget owning a ChangeNotifier: 100 mount/unmount cycles in 128ms
[lib/levit_flutter/lview_stress_test.dart] [Stress Test: LView Controller Access - 10k access calls] Controller Access: 10k Levit.find calls in 5ms
```
</details>
