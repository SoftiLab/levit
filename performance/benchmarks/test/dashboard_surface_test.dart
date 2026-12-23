import 'package:benchmarks/main.dart';
import 'package:benchmarks/src/dashboard/benchmark_controller.dart';
import 'package:benchmarks/src/harness/benchmark.dart';
import 'package:benchmarks/src/reporting/benchmark_result.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter/levit_flutter.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'measurement surface stays expanded without an animated spinner',
    (tester) async {
      Levit.enableAutoLinking();
      await tester.pumpWidget(const BenchmarkApp());
      await tester.pumpAndSettle();
      final context = tester.element(find.text('Run All Benchmarks'));
      final controller = context.levit.find<AppBenchmarkController>();
      controller.activeBenchmarkWidget.value = (_) => const ColoredBox(
        key: ValueKey('measurement surface'),
        color: Colors.white,
      );
      await tester.pump();
      final surface = find.byKey(const ValueKey('measurement surface'));
      expect(tester.getSize(surface).width, greaterThan(100));
      expect(tester.getSize(surface).height, greaterThan(100));
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byTooltip('Copy JSON with raw samples'), findsOneWidget);
      controller.activeBenchmarkWidget.value = null;
      final benchmark = controller.availableBenchmarks.first;
      final results = [
        for (final succeeded in [true, false])
          BenchmarkResult(
            framework: succeeded ? Framework.levit : Framework.vanilla,
            benchmarkName: benchmark.name,
            classification: benchmark.classification,
            samplesMicros: succeeded ? [100] : [],
            warmupIterations: 1,
            success: succeeded,
            error: succeeded ? null : 'cleanup failed',
          ),
      ];
      controller.results[benchmark.name] = results;
      await tester.pumpAndSettle();
      for (final result in results) {
        expect(find.textContaining(result.statusDescription), findsOneWidget);
      }
      expect(find.textContaining('Details: cleanup failed'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await Levit.reset(force: true);
    },
  );

  testWidgets('settings drawer opens once on a narrow layout', (tester) async {
    Levit.enableAutoLinking();
    await tester.binding.setSurfaceSize(const Size(1200, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const BenchmarkApp());
    await tester.pumpAndSettle();
    bool drawerOpen() =>
        tester.state<ScaffoldState>(find.byType(Scaffold)).isEndDrawerOpen;
    expect(drawerOpen(), isFalse);

    await tester.binding.setSurfaceSize(const Size(400, 1000));
    await tester.pumpAndSettle();
    expect(drawerOpen(), isTrue);

    Navigator.of(tester.element(find.text('Run All Benchmarks'))).pop();
    await tester.pumpAndSettle();
    await tester.binding.setSurfaceSize(const Size(1200, 1000));
    await tester.pumpAndSettle();
    await tester.binding.setSurfaceSize(const Size(400, 1000));
    await tester.pumpAndSettle();
    expect(drawerOpen(), isFalse);

    await tester.pumpWidget(const SizedBox.shrink());
    await Levit.reset(force: true);
  });

  testWidgets('narrow layout shows run progress outside the drawer', (
    tester,
  ) async {
    Levit.enableAutoLinking();
    await tester.binding.setSurfaceSize(const Size(400, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    late AppBenchmarkController controller;
    await tester.pumpWidget(
      BenchmarkApp(onControllerReady: (value) => controller = value),
    );
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.text('Run All Benchmarks'))).pop();
    await tester.pumpAndSettle();
    expect(find.text('Run All Benchmarks'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);

    controller.isRunning.value = true;
    controller.currentStatus.value = 'Running a workload...';
    controller.progress.value = 0.5;
    await tester.pump();
    expect(find.text('Running a workload...'), findsOneWidget);
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      0.5,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await Levit.reset(force: true);
  });
}
