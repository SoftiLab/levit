# Benchmark Results
Date: 2026-12-23 07:22:40.471578

## Environment
| Key | Value |
|---|---|
| Source Revision | sha256:0ec663a403e82ec860177660119ab24db3acf4929f8444f0c5e0cefa65830fb5 |
| Display Refresh Rate (Hz) | unrecorded |
| Execution Context | flutter_test_report |
| Build Mode | debug |
| Benchmark Profile | test |
| Iterations | 100 |
| Warmup Iterations | 50 |
| Framework Order Rotation | Enabled |
| Frameworks | Vanilla, Levit, GetX, BLoC, Riverpod |
| Benchmarks | Rapid State Mutation, Diamond Graph (Observed Updates), Fan Out Update, Fan In Update, Async Computed, Batch vs Un-batched, Warm Root DI Lookup, Computed Chain (Deep Propagation), Virtualized List: Visible Row Update (UI), Nested Leaf Rebuild (UI), Dynamic Grid Churn (UI), Progress Bar State Update (UI) |
| Operating System | macos |
| OS Version | Version 27.3 (Build 26C62) |
| Dart Version | 3.12.2 |
| CPU Threads | 8 |
| Locale | en_US |

## Rapid State Mutation
Measurement: Completed logic work (wall time)  
Methodology: 4 (not comparable with earlier app results)
Classification: Comparative
| Implementation | Median (µs) | p95 (µs) | Mean (µs) | Min-Max (µs) | StdDev (µs) | Samples | Status |
|---|---|---|---|---|---|---|---|
| Vanilla | 497 | 655 | 523.3 | 441-761 | 73.1 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Levit | 570 | 724 | 587.0 | 524-755 | 57.1 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| GetX | 796 | 858 | 796.7 | 737-928 | 40.9 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| BLoC | 80671 | 85623 | 80997.3 | 75912-87449 | 3389.0 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Riverpod | 108999 | 114213 | 109449.4 | 105294-123140 | 2907.7 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |

## Diamond Graph (Observed Updates)
Measurement: Completed logic work (wall time)  
Methodology: 4 (not comparable with earlier app results)
Classification: Approximate  
Note: Consumes the final diamond result after every root write. Intermediate notification counts can differ.
| Implementation | Median (µs) | p95 (µs) | Mean (µs) | Min-Max (µs) | StdDev (µs) | Samples | Status |
|---|---|---|---|---|---|---|---|
| Vanilla | 54 | 77 | 61.1 | 51-325 | 33.5 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Levit | 144 | 194 | 198.7 | 134-3445 | 359.3 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| GetX | 7308 | 7515 | 7332.9 | 7158-7860 | 112.9 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Riverpod | 16755 | 25155 | 17308.9 | 15853-27152 | 2272.7 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| BLoC | 16892 | 17309 | 16921.2 | 16127-18381 | 279.1 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |

## Fan Out Update
Measurement: Completed logic work (wall time)  
Methodology: 4 (not comparable with earlier app results)
Classification: Comparative
| Implementation | Median (µs) | p95 (µs) | Mean (µs) | Min-Max (µs) | StdDev (µs) | Samples | Status |
|---|---|---|---|---|---|---|---|
| Vanilla | 7 | 11 | 8.4 | 3-67 | 6.2 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| GetX | 15 | 20 | 16.0 | 11-93 | 8.1 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Levit | 31 | 51 | 35.6 | 26-170 | 17.6 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| BLoC | 487 | 587 | 504.8 | 454-822 | 55.0 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Riverpod | 3286 | 3808 | 3335.3 | 2951-4334 | 228.7 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |

## Fan In Update
Measurement: Completed logic work (wall time)  
Methodology: 4 (not comparable with earlier app results)
Classification: Comparative
| Implementation | Median (µs) | p95 (µs) | Mean (µs) | Min-Max (µs) | StdDev (µs) | Samples | Status |
|---|---|---|---|---|---|---|---|
| GetX | 12 | 22 | 14.0 | 9-102 | 9.7 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Vanilla | 13 | 21 | 14.8 | 9-106 | 10.3 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Levit | 13 | 23 | 15.0 | 10-84 | 8.6 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| BLoC | 41 | 64 | 45.7 | 35-178 | 16.2 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Riverpod | 314 | 455 | 329.3 | 267-626 | 63.0 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |

## Async Computed
Measurement: Completed logic work (wall time)  
Methodology: 4 (not comparable with earlier app results)
Classification: Approximate  
Note: Measures sequential async recomputation using each framework's closest async primitive.
| Implementation | Median (µs) | p95 (µs) | Mean (µs) | Min-Max (µs) | StdDev (µs) | Samples | Status |
|---|---|---|---|---|---|---|---|
| Vanilla | 703 | 860 | 723.3 | 583-1251 | 93.8 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| GetX | 888 | 1097 | 923.3 | 784-2031 | 152.6 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| BLoC | 1153 | 1544 | 1201.0 | 964-2929 | 227.3 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Levit | 1273 | 1570 | 1306.6 | 1097-2821 | 204.7 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Riverpod | 3037 | 4074 | 3172.7 | 2364-4821 | 557.3 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |

