# Benchmark App

This app compares Levit with several state-management stacks under a shared
benchmark harness.

## Code layout

The dashboard starts at [`lib/main.dart`](lib/main.dart). For automated runs,
pass a file from [`tool/targets/`](tool/targets/) to Flutter with `--target`.

| Directory | Responsibility |
| --- | --- |
| [`lib/src/dashboard/`](lib/src/dashboard/) | The dashboard scope owns the controller, workload selection, progress, and results view. |
| [`lib/src/workloads/`](lib/src/workloads/) | Each logic or UI workload contains its framework implementations. Register new workloads in [`catalog.dart`](lib/src/workloads/catalog.dart) in the intended suite order. |
| [`lib/src/harness/`](lib/src/harness/) | Workload contracts, production and test sizes, framework rotation, on-device timing, verification, and cleanup. |
| [`lib/src/reporting/`](lib/src/reporting/) | Result statistics, environment metadata, and JSON, Markdown, and console output. |
| [`lib/src/automation/`](lib/src/automation/) | Dashboard comparisons, workload profiling, and the native smoke check. |
| [`lib/src/native_runtime/`](lib/src/native_runtime/) | Levit revision comparisons, diagnostics, and CPU profiling. |
| [`test_support/`](test_support/) | The headless runner used by widget tests and report generation. UI samples measure a widget-test pump. |
| [`tool/`](tool/) | Report generators that launch benchmarks and write the retained reports. |
| [`tool/targets/`](tool/targets/) | Flutter entrypoints for workload comparisons, profiling, and verification. |

## App methodology 4

Every framework column uses the current, non-legacy API of the version in
`pubspec.lock`:

| Column | Mutable state | Derived state |
| --- | --- | --- |
| Riverpod | `Notifier` with `NotifierProvider` | `Provider` and `FutureProvider` |
| BLoC | `Cubit` | A `Cubit` that listens to its source's stream |
| GetX | `.obs` values | Workers and listeners |
| Vanilla | `ValueNotifier` | Listeners |

Methodology 4 reduced two production sizes. A rapid-mutation sample is now
100,000 writes instead of 1,000,000, and a chain sample is 10 root updates
instead of 1,000. Test-profile sizes did not change.

Methodology 2 used Riverpod's `StateProvider`, and RxDart or `ValueNotifier` in
place of BLoC in five workloads. It also made the GetX diamond wait for a timer
after each update. The diamond now waits on microtasks. Results from earlier
methodologies are **not comparable** with new results.

The November 2026 app-harness corrections (methodology 2) changed the work being
timed. Earlier copied app reports, including the 2026-11-11 report, predate them.
This is independent of the native `release_performance.dart`
candidate-versus-reference harness described below.

An iteration includes mutation, required computation, and consumer delivery.
`verify()` only inspects completed results after timing; it must not materialize
lazy values or drain pending delivery. Regression tests check captured consumer
values **before** verification, including every fan-out dependent and every
rapid-mutation notification. Each implementation lives for one benchmark session;
UI unmount and awaited resource cleanup finish before the next implementation.

- Fan-in changes one of the inputs and consumes the sum of every input.
- Fan-out consumes every computed output on every source change.
- The diamond and observed chain consume a result after **each** root update.
  Diamond intermediate notification counts can differ, so it stays approximate.
- The production chain is 1,000 values deep and each sample makes 10 root
  updates. The cost per value in Riverpod 3.5 grows with that depth, so its row
  still dominates the chain's running time.
- Batch remains a feature demonstration, with different intermediate work. Its
  final aggregate is consumed inside timing. It is not a framework ranking.
- The DI demo measures warm root lookup plus increment, not scoped-widget
  lookup, registration, or disposal. BLoC has no lookup outside the widget tree,
  so its row uses a custom map and is labeled **Custom map (substitute)**.
- The list is virtualized, contains 1,000 items, and updates its first visible
  row. It measures whole-list notification/rebuild, not per-row state selection.
- The grid replaces 50 of 200 **keyed** items and checks that visible elements
  actually mount/unmount. Virtualization means the visible count varies with
  viewport size; it does not claim 50 visible mounts on every display.
