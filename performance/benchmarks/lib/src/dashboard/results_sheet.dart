import 'package:flutter/foundation.dart';
import 'package:levit_flutter/levit_flutter.dart';
import 'package:material_ui/material_ui.dart';

import '../harness/benchmark.dart';
import 'benchmark_controller.dart';
import 'dashboard_theme.dart';
import 'result_cell.dart';
import 'select_box.dart';
import 'sheet_footer.dart';
import 'timings.dart';
import 'workload_details.dart';

/// Column widths shared by the pinned header and every row.
class SheetLayout {
  const SheetLayout({required this.narrow, required this.cellWidth});

  factory SheetLayout.forWidth(double width, {required bool narrow}) =>
      SheetLayout(
        narrow: narrow,
        cellWidth: narrow
            ? (width - 2 * edge) / Framework.values.length
            : ((width - selectWidth - chevronWidth - 260) /
                      Framework.values.length)
                  .clamp(84.0, 128.0),
      );

  static const edge = 12.0;
  static const selectWidth = 56.0;
  static const chevronWidth = 44.0;
  static const maxWidth = 1440.0;

  final bool narrow;
  final double cellWidth;
}

/// One table that plans a run, shows it filling in, and holds its results:
/// workloads are rows and frameworks are columns.
class ResultsSheet extends LView<AppBenchmarkController> {
  const ResultsSheet({super.key, required this.narrow});

  final bool narrow;

  @override
  bool get autoWatch => false;

