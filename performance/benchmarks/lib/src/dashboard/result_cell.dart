import 'package:material_ui/material_ui.dart';

import '../harness/benchmark.dart';
import 'benchmark_controller.dart';
import 'dashboard_theme.dart';
import 'timings.dart';

/// Where a workload meets a framework: its place in the run, then its median.
class ResultCell extends StatelessWidget {
  const ResultCell({
    super.key,
    required this.state,
    required this.framework,
    required this.comparison,
    required this.ranked,
    required this.height,
  });

  final CellState state;
  final Framework framework;
  final Comparison comparison;

  /// Whether to relate the median to the fastest one in the row.
  final bool ranked;
  final double height;

  @override
  Widget build(BuildContext context) {
    final colors = SheetColors.of(context);
    final text = Theme.of(context).textTheme;
    final timing = comparison[framework];
    final ratio = timing == null || !ranked
        ? null
        : comparison.ratioLabel(timing);

    final (Color? fill, Widget? child, String label) = switch (state) {
      CellState.excluded => (null, null, 'not included'),
      CellState.planned => (null, _Dot(colors.line), 'not measured'),
      CellState.queued => (
        null,
        Text('Queued', style: text.labelSmall),
        'queued',
      ),
      CellState.running => (
        colors.ink,
        Text('Running', style: text.labelMedium!.copyWith(color: colors.sheet)),
        'running',
      ),
      CellState.failed => (
        null,
        Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 4,
          children: [
            Icon(Icons.error_outline_rounded, size: 16, color: colors.error),
            Text(
              'Failed',
              style: text.labelMedium!.copyWith(color: colors.error),
            ),
          ],
        ),
        'failed',
      ),
      CellState.measured when timing == null => (
        null,
        Text('No frames', style: text.labelSmall),
        'no frame timings',
      ),
      CellState.measured => (
        ratio == null ? null : colors.heat[comparison.heat(timing!)],
        _Median(timing!, ratio),
        [formatMicros(timing.median), ?ratio].join(', '),
      ),
    };

    return Semantics(
      label: '${framework.label}: $label',
      excludeSemantics: true,
      child: Container(
        height: height,
        margin: const EdgeInsets.all(1),
        padding: const EdgeInsets.symmetric(horizontal: 3),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(4),
        ),
        child: child == null
            ? null
            : FittedBox(fit: BoxFit.scaleDown, child: child),
      ),
    );
  }
}

class _Median extends StatelessWidget {
  const _Median(this.timing, this.ratio);

  final Timings timing;
  final String? ratio;

  @override
  Widget build(BuildContext context) {
    final colors = SheetColors.of(context);
    final text = Theme.of(context).textTheme;
    final (value, unit) = splitMicros(timing.median);
    final fastest = ratio == 'fastest';
    final small = text.labelSmall!.copyWith(
      color: colors.inkOnHeat,
      fontWeight: fastest ? FontWeight.w700 : null,
      fontFeatures: tabularFigures,
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text.rich(
          TextSpan(
            text: value,
            children: [TextSpan(text: ' $unit', style: small)],
          ),
          style: text.titleMedium!.copyWith(
            fontWeight: fastest ? FontWeight.w700 : FontWeight.w500,
            fontFeatures: tabularFigures,
          ),
        ),
        if (ratio case final ratio?) Text(ratio, style: small),
      ],
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot(this.color);

  final Color color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    child: const SizedBox.square(dimension: 8),
  );
}
