import 'package:benchmarks/main.dart';
import 'package:benchmarks/src/dashboard/benchmark_controller.dart';
import 'package:benchmarks/src/harness/benchmark.dart';
import 'package:benchmarks/src/harness/benchmark_config.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter/levit_flutter.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('framework changes during a run apply to the next run', (
    tester,
  ) async {
    BenchmarkConfig.useTestProfile();
    addTearDown(BenchmarkConfig.useProductionProfile);
    Levit.enableAutoLinking();
    await tester.binding.setSurfaceSize(const Size(1200, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    late AppBenchmarkController runs;
    await tester.pumpWidget(
      BenchmarkApp(onControllerReady: (value) => runs = value),
    );
    await tester.pumpAndSettle();
    final runButton = find.text('Run All Benchmarks');

    Future<Set<double?>> finishRun() async {
      final bar = find.byType(LinearProgressIndicator);
      final displayed = <double?>{};
      final deadline = tester.binding.clock.fromNowBy(
        const Duration(minutes: 1),
      );
      while (bar.evaluate().isNotEmpty &&
          tester.binding.clock.now().isBefore(deadline)) {
        displayed.add(tester.widget<LinearProgressIndicator>(bar).value);
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(runButton, findsOneWidget);
      return displayed;
    }

    await tester.tap(find.text('None').first);
    await tester.tap(find.text('Vanilla'));
    await tester.tap(find.text('None').last);
    await tester.tap(find.text('Fan Out Update'));
    await tester.tap(find.text('Fan In Update'));
    await tester.tap(runButton);
    await tester.pump();
    expect(find.text('Running Fan Out Update on Vanilla...'), findsOneWidget);
    await tester.tap(find.text('GetX'));
    await tester.pump();

    expect(await finishRun(), {0.0, 0.5});
    expect(runs.lastEnvironment.value!.frameworks, ['Vanilla']);
    expect(runs.results.keys, ['Fan Out Update', 'Fan In Update']);
    for (final results in runs.results.values) {
      expect(results.map((r) => r.framework), [Framework.vanilla]);
    }

    await tester.tap(runButton);
    await tester.pump();
    expect(await finishRun(), {0.0, 0.25, 0.5, 0.75});
    expect(runs.lastEnvironment.value!.frameworks, ['Vanilla', 'GetX']);
    expect(runs.results['Fan Out Update']!.map((r) => r.framework), [
      Framework.vanilla,
      Framework.getx,
    ]);
    expect(runs.results['Fan In Update']!.map((r) => r.framework), [
      Framework.getx,
      Framework.vanilla,
    ]);
    await tester.pumpWidget(const SizedBox.shrink());
    await Levit.reset(force: true);
  });
}