  @override
  Widget buildView(BuildContext context, AppBenchmarkController controller) {
    final (ui, logic) = (
      controller.availableBenchmarks.where((b) => b.isUI).toList(),
      controller.availableBenchmarks.where((b) => !b.isUI).toList(),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.clamp(0.0, SheetLayout.maxWidth);
        final margin = (constraints.maxWidth - width) / 2;
        final layout = SheetLayout.forWidth(width, narrow: narrow);
        return Column(
          children: [
            Padding(
              padding: EdgeInsets.symmetric(horizontal: margin),
              child: _FrameworkHeader(layout),
            ),
            const Divider(height: 1, thickness: 1),
            Expanded(
              child: ListView(
                // Restores the scroll offset after the measurement stage.
                key: const PageStorageKey('results sheet'),
                padding: EdgeInsets.fromLTRB(
                  margin,
                  0,
                  margin,
                  MediaQuery.paddingOf(context).bottom + 24,
                ),
                children: [
                  if (kDebugMode) const _DebugNotice(),
                  _SectionHeader('Logic', logic, layout),
                  for (final benchmark in logic)
                    _WorkloadRow(benchmark, layout),
                  _SectionHeader('UI', ui, layout, hasMetrics: true),
                  for (final benchmark in ui) _WorkloadRow(benchmark, layout),
                  SheetFooter(narrow: narrow),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _FrameworkHeader extends LView<AppBenchmarkController> {
  const _FrameworkHeader(this.layout);

  final SheetLayout layout;

  @override
  Widget buildView(BuildContext context, AppBenchmarkController controller) {
    final cells = [
      for (final framework in Framework.values)
        SizedBox(
          width: layout.cellWidth,
          child: _FrameworkToggle(
            framework,
            selected: controller.selectedFrameworks.contains(framework),
            onTap: () => controller.toggleFramework(framework),
            stacked: layout.narrow,
          ),
        ),
    ];
    if (layout.narrow) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: SheetLayout.edge),
        child: Row(children: cells),
      );
    }
    return Row(
      children: [
        const SizedBox(width: SheetLayout.selectWidth),
        Expanded(
          child: Text(
            'Workload',
            style: Theme.of(context).textTheme.labelMedium,
          ),
        ),
        ...cells,
        const SizedBox(width: SheetLayout.chevronWidth),
      ],
    );
  }
}

class _FrameworkToggle extends StatelessWidget {
  const _FrameworkToggle(
    this.framework, {
    required this.selected,
    required this.onTap,
    required this.stacked,
  });

  final Framework framework;
  final bool selected;
  final VoidCallback onTap;
  final bool stacked;

  @override
  Widget build(BuildContext context) {
    final colors = SheetColors.of(context);
    final label = Text(
      framework.label,
      maxLines: 1,
      style: Theme.of(context).textTheme.labelMedium!.copyWith(
        color: selected ? colors.ink : colors.inkMuted,
      ),
    );
    return Semantics(
      checked: selected,
      button: true,
      child: InkWell(
        onTap: onTap,
        child: Container(
          height: stacked ? 56 : 48,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                width: 3,
                color: framework == Framework.levit
                    ? colors.levit
                    : Colors.transparent,
              ),
            ),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Flex(
              direction: stacked ? Axis.vertical : Axis.horizontal,
              spacing: stacked ? 3 : 7,
              children: [SelectBox(selected), label],
            ),
          ),
        ),
      ),
    );
  }
}

class _SectionHeader extends LView<AppBenchmarkController> {
  const _SectionHeader(
    this.title,
    this.group,
    this.layout, {
    this.hasMetrics = false,
  });

  final String title;
  final List<Benchmark> group;
  final SheetLayout layout;
  final bool hasMetrics;

  @override
  Widget buildView(BuildContext context, AppBenchmarkController controller) {
    final colors = SheetColors.of(context);
    final selected = group.where(controller.selectedBenchmarks.contains).length;
    final value = selected == 0
        ? false
        : selected == group.length
        ? true
        : null;
    final showMetrics =
        hasMetrics && group.any((b) => controller.results[b.name] != null);
    return ColoredBox(
      color: colors.plane,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Row(
          children: [
            Semantics(
              checked: value ?? false,
              mixed: value == null,
              button: true,
              label: 'Select all $title workloads',
              excludeSemantics: true,
              onTap: () => controller.toggleGroup(group),
              child: InkWell(
                onTap: () => controller.toggleGroup(group),
                child: Row(
                  children: [
                    SizedBox(
                      width: SheetLayout.selectWidth,
                      height: 44,
                      child: Center(child: SelectBox(value)),
                    ),
                    Text(title, style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(width: 16),
                  ],
                ),
              ),
            ),
            Expanded(
              child: Align(
                alignment: Alignment.centerRight,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    children: [
                      if (showMetrics)
                        for (final metric in TimingMetric.values)
                          _MetricOption(
                            metric,
                            selected: controller.uiMetric.value == metric,
                            onTap: () => controller.uiMetric.value = metric,
                          ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: SheetLayout.edge),
          ],
        ),
      ),
    );
  }
}

class _MetricOption extends StatelessWidget {
  const _MetricOption(
    this.metric, {
    required this.selected,
    required this.onTap,
  });

  final TimingMetric metric;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = SheetColors.of(context);
    return Semantics(
      selected: selected,
      button: true,
      child: Tooltip(
        message: metric.description,
        child: InkWell(
          onTap: onTap,
          child: Container(
            height: 44,
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  width: 2,
                  color: selected ? colors.ink : Colors.transparent,
                ),
              ),
            ),
            child: Text(
              metric.label,
              style: Theme.of(context).textTheme.labelMedium!.copyWith(
                color: selected ? colors.ink : colors.inkMuted,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _WorkloadRow extends LView<AppBenchmarkController> {
  const _WorkloadRow(this.benchmark, this.layout);

  final Benchmark benchmark;
  final SheetLayout layout;

  @override
  Widget buildView(BuildContext context, AppBenchmarkController controller) {
    final expanded = controller.expandedBenchmark.value == benchmark;
    final metric = benchmark.isUI
        ? controller.uiMetric.value
        : TimingMetric.wall;
    final comparison = Comparison(
      controller.results[benchmark.name] ?? const [],
      metric,
    );
    // A feature demo runs different work per framework. Frame end snaps to the
    // display's refresh interval, so one missed frame looks like a 2x gap.
    final ranked =
        benchmark.classification != BenchmarkClassification.featureDemo &&
        !(benchmark.isUI && metric == TimingMetric.wall) &&
        controller.isSettled(benchmark);

    // On a phone, the cells take a line of their own that needs its full height
    // only for results and for the step in progress.
    final compact =
        layout.narrow &&
        controller.results[benchmark.name] == null &&
        !Framework.values.any(
          (f) => controller.cellState(benchmark, f) == CellState.running,
        );

    final select = _RowSelect(
      benchmark,
      selected: controller.selectedBenchmarks.contains(benchmark),
      onTap: () => controller.toggleBenchmark(benchmark),
    );
    final active = _isActive(controller);
    final name = _RowName(benchmark, muted: !active);
    final cells = [
      for (final framework in Framework.values)
        SizedBox(
          width: layout.cellWidth,
          child: ResultCell(
            state: controller.cellState(benchmark, framework),
            framework: framework,
            comparison: comparison,
            ranked: ranked,
            height: compact ? 24 : 48,
          ),
        ),
    ];
    final chevron = SizedBox(
      width: SheetLayout.chevronWidth,
      child: Icon(
        expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
        size: 22,
        color: SheetColors.of(context).inkMuted,
      ),
    );

    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: Theme.of(context).dividerColor),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            button: true,
            expanded: expanded,
            child: InkWell(
              onTap: () => controller.toggleExpanded(benchmark),
              child: layout.narrow
                  ? Column(
                      children: [
                        Row(
                          children: [
                            select,
                            Expanded(child: name),
                            chevron,
                          ],
                        ),
                        if (active)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(
                              SheetLayout.edge,
                              0,
                              SheetLayout.edge,
                              10,
                            ),
                            child: Row(children: cells),
                          ),
                      ],
                    )
                  : Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          select,
                          Expanded(child: name),
                          ...cells,
                          chevron,
                        ],
                      ),
                    ),
            ),
          ),
          if (expanded)
            WorkloadDetails(
              benchmark: benchmark,
              metric: metric,
              narrow: layout.narrow,
            ),
        ],
      ),
    );
  }

