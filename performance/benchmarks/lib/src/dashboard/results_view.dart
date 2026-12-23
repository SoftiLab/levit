import 'package:fl_chart/fl_chart.dart';
import 'package:gap/gap.dart';
import 'package:levit_flutter/levit_flutter.dart';
import 'package:material_ui/material_ui.dart';

import '../harness/benchmark.dart';
import '../reporting/benchmark_result.dart';
import 'benchmark_controller.dart';

class BenchmarkResultsView extends StatelessWidget {
  final AppBenchmarkController controller;

  /// Shows run progress here when the selection panel is closed in a drawer.
  final bool showProgress;

  const BenchmarkResultsView({
    required this.controller,
    this.showProgress = false,
  });

  @override
  Widget build(BuildContext context) {
    return LWatch(() {
      // Active Benchmark Overlay
      if (controller.activeBenchmarkWidget.value != null) {
        return Stack(
          fit: StackFit.expand,
          children: [
            // Keep unrelated animations out of measured frames.
            const ColoredBox(color: Colors.white),
            // The actual widget
            Positioned.fill(
              child: Builder(builder: controller.activeBenchmarkWidget.value!),
            ),
            // Label
            const Positioned(
              top: 20,
              left: 20,
              child: Material(
                color: Colors.transparent,
                child: Text(
                  "Running UI Benchmark...",
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                    color: Colors.red,
                  ),
                ),
              ),
            ),
          ],
        );
      }

      if (controller.results.isEmpty && !controller.isRunning.value) {
        return const Center(child: Text('Press Run to start benchmarks.'));
      }

      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (showProgress && controller.isRunning.value) ...[
            LinearProgressIndicator(value: controller.progress.value),
            const Gap(8),
            Text(controller.currentStatus.value),
            const Gap(16),
          ],
          ...controller.availableBenchmarks.map((bench) {
            final results = controller.results[bench.name] ?? [];
            if (results.isEmpty) return const SizedBox.shrink();

            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  bench.name,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                Text(
                  bench.description,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                Text(
                  '${bench.classification.label}${bench.comparisonNote == null ? '' : ' • ${bench.comparisonNote}'}',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Colors.grey.shade700,
                    fontStyle: FontStyle.italic,
                  ),
                ),
                Text(results.first.measurement),
                const Gap(16),
                // Chart
                AspectRatio(
                  aspectRatio: 2, // Widescreen chart
                  child: _buildChart(results),
                ),
                const Gap(16),
                for (final result in results)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      '${result.displayLabel}: ${result.statusDescription}'
                      '${result.error == null ? '' : '\nDetails: ${result.error!.split('\n').first}'}',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ),
                const Gap(32),
              ],
            );
          }),
        ],
      );
    });
  }

  Widget _buildChart(List<BenchmarkResult> results) {
    if (results.isEmpty) return const SizedBox.shrink();

    final sorted = List<BenchmarkResult>.from(results)
      ..sort((a, b) => a.durationMs.compareTo(b.durationMs));

    final maxDuration = sorted.last.durationMs;
    final maxY = maxDuration == 0 ? 1.0 : maxDuration * 1.2;

    return BarChart(
      BarChartData(
        alignment: BarChartAlignment.spaceAround,
        maxY: maxY.toDouble(),
        titlesData: FlTitlesData(
          show: true,
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              getTitlesWidget: (value, meta) {
                if (value.toInt() >= 0 && value.toInt() < sorted.length) {
                  return Padding(
                    padding: const EdgeInsets.only(top: 8.0),
                    child: Text(
                      sorted[value.toInt()].displayLabel,
                      style: const TextStyle(fontSize: 10),
                    ),
                  );
                }
                return const Text('');
              },
            ),
          ),
          leftTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: true, reservedSize: 40),
          ),
          topTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          rightTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
        ),
        gridData: const FlGridData(show: true),
        borderData: FlBorderData(show: false),
        barGroups: sorted.asMap().entries.map((entry) {
          final index = entry.key;
          final res = entry.value;
          return BarChartGroupData(
            x: index,
            barRods: [
              BarChartRodData(
                toY: res.durationMs,
                color: res.success
                    ? _getColor(res.framework)
                    : Colors.red, // Red on error
                width: 20,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(4),
                ),
                backDrawRodData: BackgroundBarChartRodData(
                  show: true,
                  toY: maxY.toDouble(),
                  color: Colors.grey.withValues(alpha: 0.1),
                ),
              ),
            ],
            showingTooltipIndicators: [0],
          );
        }).toList(),
        barTouchData: BarTouchData(
          enabled: false,
          touchTooltipData: BarTouchTooltipData(
            getTooltipColor: (_) => Colors.transparent,
            tooltipPadding: EdgeInsets.zero,
            tooltipMargin: 8,
            getTooltipItem: (group, groupIndex, rod, rodIndex) {
              return BarTooltipItem(
                '${rod.toY.toStringAsFixed(3)}ms',
                const TextStyle(
                  color: Colors.black,
                  fontWeight: FontWeight.bold,
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Color _getColor(Framework fw) {
    return switch (fw) {
      Framework.levit => Colors.blue,
      Framework.vanilla => Colors.grey,
      Framework.getx => Colors.purple,
      Framework.bloc => Colors.red,
      Framework.riverpod => Colors.teal,
    };
  }
}
