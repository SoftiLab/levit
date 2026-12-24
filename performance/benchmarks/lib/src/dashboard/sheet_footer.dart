import 'package:levit_flutter/levit_flutter.dart';
import 'package:material_ui/material_ui.dart';

import '../reporting/benchmark_environment.dart';
import 'benchmark_controller.dart';
import 'dashboard_theme.dart';
import 'timings.dart';

/// How to read the sheet, and the conditions of the run it shows.
class SheetFooter extends LView<AppBenchmarkController> {
  const SheetFooter({super.key, required this.narrow});

  final bool narrow;

  @override
  Widget buildView(BuildContext context, AppBenchmarkController controller) {
    final text = Theme.of(context).textTheme;
    final environment = controller.lastEnvironment.value;
    return Padding(
      padding: EdgeInsets.fromLTRB(narrow ? 16 : 20, 20, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 10,
        children: [
          const _HeatLegend(),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Text(
              'Each cell is a median. Its multiple compares it with the '
              'fastest median in the same row, and ~ means that the fastest '
              'did not lead in every round. Approximate rows are directional, '
              'and no row ranks frameworks overall.',
              style: text.bodySmall,
            ),
          ),
          if (environment != null)
            Text(_conditions(environment), style: text.bodySmall),
        ],
      ),
    );
  }

  static String _conditions(BenchmarkEnvironment environment) => [
    '${environment.buildMode} build',
    environment.operatingSystem,
    'Dart ${environment.dartVersion}',
    if (environment.refreshRate case final rate? when rate > 0)
      '${rate.round()} Hz',
    '${environment.iterations} samples in ${environment.rounds} rounds, each '
        'after at least ${environment.warmupIterations} warmups',
    'revision ${BenchmarkEnvironment.sourceRevision}',
  ].join(', ').replaceFirstMapped(RegExp('^.'), (m) => m[0]!.toUpperCase());
}

class _HeatLegend extends StatelessWidget {
  const _HeatLegend();

  @override
  Widget build(BuildContext context) {
    final colors = SheetColors.of(context);
    final style = Theme.of(context).textTheme.bodySmall;
    return Wrap(
      spacing: 14,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text('Slower than the fastest by', style: style),
        for (final (index, threshold) in Comparison.heatThresholds.indexed)
          Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              Container(
                width: 18,
                height: 14,
                decoration: BoxDecoration(
                  color: colors.heat[index + 1],
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
              Text(
                '${threshold.toString().replaceFirst('.0', '')}× or more',
                style: style,
              ),
            ],
          ),
      ],
    );
  }
}
