import 'package:benchmarks/main.dart';
import 'package:benchmarks/src/dashboard/benchmark_controller.dart';
import 'package:benchmarks/src/harness/benchmark.dart';
import 'package:benchmarks/src/harness/benchmark_config.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter/levit_flutter.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late AppBenchmarkController runs;

  Future<void> pumpApp(WidgetTester tester) async {
    BenchmarkConfig.useTestProfile();
    addTearDown(BenchmarkConfig.useProductionProfile);
    Levit.enableAutoLinking();
    await tester.binding.setSurfaceSize(const Size(1200, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      BenchmarkApp(onControllerReady: (value) => runs = value),
    );
    await tester.pumpAndSettle();
  }

  Future<void> unmountApp(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await Levit.reset(force: true);
  }

  /// Leaves the two named logic workloads selected, on Vanilla only.
  Future<void> selectSmallRun(WidgetTester tester) async {
    for (final framework in Framework.values.skip(1)) {
      await tester.tap(find.text(framework.label));
    }
    await tester.tap(find.text('Logic'));
    await tester.tap(find.text('UI'));
    await tester.pump();
    for (final name in ['Fan Out to Listeners', 'Fan In Update']) {
      await tester.tap(find.bySemanticsLabel('Include $name'));
    }
    await tester.pump();
  }

  Future<Set<double>> finishRun(WidgetTester tester) async {
    final seen = <double>{};
    final deadline = tester.binding.clock.fromNowBy(const Duration(minutes: 1));
    while (runs.isRunning.value &&
        tester.binding.clock.now().isBefore(deadline)) {
      seen.add(runs.progress!);
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('Run'), findsOneWidget);
    return seen;
  }

  testWidgets('framework changes during a run apply to the next run', (
    tester,
  ) async {
    await pumpApp(tester);
    await selectSmallRun(tester);
    expect(
      find.text('2 workloads × 1 framework, 50 samples each'),
      findsOneWidget,
    );

    await tester.tap(find.text('Run'));
    await tester.pump();
    expect(find.text('1 of 12: Vanilla, Fan Out to Listeners'), findsOneWidget);
    expect(find.text('Running'), findsOneWidget);
    expect(find.text('Queued'), findsOneWidget);
    await tester.tap(find.text('GetX'));
    await tester.pump();
    expect(find.text('Queued'), findsOneWidget);

    expect(await finishRun(tester), {for (var i = 0; i < 12; i++) i / 12});
    expect(find.textContaining('Finished 2 workloads in'), findsOneWidget);
    expect(runs.lastEnvironment.value!.frameworks, ['Vanilla']);
    expect(runs.results.keys, ['Fan Out to Listeners', 'Fan In Update']);
    for (final results in runs.results.values) {
      expect(results.single.framework, Framework.vanilla);
      expect(results.single.rounds, 5);
      expect(results.single.iterations, 50);
    }

    await tester.tap(find.text('Run'));
    await tester.pump();
    expect(await finishRun(tester), {for (var i = 0; i < 24; i++) i / 24});
    expect(runs.lastEnvironment.value!.frameworks, ['Vanilla', 'GetX']);
    expect(runs.results['Fan Out to Listeners']!.map((r) => r.framework), [
      Framework.getx,
      Framework.vanilla,
    ]);
    expect(runs.results['Fan In Update']!.map((r) => r.framework), [
      Framework.vanilla,
      Framework.getx,
    ]);
    await unmountApp(tester);
  });

  testWidgets('stopping keeps the finished round and skips the rest', (
    tester,
  ) async {
    await pumpApp(tester);
    await selectSmallRun(tester);
    await tester.tap(find.text('Run'));
    await tester.pump();
    // The first round is not measured, so it leaves no result.
    while (runs.completedSteps.value == 0) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(runs.results, isEmpty);
    await tester.tap(find.text('Stop'));
    await tester.pump();
    expect(find.text('Stopping'), findsOneWidget);
    expect(runs.isRunning.value, isTrue);

    await finishRun(tester);
    expect(find.text('Stopped after 2 of 12 rounds'), findsOneWidget);
    expect(runs.results.keys, ['Fan Out to Listeners']);
    expect(runs.results.values.single.single.iterations, 10);
    await unmountApp(tester);
  });

  testWidgets('section headers select all or none of their workloads', (
    tester,
  ) async {
    await pumpApp(tester);
    final ui = runs.availableBenchmarks.where((b) => b.isUI).toList();
    final logic = runs.availableBenchmarks.where((b) => !b.isUI).toList();

    await tester.tap(find.text('Logic'));
    await tester.pump();
    expect(runs.selectedBenchmarks.toSet(), ui.toSet());

    // A partly selected group fills up before it clears.
    await tester.tap(find.bySemanticsLabel('Include ${logic.first.name}'));
    await tester.tap(find.text('Logic'));
    await tester.pump();
    expect(runs.selectedBenchmarks, hasLength(ui.length + logic.length));
    await unmountApp(tester);
  });

  testWidgets('an empty selection disables the run and says what is missing', (
    tester,
  ) async {
    await pumpApp(tester);
    for (final framework in Framework.values) {
      await tester.tap(find.text(framework.label));
    }
    await tester.pump();
    expect(
      find.text('Select at least one workload and one framework'),
      findsOneWidget,
    );
    await tester.tap(find.text('Run'));
    await tester.pump();
    expect(runs.isRunning.value, isFalse);
    await unmountApp(tester);
  });
}
