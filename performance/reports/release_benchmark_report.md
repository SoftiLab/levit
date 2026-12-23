# Native AOT Benchmark Results
Generated: 2026-12-23T12:04:04.890507Z

> Measured using the [release benchmark](../benchmarks/tool/targets/release_performance.dart) in native `release` AOT mode across 3 rounds per diagnostic state (separate processes). See [`performance/benchmarks/README.md`](../benchmarks/README.md#native-release-comparison) for methodology details.

## Environment
| Key | Value |
|---|---|
| Build Mode | `release` (native macOS AOT) |
| Dart Runtime | `3.12.2 (stable) (Tue Jun 9 01:11:39 2026 -0700) on "macos_arm64"` |
| Operating System | `Version 27.3 (Build 26C62)` |
| CPU Threads | `8` |
| Display Refresh Rate (Hz) | `120.0` |
| Activity Guard (`LEVIT_PERFORMANCE_RUN=1`) | `true` |

## Workload Summary (Diagnostics Off vs. On)
| Workload | Diagnostics | Median (µs) | p95 (µs) | Mean (µs) | Min–Max (µs) | Body Median (µs) | Samples | Peak RSS (MB) |
|---|---|---:|---:|---:|---|---:|---:|---:|
| `notify_10000` | off | 171 | 261 | 182.9 | 164–344 | 161 | 90 | 127.2 |
| `notify_10000` | on | 43872 | 47981 | 44153.2 | 41638–50009 | 43783 | 90 | 155.2 |
| `fanout_128_x_100` | off | 741 | 819 | 749.6 | 717–869 | 730 | 90 | 127.2 |
| `fanout_128_x_100` | on | 56426 | 59247 | 56878.4 | 53498–81075 | 56379 | 90 | 152.4 |
| `scope_lifetime_100` | off | 335 | 469 | 360.7 | 311–596 | 321 | 90 | 127.1 |
| `scope_lifetime_100` | on | 4385 | 6624 | 4751.0 | 3913–6840 | 4357 | 90 | 148.4 |
| `tasks_100` | off | 198 | 339 | 219.4 | 181–471 | 186 | 90 | 127.1 |
| `tasks_100` | on | 198 | 308 | 209.1 | 188–400 | 192 | 90 | 147.8 |
| `list_1000_frame` | off | 8320 | 8688 | 8327.0 | 5676–11349 | 8264 | 180 | 124.0 |
| `list_1000_frame` | on | 8322 | 8896 | 8323.6 | 7120–9697 | 8282 | 180 | 142.9 |

## Mounted 1,000-Row List Frame Timings (`list_1000_frame`)
| Diagnostics | Build p50 (µs) | Build p95 (µs) | Raster p50 (µs) | Raster p95 (µs) | Frames |
|---|---:|---:|---:|---:|---:|
| off | 1515 | 2056 | 428 | 515 | 180 |
| on | 1506 | 2456 | 420 | 753 | 180 |
