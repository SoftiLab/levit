import 'dart:convert';

import 'package:benchmarks/src/harness/benchmark.dart';
import 'package:benchmarks/src/harness/benchmark_config.dart';
import 'package:benchmarks/src/reporting/benchmark_reporter.dart';
import 'package:benchmarks/src/reporting/benchmark_result.dart';
import 'package:benchmarks/src/workloads/logic/batch_benchmark.dart';
import 'package:benchmarks/src/workloads/logic/fan_in.dart';
import 'package:benchmarks/src/workloads/logic/fan_out.dart';
import 'package:benchmarks/src/workloads/logic/fan_out_listeners.dart';
import 'package:benchmarks/src/workloads/logic/fan_out_work.dart';
import 'package:benchmarks/src/workloads/logic/rapid_mutation.dart';
import 'package:benchmarks/src/workloads/logic/scoped_di.dart';
import 'package:benchmarks/src/workloads/ui/animated_state.dart';
import 'package:benchmarks/src/workloads/ui/deep_tree.dart';
import 'package:benchmarks/src/workloads/ui/dynamic_grid.dart';
import 'package:benchmarks/src/workloads/ui/large_list.dart';
import 'package:benchmarks/src/workloads/ui/rendered_value.dart';
import 'package:benchmarks/src/workloads/ui/selective_list.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  setUpAll(BenchmarkConfig.useTestProfile);
  tearDownAll(BenchmarkConfig.useProductionProfile);

  for (final framework in Framework.values) {
    test('${framework.label}: fan-in delivers before verification', () async {
      final work = FanInBenchmark().createImplementation(framework);
      await work.setup();
      try {
        for (var i = 1; i <= 3; i++) {
          await work.run();
          final updates = i * BenchmarkConfig.fanInUpdates;
          expect(
            (work as dynamic).observed.value,
            BenchmarkConfig.fanInInputs + updates,
          );
          expect((work as dynamic).observed.count, updates);
          await work.verify();
          expect((work as dynamic).observed.count, updates);
        }
      } finally {
        await work.teardown();
      }
    });

    for (final benchmark in [FanOutListenersBenchmark(), FanOutBenchmark()]) {
      test('${framework.label}: every consumer of ${benchmark.name} '
          'completes inside run', () async {
        final work = benchmark.createImplementation(framework) as FanOutWork;
        await work.setup();
        try {
          for (var iteration = 1; iteration <= 3; iteration++) {
            await work.run();
            final updates = iteration * BenchmarkConfig.fanOutUpdates;
            // These are captured consumer values, not reads of lazy producers.
            expect(
              work.lastValues,
              List.generate(
                BenchmarkConfig.fanOutDependents,
                (i) => updates + i,
              ),
            );
            expect(work.deliveries, everyElement(updates));
            await work.verify();
          }
        } finally {
          await work.teardown();
        }
      });
    }

    testWidgets('${framework.label}: a selective update rebuilds one row', (
      tester,
    ) async {
      final work = SelectiveListBenchmark().createImplementation(framework);
      await work.setup();
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: Builder(builder: work.build)),
          ),
        );
        final mounted = work.rebuilds;
        expect(mounted, greaterThan(8));
        for (var update = 1; update <= 10; update++) {
          await work.run();
          await tester.pump();
          await work.verify();
          expect(find.text('Item ${update % 8}: $update'), findsOneWidget);
        }
        expect(work.rebuilds - mounted, 10);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await work.teardown();
      }
    });

    test(
      '${framework.label}: mutation stream is fully delivered before return',
      () async {
        final work = RapidMutationBenchmark().createImplementation(framework);
        await work.setup();
        try {
          for (var iteration = 1; iteration <= 2; iteration++) {
            await work.run();
            final expected =
                iteration * BenchmarkConfig.rapidMutationIterations;
            expect((work as dynamic).observed.value, expected);
            expect((work as dynamic).observed.count, expected);
            await work.verify();
          }
        } finally {
          await work.teardown();
        }
      },
    );

    test(
      '${framework.label}: batch aggregate is consumed before verification',
      () async {
        final work = BatchVsUnBatchedBenchmark().createImplementation(
          framework,
        );
        await work.setup();
        try {
          await work.run();
          expect(
            (work as dynamic).observedSum,
            BenchmarkConfig.batchIterations,
          );
          await work.verify();
        } finally {
          await work.teardown();
        }
      },
    );

    testWidgets('${framework.label}: grid replaces keyed elements', (
      tester,
    ) async {
      final work = DynamicGridBenchmark().createImplementation(framework);
      await work.setup();
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: Builder(builder: work.build)),
          ),
        );
        expect(find.byKey(const ValueKey(0)), findsOneWidget);
        for (var i = 1; i <= 3; i++) {
          await work.run();
          await tester.pump();
          await work.verify();
          expect(find.byKey(ValueKey((i - 1) * 50)), findsNothing);
          expect(find.byKey(ValueKey(i * 50)), findsOneWidget);
        }
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        expect((work as dynamic).mountedItems, isEmpty);
        await work.teardown();
      }
    });

    testWidgets('${framework.label}: list mutation changes visible text', (
      tester,
    ) async {
      final work = LargeListBenchmark().createImplementation(framework);
      await work.setup();
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: Builder(builder: work.build)),
          ),
        );
        final mounted = work.rebuilds;
        await work.run();
        await tester.pump();
        await work.verify();
        expect(find.text('Updated 0 #1'), findsOneWidget);
        expect(work.rebuilds, 2 * mounted);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await work.teardown();
      }
    });

    testWidgets(
      '${framework.label}: leaf and progress fixtures actually render updates',
      (tester) async {
        for (final benchmark in [
          DeepTreeBenchmark(),
          AnimatedStateBenchmark(),
        ]) {
          final work =
              benchmark.createImplementation(framework) as RenderedValueWork;
          await work.setup();
          try {
            await tester.pumpWidget(
              MaterialApp(
                home: Scaffold(body: Builder(builder: work.build)),
              ),
            );
            await work.run();
            // The state has changed, but no frame has shown it yet.
            await expectLater(work.verify(), throwsStateError);
            await tester.pump();
            await work.verify();
            expect(work.rebuilds, 2);
            if (benchmark is DeepTreeBenchmark) {
              expect(find.text('Value: 1'), findsOneWidget);
            } else {
              expect(
                tester
                    .widget<FractionallySizedBox>(
                      find.byType(FractionallySizedBox),
                    )
                    .widthFactor,
                1 / 120,
              );
            }
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
            await work.teardown();
          }
        }
      },
    );
  }

  test(
    'report names actual primitives and separates frame timing from wall time',
    () {
      expect(FanOutBenchmark().implementationLabel(Framework.bloc), 'BLoC');
      expect(
        ScopedDIBenchmark().implementationLabel(Framework.bloc),
        'Custom map (substitute)',
      );
      final result = BenchmarkResult(
        framework: Framework.bloc,
        implementationLabel: 'Custom map (substitute)',
        benchmarkName: 'fixture',
        classification: BenchmarkClassification.approximate,
        samplesMicros: [7000, 9000],
        frameTimings: [
          {
            'updateUs': 5,
            'rebuilds': 1,
            'buildUs': 100,
            'rasterUs': 200,
            'totalUs': 800,
          },
          {
            'updateUs': 7,
            'rebuilds': 1,
            'buildUs': 300,
            'rasterUs': 400,
            'totalUs': 1000,
          },
        ],
        measurement: 'Update to frame end',
        warmupIterations: 1,
      );
      final results = {
        'fixture': [
          result,
          BenchmarkResult(
            framework: Framework.levit,
            benchmarkName: 'fixture',
            classification: BenchmarkClassification.approximate,
            samplesMicros: const [],
            warmupIterations: 1,
            success: false,
            error: 'cleanup | failed\nstack trace',
          ),
        ],
      };
      final report = BenchmarkReporter.generateMarkdownReport(results: results);
      expect(report, contains('Custom map (substitute)'));
      expect(report, isNot(contains('| BLoC |')));
      expect(report, contains('Update to frame end'));
      expect(
        report,
        contains(
          '| Custom map (substitute) | 5 | 7 | 100 | 300 | 200 | 400 | 1 | 2 |',
        ),
      );
      expect(report, contains('OK — ${result.statusAssessment}'));
      expect(
        report,
        contains('Error — ${results['fixture']!.last.statusAssessment}'),
      );
      expect(report, contains(r'cleanup \| failed<br>stack trace'));
      final console = BenchmarkReporter.generateConsoleReport(results: results);
      expect(console, contains(result.statusDescription));
      expect(console, contains('Details: cleanup | failed'));
      final raw = jsonDecode(
        BenchmarkReporter.generateJsonReport(results: results),
      );
      expect(raw['methodologyVersion'], 6);
      expect(raw['results'][0]['samplesMicros'], [7000, 9000]);
      expect(raw['results'][0]['frameTimings'], result.frameTimings);
      expect(raw['results'][0]['statusAssessment'], result.statusAssessment);
      expect(raw['results'][1]['error'], 'cleanup | failed\nstack trace');
    },
  );
}
