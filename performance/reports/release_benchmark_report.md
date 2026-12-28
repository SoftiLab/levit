# Native AOT comparison for Levit 0.5.0

## Isolated Dart scope p99

The original 310 → 324 µs result did not repeat consistently. Its two
runs per build measured 308 and 311 µs for the earlier baseline and
342 and 289 µs for the optimized scope runtime. The slower of those
last two processes took 1.00 s of wall time for 0.71 s of CPU time.
In 12 fresh alternating pairs, pooled p99 moved from 401 to 397 µs
before any further code change. The evidence points to scheduling
variability as a contributor. The extra event-loop turn accounts for
little of the gap.

Auto-linking used to allocate a listener context and metadata map for
both construction and initialization, even if nothing inspected them.
The reactive runtime now keeps the owner ID and creates one context
on first read. Nested calls restore both the outer ID and its cached
context when they return or throw. Scope teardown is unchanged.

### Repeat with all three builds

The original AOT probe ran each of the six build orders twice. Each
process warmed up for 60 batches and measured 2,400 batches of 100
root scopes with asynchronous close, giving 28,800 samples per build.
Times are pooled microseconds per batch. CPU work is the mean billions
of retired instructions per process from macOS `/usr/bin/time -l`.

| Build | Median | p95 | p99 | p99 before drain | CPU work |
| --- | ---: | ---: | ---: | ---: | ---: |
| Earlier 0.5.0 baseline | 301 | 621 | 1,577 | 1,513 | 8.485 |
| Before lazy owner metadata | 284 | 527 | 1,081 | 1,044 | 8.090 |
| After lazy owner metadata | 276 | 417 | 1,045 | 986 | 7.727 |

Host load varied. The change lowered pooled p99 by 3.3% but won only
five of the twelve individual p99 comparisons against the previous
build. A separate 16-pair comparison on the same host favored lazy
metadata in 12 pairs. Pooled p99 fell from 2,155 to 1,748 µs. Both runs
include periods of heavy contention. They do not establish a reliable
absolute p99 or a return to 310 µs.

The clearer gains were 4.5% fewer instructions and 5.0% fewer
young-generation collections. Four separate traced runs per build
recorded 1,835 → 1,743 collections per 3,200 measured batches in every
pair. GC logging changed timings, so the table excludes those runs.