- The nested-tree fixture rebuilds an observed leaf under 100 static containers.
  The progress-bar fixture measures individual updates, not sustained 60 fps.

The UI wall-time metric is **update to frame end**, including frame wait and
excluding raster completion. It must not be converted to FPS or described as
build time. The app separately records matched engine frame IDs and reports
build/raster p50 and p95. These cover the whole frame, not isolated framework CPU.
Missing/duplicate frame samples and timing timeouts reject the run. An unrelated
animated spinner was removed from the measurement surface.

Use **Copy Results** for Markdown, or **Copy JSON with raw samples** for raw wall
and frame samples. Both identify the methodology; Markdown labels the timing
boundary and prints matched frame statistics. The environment includes refresh
rate and a build-time source identity (explicitly `unrecorded` when omitted):

```sh
flutter run --release -d macos --dart-define=BENCHMARK_REVISION=YOUR_SOURCE_DIGEST
```

The dashboard, Markdown and console reports show a full assessment alongside
each **OK** or **Error** status. OK means execution, result verification and
cleanup succeeded. Error means the run failed those checks and its timings are
invalid for comparison; the error details remain available. These statuses
describe run validity, not a speed rating. JSON includes the same assessment
alongside the existing success flag and complete error details.

Record the source digest including local changes and retain `pubspec.lock` with
comparison evidence. Five warmups and one block of 50 samples are exploratory;
order rotates between workloads, not within repeated rounds of the same
workload. Repeat independent runs in reversed order on the same SDK/device for
performance conclusions. This app does not establish a real-application speedup
or a regression against another Levit revision by itself.

The native smoke entrypoint validates every framework/workload with production
work sizes and two measured iterations. It checks actual engine timing delivery;
its short run is a correctness check, not a performance comparison:

```sh
flutter build macos --release --target=tool/targets/verify_app_benchmarks.dart
LEVIT_PERFORMANCE_RUN=1 build/macos/Build/Products/Release/benchmarks.app/Contents/MacOS/benchmarks > /tmp/levit-app-smoke.log 2>&1
```

The log contains an `APP_BENCHMARK_JSON:` record and a final PASS/FAIL marker.
Output uses the inherited log stream, preserving the macOS application sandbox.
The smoke binary exits after completion. Rebuild with `--target=lib/main.dart`
to return to the interactive dashboard.

## Automated report

From the repository root, regenerate the retained
[benchmark report](../reports/benchmark_report.md) with:

```sh
melos run report:benchmarks --no-select
```

This runs the shared workloads in a headless Flutter test process with reduced
test-profile sizes, 50 warmups and 100 measured iterations. Use it to inspect
workload behavior and timing under that profile. It does not measure native
release performance or establish real-application speedups. Run it separately
from other tests and builds on an otherwise idle machine.

## Monitor encoding

Run the focused AOT benchmark from `performance/benchmarks`.
The native release comparison uses the same generic JSON sink across
revisions. This benchmark measures the transport encoders directly.

```sh
mkdir -p build
dart compile exe tool/monitor_encoding.dart -o build/monitor_encoding
build/monitor_encoding
```

This compares UTF-8 output for 10,000 frozen integer changes using generic
JSON, direct UTF-8 JSON, envelope JSON and groups of up to 64 binary records.
It checks every decoded record against the original JSON before timing.
The reported medians cover 12 rounds after four warmups with rotating order.
Capture, grouping, network delivery, acknowledgements and decoding are
outside the timer. Byte counts exclude WebSocket headers. Other event types
can require JSON fallback. Repeat on an idle machine for comparisons.

## Dart runtime scaling

Run the focused Dart workloads from `performance/benchmarks` after bootstrapping
the workspace. They exercise scope depth, unrelated async work, repeated
computed reads, observed list edits, task history, countdown disposal and
monitor batch replay.

The write workloads compare zero, one and two listeners with and without a
pending `batchAsync` in another context. They check the stored value and
delivery count for each listener. The allocation workloads create 10,000
reactives per block with and without a pending controller `onInit` and check
that none acquired an owner ID. Both comparisons keep setup, verification
and cleanup outside the timer.