  bool _isActive(AppBenchmarkController controller) =>
      controller.results[benchmark.name] != null ||
      Framework.values.any(
        (f) => controller.cellState(benchmark, f) != CellState.excluded,
      );
}

class _RowSelect extends StatelessWidget {
  const _RowSelect(
    this.benchmark, {
    required this.selected,
    required this.onTap,
  });

  final Benchmark benchmark;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      checked: selected,
      button: true,
      label: 'Include ${benchmark.title}',
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          width: SheetLayout.selectWidth,
          height: 48,
          child: Center(child: SelectBox(selected)),
        ),
      ),
    );
  }
}

class _RowName extends StatelessWidget {
  const _RowName(this.benchmark, {required this.muted});

  final Benchmark benchmark;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            benchmark.title,
            style: muted
                ? text.titleSmall!.copyWith(
                    color: SheetColors.of(context).inkMuted,
                  )
                : text.titleSmall,
          ),
          if (benchmark.classification != BenchmarkClassification.comparative)
            Text(
              benchmark.classification == BenchmarkClassification.featureDemo
                  ? 'Feature demo, not ranked'
                  : benchmark.classification.label,
              style: text.bodySmall,
            ),
        ],
      ),
    );
  }
}

class _DebugNotice extends StatelessWidget {
  const _DebugNotice();

  @override
  Widget build(BuildContext context) {
    final colors = SheetColors.of(context);
    return Container(
      color: colors.notice,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
      child: Text(
        'Debug build: these timings do not represent release performance. '
        'Use flutter run --release to compare frameworks.',
        style: Theme.of(
          context,
        ).textTheme.bodySmall!.copyWith(color: colors.ink),
      ),
    );
  }
}
