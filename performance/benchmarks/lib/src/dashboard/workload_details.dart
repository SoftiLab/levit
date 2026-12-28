import 'dart:math' as math;

import 'package:levit_flutter/levit_flutter.dart';
import 'package:material_ui/material_ui.dart';

import '../harness/benchmark.dart';
import '../reporting/benchmark_result.dart';
import 'benchmark_controller.dart';
import 'dashboard_theme.dart';
import 'sample_plot.dart';
import 'timings.dart';

/// Everything known about one workload, shown inside its open row.
class WorkloadDetails extends LView<AppBenchmarkController> {
  const WorkloadDetails({
    super.key,
    required this.benchmark,
    required this.metric,
    required this.narrow,
  });

  final Benchmark benchmark;
  final TimingMetric metric;
  final bool narrow;

  @override
  Widget buildView(BuildContext context, AppBenchmarkController controller) {
    final colors = SheetColors.of(context);
    final text = Theme.of(context).textTheme;
    final results = controller.results[benchmark.name] ?? const [];
    final comparison = Comparison(results, metric);
    final failures = results.where((result) => !result.success);
    return Container(
      color: colors.plane,
      padding: EdgeInsets.fromLTRB(narrow ? 16 : 56, 16, narrow ? 16 : 44, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(benchmark.description, style: text.bodyMedium),
          if (benchmark.comparisonNote case final note?)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(note, style: text.bodySmall),
            ),
          for (final failure in failures) _Failure(failure),
          if (comparison.timings.isNotEmpty) ...[
            const SizedBox(height: 20),
            Text(
              benchmark.isUI
                  ? metric.description
                  : 'Wall time of the completed work',
              style: text.titleSmall,
            ),
            Text(
              'Every sample, with the median as the tall bar',
              style: text.bodySmall,
            ),
            const SizedBox(height: 8),
            SamplePlot(comparison.timings, narrow: narrow),
            const SizedBox(height: 16),
            _StatisticsTable(comparison.timings),
          ],
        ],
      ),
    );
  }
}

class _Failure extends StatelessWidget {
  const _Failure(this.result);

  final BenchmarkResult result;

  @override
  Widget build(BuildContext context) {
    final colors = SheetColors.of(context);
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Icon(Icons.error_outline_rounded, size: 20, color: colors.error),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${result.displayLabel} failed: '
                  '${result.error?.split('\n').first ?? 'unknown error'}',
                  style: text.titleSmall,
                ),
                Text(
                  '${result.statusAssessment} Copy the results for the full '
                  'error.',
                  style: text.bodySmall,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StatisticsTable extends StatelessWidget {
  const _StatisticsTable(this.timings);

  final List<Timings> timings;

  static String _roundRange(Timings timing) {
    final medians = timing.roundMedians;
    if (medians.length < 2) return '–';
    return '${formatMicros(medians.reduce(math.min))} to '
        '${formatMicros(medians.reduce(math.max))}';
  }

  @override
  Widget build(BuildContext context) {
    final colors = SheetColors.of(context);
    final text = Theme.of(context).textTheme;
    final showRebuilds = timings.any((timing) => timing.rebuilds != null);
    Widget cell(String value, TextStyle? style, {bool isName = false}) =>
        Padding(
          padding: EdgeInsets.fromLTRB(isName ? 0 : 20, 7, 0, 7),
          child: Text(
            value,
            textAlign: isName ? TextAlign.start : TextAlign.end,
            style: style?.copyWith(fontFeatures: tabularFigures),
          ),
        );
    return SingleChildScrollView(
      // Without a key it would restore the scroll offset of the sheet itself.
      key: PageStorageKey(timings.first.result.benchmarkName),
      scrollDirection: Axis.horizontal,
      child: Table(
        defaultColumnWidth: const IntrinsicColumnWidth(),
        border: TableBorder(horizontalInside: BorderSide(color: colors.line)),
        children: [
          TableRow(
            children: [
              for (final (index, title) in [
                'Implementation',
                'Median',
                'Median by round',
                'p95',
                'Mean',
                'Fastest',
                'Slowest',
                'Std dev',
                'Samples',
                if (showRebuilds) 'Rebuilds per update',
              ].indexed)
                cell(title, text.bodySmall, isName: index == 0),
            ],
          ),
          for (final timing in timings)
            TableRow(
              children: [
                cell(timing.result.displayLabel, text.titleSmall, isName: true),
                cell(formatMicros(timing.median), text.titleSmall),
                cell(_roundRange(timing), text.bodyMedium),
                for (final value in [
                  timing.p95,
                  timing.mean,
                  timing.min,
                  timing.max,
                  timing.stdDev,
                ])
                  cell(formatMicros(value), text.bodyMedium),
                cell('${timing.samples.length}', text.bodyMedium),
                if (showRebuilds)
                  cell('${timing.rebuilds ?? '–'}', text.bodyMedium),
              ],
            ),
        ],
      ),
    );
  }
}
