# Benchmark Results
Date: 2026-12-23 00:10:18.091073

## Environment
| Key | Value |
|---|---|
| Source Revision | sha256:1d404965bfbacf0fd75e8a8f9878fddd273f752b8ac48165e532f19f2afa10a5 |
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
Methodology: 3 (not comparable with earlier app results)
Classification: Comparative
| Implementation | Median (µs) | p95 (µs) | Mean (µs) | Min-Max (µs) | StdDev (µs) | Samples | Status |
|---|---|---|---|---|---|---|---|
| Vanilla | 470 | 611 | 496.5 | 443-733 | 59.7 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Levit | 543 | 670 | 563.6 | 522-843 | 57.1 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| GetX | 770 | 813 | 773.4 | 739-909 | 22.4 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| BLoC | 79348 | 87546 | 80810.4 | 73017-148227 | 9328.7 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Riverpod | 109962 | 124878 | 111856.7 | 103358-150673 | 7371.6 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |

## Diamond Graph (Observed Updates)
Measurement: Completed logic work (wall time)  
Methodology: 3 (not comparable with earlier app results)
Classification: Approximate  
Note: Consumes the final diamond result after every root write. Intermediate notification counts can differ.
| Implementation | Median (µs) | p95 (µs) | Mean (µs) | Min-Max (µs) | StdDev (µs) | Samples | Status |
|---|---|---|---|---|---|---|---|
| Vanilla | 52 | 71 | 58.7 | 49-316 | 31.6 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Levit | 138 | 173 | 170.3 | 135-2854 | 269.9 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| GetX | 7071 | 7360 | 7103.7 | 6875-7717 | 151.1 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Riverpod | 15785 | 22536 | 16331.5 | 14482-24522 | 1996.1 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| BLoC | 16591 | 17271 | 16688.3 | 16208-17949 | 357.6 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |

## Fan Out Update
Measurement: Completed logic work (wall time)  
Methodology: 3 (not comparable with earlier app results)
Classification: Comparative
| Implementation | Median (µs) | p95 (µs) | Mean (µs) | Min-Max (µs) | StdDev (µs) | Samples | Status |
|---|---|---|---|---|---|---|---|
| Vanilla | 7 | 12 | 8.4 | 6-66 | 6.2 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| GetX | 14 | 19 | 15.2 | 11-36 | 3.2 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Levit | 30 | 47 | 34.4 | 26-163 | 16.9 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| BLoC | 479 | 568 | 489.0 | 452-707 | 43.3 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Riverpod | 3036 | 3288 | 3050.1 | 2855-3484 | 129.5 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |

## Fan In Update
Measurement: Completed logic work (wall time)  
Methodology: 3 (not comparable with earlier app results)
Classification: Comparative
| Implementation | Median (µs) | p95 (µs) | Mean (µs) | Min-Max (µs) | StdDev (µs) | Samples | Status |
|---|---|---|---|---|---|---|---|
| GetX | 11 | 16 | 11.6 | 9-20 | 2.0 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Vanilla | 13 | 24 | 14.5 | 9-78 | 9.1 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Levit | 13 | 21 | 14.0 | 9-38 | 4.1 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| BLoC | 40 | 61 | 43.6 | 34-130 | 12.4 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Riverpod | 291 | 431 | 311.8 | 265-484 | 51.8 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |

## Async Computed
Measurement: Completed logic work (wall time)  
Methodology: 3 (not comparable with earlier app results)
Classification: Approximate  
Note: Measures sequential async recomputation using each framework's closest async primitive.
| Implementation | Median (µs) | p95 (µs) | Mean (µs) | Min-Max (µs) | StdDev (µs) | Samples | Status |
|---|---|---|---|---|---|---|---|
| Vanilla | 694 | 920 | 723.5 | 596-1609 | 123.3 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| GetX | 843 | 1043 | 874.3 | 778-1499 | 104.6 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| BLoC | 1030 | 1292 | 1087.7 | 940-2067 | 158.4 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Levit | 1231 | 1578 | 1272.1 | 1069-2475 | 195.5 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Riverpod | 2930 | 4104 | 3076.3 | 2232-4703 | 566.9 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |

## Batch vs Un-batched
Measurement: Completed logic work (wall time)  
Methodology: 3 (not comparable with earlier app results)
Classification: Feature Demo  
Note: Levit uses a native batching primitive; others measure un-batched closest equivalents.
| Implementation | Median (µs) | p95 (µs) | Mean (µs) | Min-Max (µs) | StdDev (µs) | Samples | Status |
|---|---|---|---|---|---|---|---|
| GetX | 20 | 28 | 22.4 | 19-79 | 7.0 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Levit | 30 | 89 | 39.6 | 23-251 | 30.1 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Vanilla | 137 | 163 | 142.0 | 131-205 | 11.3 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| BLoC | 824 | 933 | 837.9 | 781-1168 | 54.2 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Riverpod | 1310 | 1532 | 1336.1 | 1223-1736 | 102.2 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |

