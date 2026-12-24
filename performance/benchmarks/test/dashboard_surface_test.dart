import 'package:benchmarks/main.dart';
import 'package:benchmarks/src/dashboard/benchmark_controller.dart';
import 'package:benchmarks/src/dashboard/run_bar.dart';
import 'package:benchmarks/src/dashboard/timings.dart';
import 'package:benchmarks/src/harness/benchmark.dart';
import 'package:benchmarks/src/reporting/benchmark_result.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter/levit_flutter.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late AppBenchmarkController controller;

  Future<void> pumpApp(WidgetTester tester, Size size) async {
    Levit.enableAutoLinking();
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      BenchmarkApp(onControllerReady: (value) => controller = value),
    );
    await tester.pumpAndSettle();
  }

  Future<void> unmountApp(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await Levit.reset(force: true);
  }

  Benchmark workload(String title) =>
      controller.availableBenchmarks.singleWhere((b) => b.name == title);

  BenchmarkResult result(
    Benchmark benchmark,
    Framework framework,
    List<int> samples, {
    List<Map<String, int>> frames = const [],
    int rounds = 1,
    String? error,
  }) => BenchmarkResult(
    framework: framework,
    benchmarkName: benchmark.name,
    classification: benchmark.classification,
    samplesMicros: samples,
    frameTimings: frames,
    warmupIterations: 1,
    rounds: rounds,
    success: error == null,
    error: error,
  );

  testWidgets('the app opens ready to run without a controller callback', (
    tester,
  ) async {
    Levit.enableAutoLinking();
    await tester.pumpWidget(const BenchmarkApp());
    await tester.pumpAndSettle();
    expect(
      find.text('14 workloads × 5 frameworks, 50 samples each'),
      findsOneWidget,
    );
    expect(find.text('Rapid State Mutation'), findsOneWidget);
    await unmountApp(tester);
  });

  testWidgets('the measuring stage replaces the sheet below the run bar', (
    tester,
  ) async {
    const size = Size(1000, 800);
    await pumpApp(tester, size);
    controller.isRunning.value = true;
    controller.activeBenchmarkWidget.value = (_) => const ColoredBox(
      key: ValueKey('measurement surface'),
      color: Colors.white,
    );
    await tester.pump();

    final surface = tester.getRect(
      find.byKey(const ValueKey('measurement surface')),
    );
    final bar = tester.getRect(find.byType(RunBar));
    expect(surface, Rect.fromLTRB(0, bar.bottom, size.width, size.height));
    expect(find.text('Logic'), findsNothing);
    // A second frame completes zero-length transitions but no real animation.
    await tester.pump(const Duration(milliseconds: 1));
    expect(tester.hasRunningAnimations, isFalse);

    controller.activeBenchmarkWidget.value = null;
    controller.isRunning.value = false;
    await tester.pumpAndSettle();
    expect(find.text('Logic'), findsOneWidget);
    await unmountApp(tester);
  });

  testWidgets('the measuring stage keeps a light theme in dark mode', (
    tester,
  ) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    await pumpApp(tester, const Size(1000, 800));
    expect(
      Theme.of(tester.element(find.byType(RunBar))).brightness,
      Brightness.dark,
    );
    late Brightness measured;
    controller.activeBenchmarkWidget.value = (context) {
      measured = Theme.of(context).brightness;
      return const SizedBox();
    };
    await tester.pump();
    expect(measured, Brightness.light);
    await unmountApp(tester);
  });

  testWidgets('automation status shows without an unusable stop action', (
    tester,
  ) async {
    await pumpApp(tester, const Size(400, 800));
    controller.isRunning.value = true;
    controller.currentStatus.value = 'Profiling a workload';
    await tester.pump();
    expect(find.text('Profiling a workload'), findsOneWidget);
    await tester.tap(find.text('Stop'));
    await tester.pump();
    expect(controller.stopRequested.value, isFalse);
    await unmountApp(tester);
  });

  testWidgets('cells relate each median to the fastest in its row', (
    tester,
  ) async {
    await pumpApp(tester, const Size(1200, 1400));
    final fanOut = workload('Fan Out to Listeners');
    final batch = workload('Batch vs Un-batched');
    for (final benchmark in [fanOut, batch]) {
      controller.results[benchmark.name] = [
        result(benchmark, Framework.vanilla, [100, 100, 100], rounds: 3),
        result(benchmark, Framework.levit, [400, 400, 400], rounds: 3),
      ];
    }
    await tester.pump();
    expect(find.text('400 µs', findRichText: true), findsNWidgets(2));
    // The feature demo has the same medians but is not ranked.
    expect(find.text('fastest'), findsOneWidget);
    expect(find.text('4.0×'), findsOneWidget);
    await unmountApp(tester);
  });

  testWidgets('an open row shows statistics and explains a failure', (
    tester,
  ) async {
    await pumpApp(tester, const Size(1200, 1400));
    final benchmark = controller.availableBenchmarks.first;
    final failure = result(
      benchmark,
      Framework.vanilla,
      [],
      error: 'cleanup failed\n#0 frame',
    );
    controller.results[benchmark.name] = [
      result(benchmark, Framework.levit, [100, 100, 300]),
      failure,
    ];
    await tester.pump();
    expect(find.text('Failed'), findsOneWidget);
    expect(find.text('Std dev'), findsNothing);

    await tester.tap(find.text(benchmark.name));
    await tester.pumpAndSettle();
    expect(find.text(benchmark.description), findsOneWidget);
    expect(find.text('Std dev'), findsOneWidget);
    expect(find.text('167 µs'), findsOneWidget);
    expect(find.text('Vanilla failed: cleanup failed'), findsOneWidget);
    expect(find.textContaining(failure.statusAssessment), findsOneWidget);

    await tester.tap(find.text(benchmark.name));
    await tester.pumpAndSettle();
    expect(find.text('Std dev'), findsNothing);
    await unmountApp(tester);
  });

  testWidgets('UI rows rank build and raster timings but not frame end', (
    tester,
  ) async {
    await pumpApp(tester, const Size(1200, 1400));
    expect(find.text('Raster'), findsNothing);
    final benchmark = controller.availableBenchmarks.firstWhere((b) => b.isUI);
    controller.results[benchmark.name] = [
      for (final (framework, wall, build, raster) in [
        (Framework.vanilla, 8000, 700, 1800),
        (Framework.levit, 16000, 1400, 900),
      ])
        result(
          benchmark,
          framework,
          [wall, wall, wall],
          rounds: 3,
          frames: [
            for (var round = 0; round < 3; round++)
              {
                'updateUs': build ~/ 100,
                'buildUs': build,
                'rasterUs': raster,
                'totalUs': build + raster,
                'rebuilds': 31,
              },
          ],
        ),
    ];
    await tester.pump();
    expect(find.text('700 µs', findRichText: true), findsOneWidget);
    expect(find.text('2.0×'), findsOneWidget);

    await tester.tap(find.text(benchmark.title));
    await tester.pump();
    expect(find.text('Rebuilds per update'), findsOneWidget);
    expect(find.text('31'), findsNWidgets(2));

    await tester.tap(find.text('Update'));
    await tester.pump();
    expect(find.text('14 µs', findRichText: true), findsWidgets);
    await tester.tap(find.text(benchmark.title));

    await tester.tap(find.text('Raster'));
    await tester.pump();
    expect(find.text('900 µs', findRichText: true), findsOneWidget);
    expect(find.text('fastest'), findsOneWidget);

    await tester.tap(find.text('Frame end'));
    await tester.pump();
    expect(find.text('16.0 ms', findRichText: true), findsOneWidget);
    expect(find.text('fastest'), findsNothing);
    expect(find.text('2.0×'), findsNothing);
    await unmountApp(tester);
  });

  testWidgets('statistics open at their first column in a scrolled sheet', (
    tester,
  ) async {
    await pumpApp(tester, const Size(360, 780));
    final benchmark = controller.availableBenchmarks[4];
    controller.results[benchmark.name] = [
      result(benchmark, Framework.levit, [100, 200, 300]),
    ];
    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pumpAndSettle();
    await tester.tap(find.text(benchmark.name));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Implementation')).dx, 16);
    await unmountApp(tester);
  });

  testWidgets('results copy as Markdown or JSON once there are some', (
    tester,
  ) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await pumpApp(tester, const Size(400, 800));
    await tester.tap(find.byTooltip('Copy results'));
    await tester.pumpAndSettle();
    expect(find.text('Copy Markdown report'), findsNothing);

    final benchmark = controller.availableBenchmarks.first;
    controller.results[benchmark.name] = [
      result(benchmark, Framework.levit, [123]),
    ];
    await tester.pump();
    for (final (item, confirmation) in [
      ('Copy Markdown report', 'Markdown report copied'),
      ('Copy JSON with raw samples', 'JSON copied'),
    ]) {
      await tester.tap(find.byTooltip('Copy results'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(item));
      await tester.pumpAndSettle();
      expect(find.text(confirmation), findsOneWidget);
      await tester.pumpAndSettle(const Duration(seconds: 3));
    }
    expect(copied.first, startsWith('# Benchmark Results'));
    expect(copied.last, contains('"samplesMicros"'));
    await unmountApp(tester);
  });

  for (final (name, size) in [
    ('small phone', const Size(320, 568)),
    ('portrait phone', const Size(360, 640)),
    ('landscape phone', const Size(640, 360)),
    ('wide landscape phone', const Size(900, 400)),
    ('desktop window', const Size(800, 600)),
  ]) {
    testWidgets('every control and row is reachable on a $name', (
      tester,
    ) async {
      const systemBar = 24.0;
      tester.view
        ..padding = const FakeViewPadding(top: systemBar, bottom: systemBar)
        ..viewPadding = const FakeViewPadding(
          top: systemBar,
          bottom: systemBar,
        );
      await pumpApp(tester, size);
      final screen = Offset.zero & size;
      for (final label in ['Run', ...Framework.values.map((f) => f.label)]) {
        final rect = tester.getRect(find.text(label));
        expect(screen.contains(rect.topLeft), isTrue, reason: label);
        expect(screen.contains(rect.bottomRight), isTrue, reason: label);
        expect(rect.top, greaterThanOrEqualTo(systemBar), reason: label);
      }

      for (final benchmark in controller.availableBenchmarks) {
        controller.results[benchmark.name] = [
          for (final framework in Framework.values)
            result(benchmark, framework, [
              for (var i = 1; i < 4; i++) i * 1200 * (framework.index + 1),
            ]),
        ];
      }
      final last = controller.availableBenchmarks.last;
      controller.toggleExpanded(last);
      await tester.pump();
      await tester.scrollUntilVisible(
        find.textContaining('Each cell is a median'),
        200,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(tester.takeException(), isNull);
      await unmountApp(tester);
    });
  }

  testWidgets('large text fits the phone layout', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpApp(tester, const Size(360, 780));
    final benchmark = controller.availableBenchmarks.first;
    controller.results[benchmark.name] = [
      for (final framework in Framework.values)
        result(benchmark, framework, [99999 * (framework.index + 1), 7]),
    ];
    controller.toggleExpanded(benchmark);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await unmountApp(tester);
  });
}
