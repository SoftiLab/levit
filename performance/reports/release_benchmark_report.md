# Native AOT Benchmark Results
Generated: 2026-12-23T04:24:54.890939Z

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
| `notify_10000` | off | 174 | 309 | 190.6 | 166–429 | 163 | 90 | 112.1 |
| `notify_10000` | on | 51403 | 64443 | 52973.8 | 44048–81611 | 51346 | 90 | 143.9 |
| `fanout_128_x_100` | off | 757 | 851 | 770.6 | 725–911 | 740 | 90 | 111.5 |
| `fanout_128_x_100` | on | 65550 | 96682 | 69166.7 | 59336–112412 | 65494 | 90 | 115.3 |
| `scope_lifetime_100` | off | 338 | 459 | 361.0 | 317–489 | 323 | 90 | 103.7 |
| `scope_lifetime_100` | on | 5313 | 12168 | 6485.9 | 4137–28138 | 5271 | 90 | 117.4 |
| `tasks_100` | off | 201 | 390 | 238.2 | 193–750 | 187 | 90 | 103.3 |
| `tasks_100` | on | 205 | 315 | 223.4 | 199–604 | 199 | 90 | 114.7 |
| `list_1000_frame` | off | 8323 | 8547 | 8324.4 | 7543–9141 | 8276 | 180 | 102.0 |
| `list_1000_frame` | on | 8323 | 8708 | 8340.8 | 6515–11324 | 8274 | 180 | 108.9 |

## Mounted 1,000-Row List Frame Timings (`list_1000_frame`)
| Diagnostics | Build p50 (µs) | Build p95 (µs) | Raster p50 (µs) | Raster p95 (µs) | Frames |
|---|---:|---:|---:|---:|---:|
| off | 1588 | 1748 | 445 | 515 | 180 |
| on | 1603 | 2002 | 445 | 588 | 180 |