## Warm Root DI Lookup
Measurement: Completed logic work (wall time)  
Methodology: 3 (not comparable with earlier app results)
Classification: Feature Demo  
Note: DI containers are not first-class primitives in every framework.
| Implementation | Median (µs) | p95 (µs) | Mean (µs) | Min-Max (µs) | StdDev (µs) | Samples | Status |
|---|---|---|---|---|---|---|---|
| Custom map (substitute) | 7 | 18 | 8.8 | 6-43 | 5.4 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Vanilla | 7 | 11 | 7.8 | 6-74 | 7.2 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Levit | 17 | 38 | 23.0 | 13-130 | 17.0 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| GetX | 129 | 177 | 137.1 | 116-308 | 33.0 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Riverpod | 132 | 178 | 140.0 | 123-295 | 28.8 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |

## Computed Chain (Deep Propagation)
Measurement: Completed logic work (wall time)  
Methodology: 3 (not comparable with earlier app results)
Classification: Approximate  
Note: An observed leaf consumes every root update through the closest computed/stream primitive.
| Implementation | Median (µs) | p95 (µs) | Mean (µs) | Min-Max (µs) | StdDev (µs) | Samples | Status |
|---|---|---|---|---|---|---|---|
| Vanilla | 203 | 324 | 217.2 | 196-387 | 40.3 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| GetX | 365 | 443 | 373.4 | 342-498 | 30.2 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Levit | 797 | 898 | 809.0 | 756-978 | 40.9 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| BLoC | 31774 | 32660 | 32688.0 | 30604-112015 | 8032.4 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Riverpod | 354453 | 549503 | 380760.4 | 324270-873167 | 93040.0 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |

## Virtualized List: Visible Row Update (UI)
Measurement: Widget-test pump wall time (not device rendering)  
Methodology: 3 (not comparable with earlier app results)
Classification: Comparative
| Implementation | Median (µs) | p95 (µs) | Mean (µs) | Min-Max (µs) | StdDev (µs) | Samples | Status |
|---|---|---|---|---|---|---|---|
| GetX | 943 | 1412 | 1000.0 | 782-1992 | 209.6 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Vanilla | 993 | 1385 | 1037.2 | 825-1533 | 180.7 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Levit | 1106 | 1498 | 1116.1 | 805-2105 | 240.4 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Riverpod | 1363 | 2496 | 1499.4 | 964-4191 | 500.1 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| BLoC | 1964 | 2720 | 2000.7 | 1337-4201 | 444.9 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |

## Nested Leaf Rebuild (UI)
Measurement: Widget-test pump wall time (not device rendering)  
Methodology: 3 (not comparable with earlier app results)
Classification: Comparative
| Implementation | Median (µs) | p95 (µs) | Mean (µs) | Min-Max (µs) | StdDev (µs) | Samples | Status |
|---|---|---|---|---|---|---|---|
| Levit | 568 | 843 | 607.7 | 517-1050 | 99.3 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| GetX | 585 | 925 | 649.7 | 514-2023 | 211.4 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| BLoC | 649 | 1035 | 709.9 | 540-1171 | 156.2 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Vanilla | 670 | 1060 | 725.2 | 529-1293 | 169.0 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Riverpod | 937 | 1829 | 1028.1 | 607-3563 | 435.4 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |

## Dynamic Grid Churn (UI)
Measurement: Widget-test pump wall time (not device rendering)  
Methodology: 3 (not comparable with earlier app results)
Classification: Comparative
| Implementation | Median (µs) | p95 (µs) | Mean (µs) | Min-Max (µs) | StdDev (µs) | Samples | Status |
|---|---|---|---|---|---|---|---|
| GetX | 7786 | 11716 | 8339.2 | 6198-19848 | 2009.3 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| BLoC | 7981 | 10821 | 8419.3 | 6161-19573 | 2177.4 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Levit | 8192 | 10195 | 8522.4 | 6344-19325 | 1920.6 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Riverpod | 9073 | 11087 | 9288.1 | 7335-20927 | 1983.2 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Vanilla | 10316 | 14085 | 10595.0 | 7470-23393 | 2739.2 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |

## Progress Bar State Update (UI)
Measurement: Widget-test pump wall time (not device rendering)  
Methodology: 3 (not comparable with earlier app results)
Classification: Comparative
| Implementation | Median (µs) | p95 (µs) | Mean (µs) | Min-Max (µs) | StdDev (µs) | Samples | Status |
|---|---|---|---|---|---|---|---|
| Vanilla | 186 | 394 | 220.1 | 142-957 | 106.9 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Riverpod | 238 | 499 | 282.6 | 172-1020 | 137.6 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| GetX | 241 | 553 | 301.8 | 173-1485 | 180.0 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| BLoC | 243 | 599 | 299.2 | 180-899 | 140.0 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |
| Levit | 269 | 605 | 347.2 | 200-2021 | 236.2 | 100 | OK — The benchmark completed successfully, its results passed verification, and its resources were cleaned up successfully. |

