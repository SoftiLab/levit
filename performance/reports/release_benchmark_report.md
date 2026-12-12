# Native AOT Benchmark Results
Generated: 2026-12-12T20:40:34.140281Z

> Measured using the [release benchmark](../benchmarks/tool/targets/release_performance.dart) in native `release` AOT mode across 3 rounds per diagnostic state (separate processes). See [`performance/benchmarks/README.md`](../benchmarks/README.md#native-release-comparison) for methodology details.

## Environment
| Key | Value |
|---|---|
| Build Mode | `release` (native macOS AOT) |
| Dart Runtime | `3.12.2 (stable) (Tue Jun 9 01:11:39 2026 -0700) on "macos_arm64"` |
| Operating System | `Version 27.2.1 (Build 26B131)` |
| CPU Threads | `8` |
| Display Refresh Rate (Hz) | `120.0` |
| Activity Guard (`LEVIT_PERFORMANCE_RUN=1`) | `true` |

## Workload Summary (Diagnostics Off vs. On)
| Workload | Diagnostics | Median (µs) | p95 (µs) | Mean (µs) | Min–Max (µs) | Body Median (µs) | Samples | Peak RSS (MB) |
|---|---|---:|---:|---:|---|---:|---:|---:|
| `notify_10000` | off | 161 | 215 | 169.6 | 153–283 | 151 | 90 | 122.8 |
| `notify_10000` | on | 45889 | 49652 | 46190.5 | 42253–66707 | 45834 | 90 | 140.6 |
| `fanout_128_x_100` | off | 1194 | 1352 | 1214.6 | 1127–1472 | 1166 | 90 | 121.4 |
| `fanout_128_x_100` | on | 58773 | 63262 | 59342.7 | 56523–71309 | 58717 | 90 | 136.0 |
| `scope_lifetime_100` | off | 276 | 414 | 305.6 | 260–498 | 263 | 90 | 121.3 |
| `scope_lifetime_100` | on | 4545 | 7184 | 4928.1 | 3893–10420 | 4499 | 90 | 134.6 |
| `tasks_100` | off | 167 | 314 | 186.8 | 159–409 | 156 | 90 | 121.3 |
| `tasks_100` | on | 160 | 258 | 169.5 | 153–343 | 155 | 90 | 133.6 |
| `list_1000_frame` | off | 8319 | 8574 | 8325.8 | 7333–9306 | 8274 | 180 | 120.5 |
| `list_1000_frame` | on | 8324 | 8560 | 8323.8 | 7305–8913 | 8279 | 180 | 127.6 |

## Mounted 1,000-Row List Frame Timings (`list_1000_frame`)
| Diagnostics | Build p50 (µs) | Build p95 (µs) | Raster p50 (µs) | Raster p95 (µs) | Frames |
|---|---:|---:|---:|---:|---:|
| off | 1511 | 1726 | 409 | 483 | 180 |
| on | 1546 | 1724 | 420 | 505 | 180 |