Use the [isolated scope benchmark](../benchmarks/README.md#isolated-scope-latency)
to repeat comparisons. The local `native_scope_p99.json` contains the
probe, raw samples, source hashes and comparison order. The older
experiments below keep their original measurements.

## Scope latency follow-up

This experiment compares the optimized 0.5.0 runtime in the
[earlier run](#follow-up-on-the-050-runtime-changes) with a further change
to scope lookup, teardown and monitoring. Each sample creates 100 root
scopes, registers and resolves one service in each and awaits asynchronous
cleanup. The elapsed time includes the final event-loop drain.

### Release measurements for 100 scope lifetimes

| Monitoring | Median before → after | Change | p95 before → after | Change | p99 before → after | Change |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Off | 292 → 281 | −3.8% | 326 → 309 | −5.2% | 359 → 334 | −7.0% |
| On | 3,933.75 → 3,203.25 | −18.6% | 5,227 → 4,464 | −14.6% | 5,541 → 4,996 | −9.8% |

The [release harness](../benchmarks/README.md#native-release-comparison)
ran four processes per build and diagnostics setting in balanced order,
with three rounds per process and 30 samples per round. Times are in µs.
The median is the median of the 12 round medians. P95 and p99 use all
360 samples per cell, including slow rounds. The builds used identical
Flutter and Dart versions, dependencies, harness, display and warm-up
settings. Every monitored round delivered eight events per scope, including
warm-ups, through the same JSON and UTF-8 sink with zero drops.

P95 fell in every process pair in both modes. Before the final drain,
p95 fell from 318 to 299 µs with monitoring off and from 5,200 to
4,438 µs with monitoring on. Medians for notifications, fan-out, tasks
and list frames changed by less than 1% in either direction.

### Implementation

- The type index now holds the canonical registration for an untagged
  lookup, including a resolved alias. This saves a second instance map.
  Observers can delete or rebind an alias during resolution. Only the
  original surviving binding can populate the index. Dependency tracking
  still records the canonical key.
- Cancellation and retirement capture a single binding directly. Multiple
  bindings and owned factory instances still take snapshots before callbacks.
  Teardown keeps the execution guards, cancellation, deadlines, drain,
  dependency order and aggregated failures.
- Scope descriptions reuse type names and capture active and retiring
  entries without building a merged map. Empty collections can share
  immutable storage. The monitor validates each complete record immediately
  and expands its frozen data into maps on first inspection. A new record
  invalidates that cache. This shifts some work to readers that inspect
  every transition.
- Retained scope and dependency events share constant key lists. A custom
  encoder that edits earlier fields, exposes a live keys view or writes
  an unexpected field uses an ordinary map. Capture still freezes values
  on assignment. The wire format and history capacity are unchanged.

### Cross-checks

The earlier 8.3% monitored increase was sensitive to run order and load.
Before these changes, two fresh processes per build and setting compared
the original 0.5.0 candidate with the first optimized build. Monitored
median fell from 4,476 to 4,234 µs and p95 from 6,607 to 6,321 µs.
With diagnostics off, p95 moved from 411 to 414 µs. These repeats are
separate from the paired comparison above.

The first implementation improved monitored median by 15.5% but left
p95 2.9% higher (6,520 → 6,706 µs) in 360 samples per build. With
monitoring off the median fell 3.4% and p95 was nearly flat (420 → 421 µs).
Scope-only probes of that version gave conflicting tail results under
varying load. This prompted the change to the retained event representation.

A separate Dart AOT probe ran each build twice, reversing the order
on the second pass. Including 60 warm-ups, each process completed 246,000
scopes with monitoring off or 54,000 with it on. Mean retired instructions
from macOS `/usr/bin/time -l` fell 4.7% and 19.9%, respectively. Monitored
p95 fell from 5,522 to 4,177 µs. With monitoring off, p95 barely changed
(296 → 294 µs) and p99 rose from 310 to 324 µs. The improvement in
unmonitored tail latency depends on the workload and machine load.

The local file `native_scope_latency.json` retains the raw native runs,
order, runtime source hashes and probe data. Runs 1–8 repeat the original
comparison between 0.5.0 candidates, 9–24 measure the first implementation
and 25–40 measure the final version. Each experiment uses its own baseline.

## Follow-up on the 0.5.0 runtime changes

The [original comparison](#original-comparison) identified three slower workloads. A second
experiment measured the 0.3.0 tag, the original 0.5.0 candidate and the
optimized 0.5.0 runtime together on the same Mac. All times are microseconds.
Compare revisions within this experiment. Machine load varied between rounds,
especially early in the run.

With diagnostics off, the median for notifications fell below 0.3.0.
Scope lifetimes and scheduling still cost about 0.42 µs more per scope
and 0.21 µs more per task than 0.3.0. The scope workload includes
construction, resolution and awaited cleanup. The task workload runs
independent successes on four slots, without restart or cancellation.

### Diagnostics off

| Workload | 0.3.0 | Before | After | vs before | vs 0.3.0 | Before range | After range | p95 before → after |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 10,000 notifications | 159.8 | 175.2 | 143.0 | -18.4% | -10.5% | 168.0–182.5 | 139.0–156.0 | 279 → 206 |
| 100 scope lifetimes | 275.5 | 336.5 | 317.0 | -5.8% | +15.1% | 327.5–398.5 | 302.0–613.5 | 506 → 618 |
| 100 tasks | 165.5 | 192.8 | 186.2 | -3.4% | +12.5% | 187.0–238.5 | 177.0–244.5 | 365 → 343 |
| 128 computed values × 100 writes | 1,168.2 | 730.5 | 740.8 | +1.4% | -36.6% | 706.5–1,175.0 | 716.5–1,316.0 | 1,080 → 1,459 |
| 1,000-row frame interval | 8,326.0 | 8,323.8 | 8,320.2 | 0.0% | -0.1% | 8,294.0–8,499.5 | 8,238.5–8,504.5 | 9,400 → 9,146 |

Scope p95 increased from 506 to 618 µs. In the last four run orders,
after the initial high-load pair, it went from 488 to 449 µs. Computed
fan-out p95 also varied with load. The table retains all six orders.
These results support a lower median for the three targeted workloads.
They leave the effect on tail latency uncertain.

### Diagnostics on

| Workload | Before | After | Change | Before range | After range |
| --- | ---: | ---: | ---: | ---: | ---: |
| 10,000 notifications | 49,972.0 | 48,155.2 | -3.6% | 44,878.5–65,114.0 | 43,859.5–51,992.0 |
| 100 scope lifetimes | 4,664.5 | 5,051.0 | +8.3% | 4,351.5–5,298.5 | 4,157.5–5,315.5 |
| 100 tasks | 185.5 | 180.0 | -3.0% | 180.0–194.5 | 174.0–187.0 |
| 128 computed values × 100 writes | 61,622.0 | 61,314.0 | -0.5% | 58,225.0–67,044.5 | 55,950.5–68,719.0 |
| 1,000-row frame interval | 8,311.8 | 8,311.0 | 0.0% | 8,280.0–8,356.5 | 7,923.5–8,337.5 |

Monitored scope timing remains unresolved. The first two run orders
showed a 14.5% increase, the repeat showed a 2.9% decrease and the
combined median increased 8.3%. Both builds delivered eight events per
scope. The difference was already visible before the final event-loop
drain. Profile scope event capture and encoding separately on an idle host
before attributing this change to the scope runtime. As in the original
comparison, the standalone task workload emitted no task events.

### What changed

- **Notifications.** The ordinary setter now calls a separate method when
  middleware needs a change record or a restore callback. The direct path
  keeps its equality, freshness, stream and trigger checks. Removing one
  clock update in isolation saved less work. The optimized setter keeps
  invalidation before stream delivery and the existing publication order.
- **Scope lifetimes.** Teardown uses the existing registration snapshot and
  skips ordering for zero or one registration. Zone callbacks compare
  scopes only when a synchronous override is active. The owner still
  follows asynchronous initialization. The per-step deadline, cancellation,
  dependency order and failure aggregation remain in place.
- **Task scheduling.** The first execution lives directly on its key. Only
  another submission waiting under that key needs a queue. Restart takes
  one snapshot before cancellation callbacks and checks for new admissions
  afterwards. Cancelled runners still count against capacity until exit by
  default. Failures nobody observes still reach the submitter’s zone.

### Independent check on CPU work

A separate Dart AOT probe ran each workload 1,000 times per process in
forward and reverse revision order. The table gives mean billions of retired
instructions from macOS `/usr/bin/time -l`, including process startup and
runtime overhead. The probe uses the same logic loops without Flutter,
diagnostics or frame measurement. Instruction counts and wall time measure
different things.

| Workload | 0.3.0 | Before | After | vs before |
| --- | ---: | ---: | ---: | ---: |
| 10 million notifications | 1.595 | 2.081 | 1.721 | −17.3% |
| 100,000 scope lifetimes | 2.976 | 3.647 | 3.456 | −5.2% |
| 100,000 tasks | 1.883 | 2.337 | 2.203 | −5.7% |

In isolated diagnostic builds of the original candidate, bypassing the
owner binding during construction reduced scope instructions by about 10%.
Bypassing the timeout on simple asynchronous cleanup saved about 5%.
Removing the unobserved-failure listener reduced task instructions by about
9%. These probes overlap with other work. Their savings cannot be added
together. The optimized build retains all three protections.

### Controls

The [release harness](../benchmarks/README.md#native-release-comparison) used
the same SDK, baseline adapter, display and workload settings as the original
comparison. Each build ran separately with the activity guard enabled.
Diagnostics off covered all six revision orders, three rounds per process,
giving 540 samples per logic workload per revision. Diagnostics on compared
the two candidates twice in each order, giving 360 samples per logic
workload per revision. Each frame workload had twice as many samples.
Tables show the median and range of round medians. P95 uses all samples per revision. All
runs passed result, cleanup, display and monitor checks. The local file
`native_0.5.0_hot_paths.json` retains the raw runs, runtime source hashes,
fixed-work probe and instruction counts.

## Original comparison

On 26 December 2026, the 0.5.0 candidate used **40.9% less time**
for the computed fan-out workload with diagnostics off. It took **20.0% longer**
to create, resolve and dispose 100 scopes and **13.2% longer** to schedule and
finish 100 tasks. The mounted list stayed near the 120 Hz frame interval.
These measurements describe this machine and these workloads.

### Results

Times are microseconds. Each median is the median of six round medians.
The range shows the smallest and largest round medians. P95 uses all measured
samples for that revision and setting. Negative changes mean less elapsed time.

| Workload | Diagnostics | 0.3.0 median | 0.5.0 median | Change | 0.3.0 p95 | 0.5.0 p95 | 0.3.0 range | 0.5.0 range |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 10,000 notifications | off | 163.8 | 174.5 | +6.6% | 298 | 297 | 161–195 | 173–178 |
| 128 computed values × 100 writes | off | 1,248.5 | 738.0 | -40.9% | 2,184 | 836 | 1,228–1,494 | 724–756 |
| 100 scope lifetimes | off | 281.0 | 337.2 | +20.0% | 515 | 503 | 276–330 | 332–342 |
| 100 tasks | off | 170.5 | 193.0 | +13.2% | 664 | 588 | 168–183 | 190–438 |
| 1,000-row frame interval | off | 8,323.8 | 8,315.0 | -0.1% | 10,118 | 10,081 | 8,308–8,389 | 8,300–8,382 |
| Frame build | off | 1,660.2 | 1,561.8 | -5.9% | 3,919 | 3,593 | 1,592–1,796 | 1,510–1,804 |
| Frame raster | off | 498.5 | 480.5 | -3.6% | 848 | 756 | 465–538 | 438–503 |
| 10,000 notifications | on | 47,315.0 | 46,169.5 | -2.4% | 63,644 | 58,322 | 45,825–53,450 | 44,450–51,280 |
| 128 computed values × 100 writes | on | 61,433.8 | 58,824.0 | -4.2% | 76,381 | 70,476 | 59,058–62,890 | 57,458–63,298 |
| 100 scope lifetimes | on | 4,953.8 | 4,655.2 | -6.0% | 9,597 | 6,892 | 4,176–5,740 | 4,288–5,227 |
| 100 tasks | on | 161.2 | 185.2 | +14.9% | 258 | 262 | 156–168 | 178–188 |
| 1,000-row frame interval | on | 8,318.8 | 8,314.8 | 0.0% | 9,870 | 8,756 | 8,272–8,375 | 8,267–8,348 |
| Frame build | on | 1,589.0 | 1,582.2 | -0.4% | 3,657 | 2,246 | 1,456–1,662 | 1,508–1,800 |
| Frame raster | on | 445.0 | 466.8 | +4.9% | 686 | 615 | 395–530 | 394–491 |

The standalone task engine ran four slots and received 100 independent
submissions. It emitted no monitor events in this workload. The test does
not measure controller history, reactive task projections or contention
between cancelled runners. The candidate's slowest task round warrants
another measurement before drawing conclusions about service latency.

### Controls and reproduction

- Both builds used the [native release harness](../benchmarks/README.md#native-release-comparison),
  Flutter 3.44.9, Dart 3.12.2, macOS 27.3 (26C62), arm64, eight CPU threads,
  1600 × 1200 physical pixels, scale 2 and 120 Hz on the same display.
- The baseline used `levit-v0.3.0` at `a6f96b6`. Its harness used
  `Levit.enableWatchMonitoring` and awaited `close` for reactive values in
  place of `Levit.enableWorkerStats` and `dispose`. Both versions used
  the same JSON sink, 10,000-event history and 65,536-entry pending queue.
  Both passed the monitor teardown test.
- Each of the eight release processes ran alone with the activity guard
  enabled. Diagnostics off ran baseline then candidate, diagnostics on ran
  candidate then baseline. The second pass reversed both orders.
- Each process ran three rounds. Each logic workload warmed up for at least
  five runs and 500 ms before 30 samples per round. The list used ten warmup
  frames and 60 measured frames per round. Each setting therefore compares
  180 samples per logic workload and 360 matched UI frames per revision.
- The harness checked workload results, resource cleanup, delivery and
  monitor detachment. All processes reported matching geometry and complete
  measurements. The local raw data file `native_0.3.0_to_0.5.0.json` records
  the eight payloads and runtime source hashes alongside this report.