The computed workloads read 1, 4, 32 and 1,024 inputs once or twice per update.
The tracker workloads use 128 and 4,096 retained summaries and separately
measure progress for one task and 16 alternating tasks, completion with
eviction and progress with an observer reading `hasBlockingTasks`.

```sh
mkdir -p build
dart compile exe tool/runtime_scaling.dart -o build/runtime_scaling
build/runtime_scaling
```

The executable checks results after each block and prints median nanoseconds
per operation across seven blocks after two warmups. Each operation is a lookup,
update, reactive creation, task event, countdown start and disposal, or replay
of one complete batch. Compare the same workload and SDK on an idle device in
both run orders. These timings do not include widget rendering.

To check the corresponding `LWatch` builds, run the widget benchmark separately.
It verifies one rebuild per update and reports median microseconds per test
pump for one or two passes over 4 and 1,024 inputs. Test pumps include Flutter
test harness overhead and cannot predict release frame times.

```sh
flutter test --no-pub -r expanded test/watch_repeated_reads_test.dart
```

## Methodology

- The runner owns timing for every benchmark. Implementations no longer return
  their own durations.
- Every benchmark performs warmup iterations before measured samples.
- Every measured iteration must finish its framework-specific work before the
  sample is recorded.
- Every measured iteration is followed by a correctness check. A benchmark run
  fails if the expected state was not reached.
- Reports use per-iteration samples and publish median, mean, min/max, standard
  deviation, and sample count.
- Reports also include environment metadata: build mode, benchmark profile,
  iteration counts, OS/runtime details, CPU thread count, locale, selected
  frameworks/benchmarks, and display metrics when available.
- UI workloads use deterministic mutation schedules.
- UI list/grid benchmarks mutate the same plain backing collections across all
  frameworks and use the framework only for notification/rebuild.

## Benchmark Classes

- `Comparative`: Comparable stated workload and completion boundary; not an
  overall framework or application ranking.
- `Approximate`: Uses the closest available primitive when a framework does not
  expose the same abstraction directly.
- `Feature Demo`: Demonstrates a feature that is not a first-class primitive in
  every framework. Do not use these for headline rankings.

## Test Profile

The automated test suite uses a reduced benchmark profile so the harness can be
validated quickly in CI:

- `flutter test test/benchmark_runner_test.dart`

Production defaults live in [`benchmark_config.dart`](lib/src/harness/benchmark_config.dart).

## Running The App

- `flutter run -d macos`

The in-app dashboard rotates framework order per benchmark to reduce simple
fixed-order bias.

## Reading Results

- Prefer median over mean for ranking.
- Check standard deviation before treating small deltas as meaningful.
- Treat `Approximate` and `Feature Demo` results as directional, not definitive.

## Native release comparison

`tool/targets/release_performance.dart` is an automated macOS profile/release entrypoint.
It measures notifications, computed fan-out, scope creation/lookup/awaited cleanup,
task completion and a mounted 1,000-row list. It checks results and cleanup before
accepting samples. The JSON output includes all raw samples, actual build/raster
frame timings, diagnostic delivery counts, RSS and environment metadata. Timing
batches are matched by engine frame ID, so release-mode delivery delays cannot
mix warmup frames into the measurement or truncate the final batch.

```sh
flutter build macos --profile --target=tool/targets/release_performance.dart
LEVIT_PERFORMANCE_RUN=1 LEVIT_DIAGNOSTICS=off build/macos/Build/Products/Profile/benchmarks.app/Contents/MacOS/benchmarks
flutter build macos --release --target=tool/targets/release_performance.dart
LEVIT_PERFORMANCE_RUN=1 LEVIT_DIAGNOSTICS=off build/macos/Build/Products/Release/benchmarks.app/Contents/MacOS/benchmarks
```

