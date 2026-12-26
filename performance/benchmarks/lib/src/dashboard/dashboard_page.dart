import 'package:flutter/services.dart';
import 'package:levit_flutter/levit_flutter.dart';
import 'package:material_ui/material_ui.dart';

import 'benchmark_controller.dart';
import 'dashboard_theme.dart';
import 'measurement_stage.dart';
import 'results_sheet.dart';
import 'run_bar.dart';

/// Owns the controller and swaps the results sheet for the measurement stage
/// while a UI workload runs.
class DashboardPage extends StatelessWidget {
  const DashboardPage({super.key, this.onControllerReady});

  final ValueChanged<AppBenchmarkController>? onControllerReady;

  /// Below this width, a row's cells move under its name.
  static const _narrowWidth = 720.0;

  @override
  Widget build(BuildContext context) {
    return LScopedView<AppBenchmarkController>(
      configure: (scope) {
        final controller = scope.put(AppBenchmarkController.new);
        onControllerReady?.call(controller);
      },
      autoWatch: false,
      builder: (context, controller) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: Theme.of(context).brightness == Brightness.light
            ? SystemUiOverlayStyle.dark
            : SystemUiOverlayStyle.light,
        child: Scaffold(
          backgroundColor: SheetColors.of(context).sheet,
          body: SafeArea(
            bottom: false,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final narrow = constraints.maxWidth < _narrowWidth;
                return Column(
                  children: [
                    RunBar(narrow: narrow),
                    Expanded(
                      child: LWatch.value(
                        controller.activeBenchmarkWidget,
                        (workload) => workload == null
                            ? ResultsSheet(narrow: narrow)
                            : MeasurementStage(workload: workload),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
