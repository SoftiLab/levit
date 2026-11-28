import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:gap/gap.dart';

import '../benchmark_engine.dart';
import '../controllers/benchmark_controller.dart';

class BenchmarkResultCard extends StatelessWidget {
  const BenchmarkResultCard(this.group, {super.key});

  final BenchmarkResultGroup group;

  @override
  Widget build(BuildContext context) {
    final benchmark = group.benchmark;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(benchmark.name, style: Theme.of(context).textTheme.headlineSmall),
        Text(
          benchmark.description,
          style: Theme.of(context).textTheme.bodySmall,
        ),
        Text(
          '${benchmark.classification.label}${benchmark.comparisonNote == null ? '' : ' • ${benchmark.comparisonNote}'}',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: Colors.grey.shade700,
            fontStyle: FontStyle.italic,
          ),
        ),
        Text(group.entries.first.measurement),
        const Gap(16),
        AspectRatio(aspectRatio: 2, child: _buildChart()),
        const Gap(16),
        for (final result in group.entries)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              [
                '${result.displayLabel}: ${result.statusDescription}',
                if (result.error case final error?)
                  'Details: ${error.split('\n').first}',
              ].join('\n'),
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
        const Gap(32),
      ],
    );
  }

  Widget _buildChart() {
    final sorted = group.ranked;
    final maxY = group.chartMaximum;
    return BarChart(
      BarChartData(
        alignment: BarChartAlignment.spaceAround,
        maxY: maxY,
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
                color: res.success ? _getColor(res.framework) : Colors.red,
                width: 20,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(4),
                ),
                backDrawRodData: BackgroundBarChartRodData(
                  show: true,
                  toY: maxY,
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