Each process runs exactly one diagnostic state over three rounds. Set
`LEVIT_DIAGNOSTICS=off` or `LEVIT_DIAGNOSTICS=on` for every process.
Explicit monitor detachment is verified after every round. Logic workloads use
five warmups and 30 measured samples per round; UI uses ten warmup frames and 60
measured frames. Debug builds are rejected. Diagnostics serialize JSON into a
counting sink without retaining payloads or measuring network/disk IO. History is
10,000 events for comparison with the old monitor; the candidate queue is bounded
at 65,536 and any drop or incomplete delivery invalidates the run. Stack capture
is off; worker statistics follow the diagnostics setting. These are explicit
measurement settings, not recommended application defaults.

Run binaries sequentially on the same machine without concurrent test/build jobs.
Use the same workload source and Flutter SDK for each reference. Preserve and
identify any baseline adapter separately from the original runtime source.
Run each revision and diagnostic state in separate processes, repeat in reversed
order, and retain logs, raw samples, source identity and SDK/device metadata.
Check sample counts and matching display geometry before comparing runs.
`LEVIT_PERFORMANCE_RUN=1` holds a process-scoped macOS activity assertion during
measurement to prevent background idle throttling. It does not change system
power settings, and the assertion ends when the window closes or the process exits.
During these runs only, the benchmark window floats above ordinary windows so
macOS occlusion cannot suspend Flutter frame delivery. It is placed on the
available display with the highest scale factor; differing geometry invalidates
the run set. It does not take keyboard
focus and disappears on process exit. Frame waits fail after five seconds rather
than accepting interrupted rendering as a timing sample. Keep the display awake
and avoid interacting with the benchmark while it runs.
Compare round medians and sample variation; UI wall time includes frame pacing,
so use the separate build/raster timings when assessing rendering costs. RSS is
a process observation, not a retained-memory/leak measurement.

Both benchmark runners now fail when teardown fails and unmount UI before
releasing resources. Levit implementations await cleanup. End-of-frame waiting
measures build completion; it does not by itself prove raster completion.
The private benchmark macOS host targets macOS 12+ for the installed Xcode SDK.

The reference adapter must explicitly call `disable()` before awaiting `close()`:
the legacy monitor does not unregister hooks in `close()`. The teardown test must
pass against both versions. Never mix on/off measurements within one process.
Earlier mixed-state results are superseded and are unsuitable for speedup claims.

## Native CPU profiling

`tool/targets/profile_runtime.dart` exposes `ext.levit.profile` in a native profile build.
The service extension accepts `workload` (`tasks`, `scopes`, `notify`, `fanout`)
and exercises verified work for five seconds. Set `LEVIT_DIAGNOSTICS=off|on` in
separate processes. Collect VM CPU samples and heap counters around each call;
profile instrumented runs independently from `release_performance.dart` timings.
Keep captured profiles outside the repository. Heap counters are observations,
not a complete allocation census.
The native comparison retains end-to-end samples, including the explicit
zero-duration event-loop wait used to drain delivery. Logic workloads also emit
`bodySamplesUs`, measured at the return from the awaited operation, and the
report includes the residual event-loop wait separately. This helps identify
scheduler variation in very short diagnostics-off workloads; it does not remove
delivery cost from the primary comparison. Reference and candidate use the same
instrumentation and continue to assert complete delivery before `flush`.
Logic workloads warm for at least five iterations and 500 ms before the 30
recorded samples; actual warmup counts and duration are retained. The list keeps
its ten matched-frame warmups. Both revisions use this sustained warmup to avoid
treating a millisecond-long cold burst as steady-state throughput. Body timings
include microtasks that run before the operation's future resumes, so use the
complete-delivery totals when comparing diagnostics pipelines.

## Route row comparison

Run `bash tool/compare_route_rows.sh` from this package with the published
0.0.11 and 0.1.0 dependencies cached. The script pins the six runtime
packages, alternates version order across three pairs and uses identical data
and widgets with monitoring off. Each launch warms up once and measures three
navigation cycles of 48 updates. The test also checks for rebuilds after pop.

The local macOS widget test recorded 144 measured row rebuilds per launch
for both versions and zero after pop. Wall time includes the test harness and
varied widely. These timings do not measure raster cost, device frame budgets
or missed refreshes.