## Batch vs Un-batched
Measurement: Completed logic work (wall time)  
Methodology: 4 (not comparable with earlier app results)
Classification: Feature Demo  
Note: Levit uses a native batching primitive; others measure un-batched closest equivalents.
| Implementation | Median (µs) | p95 (µs) | Mean (µs) | Min-Max (µs) | StdDev (µs) | Samples | Status |
|---|---|---|---|---|---|---|---|
| GetX | 22 | 46 | 25.9 | 19-99 | 11.1 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Levit | 31 | 75 | 40.7 | 22-210 | 30.8 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Vanilla | 139 | 171 | 145.6 | 133-254 | 17.2 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| BLoC | 912 | 1065 | 919.9 | 787-1115 | 85.1 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Riverpod | 1438 | 1666 | 1461.9 | 1245-1854 | 115.2 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |

## Warm Root DI Lookup
Measurement: Completed logic work (wall time)  
Methodology: 4 (not comparable with earlier app results)
Classification: Feature Demo  
Note: DI containers are not first-class primitives in every framework.
| Implementation | Median (µs) | p95 (µs) | Mean (µs) | Min-Max (µs) | StdDev (µs) | Samples | Status |
|---|---|---|---|---|---|---|---|
| Custom map (substitute) | 7 | 10 | 8.1 | 6-76 | 6.9 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Vanilla | 7 | 10 | 7.4 | 5-17 | 1.4 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Levit | 14 | 30 | 17.6 | 10-196 | 19.6 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| GetX | 122 | 154 | 128.9 | 115-188 | 13.6 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Riverpod | 130 | 166 | 139.4 | 122-356 | 35.2 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |

## Computed Chain (Deep Propagation)
Measurement: Completed logic work (wall time)  
Methodology: 4 (not comparable with earlier app results)
Classification: Approximate  
Note: An observed leaf consumes every root update through the closest computed/stream primitive.
| Implementation | Median (µs) | p95 (µs) | Mean (µs) | Min-Max (µs) | StdDev (µs) | Samples | Status |
|---|---|---|---|---|---|---|---|
| Vanilla | 202 | 275 | 213.7 | 191-427 | 37.8 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| GetX | 363 | 437 | 375.2 | 342-828 | 52.5 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Levit | 813 | 922 | 827.4 | 753-1070 | 55.5 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| BLoC | 32395 | 33421 | 32532.6 | 31417-34891 | 551.5 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Riverpod | 360677 | 366237 | 359841.4 | 348043-369500 | 4803.8 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |

## Virtualized List: Visible Row Update (UI)
Measurement: Widget-test pump wall time (not device rendering)  
Methodology: 4 (not comparable with earlier app results)
Classification: Comparative
| Implementation | Median (µs) | p95 (µs) | Mean (µs) | Min-Max (µs) | StdDev (µs) | Samples | Status |
|---|---|---|---|---|---|---|---|
| Vanilla | 1288 | 1774 | 1334.7 | 916-2022 | 246.7 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| GetX | 1299 | 1630 | 1318.4 | 882-2569 | 230.6 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Levit | 1336 | 1809 | 1386.8 | 892-2494 | 266.4 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Riverpod | 1687 | 2536 | 1782.6 | 1188-4594 | 488.0 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| BLoC | 2186 | 3140 | 2371.2 | 1568-9463 | 882.4 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |

## Nested Leaf Rebuild (UI)
Measurement: Widget-test pump wall time (not device rendering)  
Methodology: 4 (not comparable with earlier app results)
Classification: Comparative
| Implementation | Median (µs) | p95 (µs) | Mean (µs) | Min-Max (µs) | StdDev (µs) | Samples | Status |
|---|---|---|---|---|---|---|---|
| GetX | 726 | 1107 | 755.1 | 538-1304 | 150.4 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Levit | 747 | 1011 | 764.2 | 524-1405 | 153.6 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| BLoC | 764 | 1026 | 775.8 | 538-1159 | 125.4 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Vanilla | 777 | 1016 | 796.4 | 557-1240 | 127.8 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Riverpod | 1114 | 2053 | 1193.0 | 707-2801 | 404.9 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |

## Dynamic Grid Churn (UI)
Measurement: Widget-test pump wall time (not device rendering)  
Methodology: 4 (not comparable with earlier app results)
Classification: Comparative
| Implementation | Median (µs) | p95 (µs) | Mean (µs) | Min-Max (µs) | StdDev (µs) | Samples | Status |
|---|---|---|---|---|---|---|---|
| GetX | 9007 | 12559 | 9386.3 | 7429-22099 | 2335.0 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Levit | 9159 | 12157 | 9393.4 | 7329-20802 | 2143.0 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| BLoC | 9348 | 16657 | 10492.4 | 7516-64671 | 7695.3 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Riverpod | 9369 | 11689 | 9409.5 | 7442-21838 | 2091.1 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Vanilla | 10646 | 13524 | 10960.8 | 8044-23851 | 2379.1 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |

## Progress Bar State Update (UI)
Measurement: Widget-test pump wall time (not device rendering)  
Methodology: 4 (not comparable with earlier app results)
Classification: Comparative
| Implementation | Median (µs) | p95 (µs) | Mean (µs) | Min-Max (µs) | StdDev (µs) | Samples | Status |
|---|---|---|---|---|---|---|---|
| Vanilla | 166 | 292 | 190.0 | 141-751 | 71.1 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Riverpod | 225 | 518 | 268.1 | 172-1173 | 142.8 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| GetX | 235 | 475 | 302.1 | 167-2769 | 294.5 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| BLoC | 259 | 487 | 290.3 | 184-898 | 117.0 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Levit | 273 | 616 | 348.3 | 200-1760 | 213.2 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |

