import 'package:benchmarks/controllers/benchmark_controller.dart';
import 'package:benchmarks/controllers/benchmark_settings_controller.dart';
import 'package:benchmarks/main.dart';
import 'package:benchmarks/benchmark_engine.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter/levit_flutter.dart';

void main() {
  testWidgets(
    'measurement surface stays expanded without an animated spinner',
    (tester) async {
      Levit.enableAutoLinking();
      await tester.binding.setSurfaceSize(const Size(800, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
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
      expect(tester.getSize(surface), const Size(412, 528));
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

  testWidgets(
    'compact settings open once and selections live in the dashboard scope',
    (tester) async {
      Levit.enableAutoLinking();
      await tester.binding.setSurfaceSize(const Size(650, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(const BenchmarkApp());
      await tester.pumpAndSettle();
      final scaffold = tester.state<ScaffoldState>(find.byType(Scaffold));
      final context = tester.element(find.text('Run All Benchmarks'));
      final settings = context.levit.find<BenchmarkSettingsController>();
      final runs = context.levit.find<AppBenchmarkController>();
      expect(scaffold.isEndDrawerOpen, isTrue);
      await tester.tap(find.text('None').first);
      await tester.pumpAndSettle();
      expect(runs.selectedFrameworks, isEmpty);
      await tester.tap(find.text(Framework.levit.label));
      await tester.pumpAndSettle();
      expect(runs.selectedFrameworks, orderedEquals([Framework.levit]));
      await tester.tap(find.text('All').first);
      await tester.pumpAndSettle();
      expect(runs.selectedFrameworks, unorderedEquals(Framework.values));
      scaffold.closeEndDrawer();
      await tester.pumpAndSettle();
      for (final width in [900.0, 650.0]) {
        await tester.binding.setSurfaceSize(Size(width, 800));
        await tester.pumpAndSettle();
      }
      expect(scaffold.isEndDrawerOpen, isFalse);
      await tester.tap(find.byIcon(Icons.settings));
      await tester.pumpAndSettle();
      expect(scaffold.isEndDrawerOpen, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(settings.isClosed && runs.isClosed, isTrue);
      expect(settings.frameworks.selected.isDisposed, isTrue);
      expect(runs.progress.isDisposed, isTrue);
      await Levit.reset(force: true);
    },
  );
}
