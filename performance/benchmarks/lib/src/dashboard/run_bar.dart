import 'dart:async';

import 'package:levit_flutter/levit_flutter.dart';
import 'package:material_ui/material_ui.dart';

import '../harness/benchmark_runner.dart';
import 'benchmark_controller.dart';
import 'dashboard_theme.dart';
import 'timings.dart';

/// The title, what the app is doing, and the actions on a run.
///
/// It stays on screen while UI workloads are measured, so it changes only
/// between steps and never animates.
class RunBar extends LView<AppBenchmarkController> {
  const RunBar({super.key, required this.narrow});

  final bool narrow;

  @override
  Widget buildView(BuildContext context, AppBenchmarkController controller) {
    final colors = SheetColors.of(context);
    final text = Theme.of(context).textTheme;
    final status = Text(
      _status(controller),
      key: const ValueKey('run status'),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: text.bodyMedium!.copyWith(
        color: colors.inkMuted,
        fontFeatures: tabularFigures,
      ),
    );
    return Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(narrow ? 16 : 24, 10, 12, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Levit Benchmarks',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.titleLarge,
                        ),
                        if (!narrow) status,
                      ],
                    ),
                  ),
                  const _CopyMenu(),
                  const SizedBox(width: 4),
                  const _RunButton(),
                ],
              ),
              if (narrow) status,
            ],
          ),
        ),
        _ProgressRule(controller.progress),
      ],
    );
  }

  static String _status(AppBenchmarkController controller) {
    if (controller.isRunning.value) {
      final total = controller.steps.value.length;
      final status = controller.currentStatus.value;
      if (total == 0) return status;
      final step = (controller.completedSteps.value + 1).clamp(1, total);
      return '$step of $total: $status';
    }
    if (!controller.hasSelection) {
      return 'Select at least one workload and one framework';
    }
    if (controller.lastOutcome.value case final outcome?) {
      final elapsed = formatElapsed(outcome.elapsed);
      final failed = outcome.failed == 0 ? '' : ', ${outcome.failed} failed';
      return outcome.stoppedEarly
          ? 'Stopped after ${outcome.completed} of ${outcome.total} '
                'rounds$failed'
          : 'Finished ${_count(outcome.workloads, 'workload')} in '
                '$elapsed$failed';
    }
    final workloads = controller.selectedBenchmarks.length;
    final frameworks = controller.selectedFrameworks.length;
    return '${_count(workloads, 'workload')} × '
        '${_count(frameworks, 'framework')}, '
        '${BenchmarkRunner.defaultIterations} samples each';
  }

  static String _count(int count, String noun) =>
      '$count $noun${count == 1 ? '' : 's'}';
}

class _RunButton extends LView<AppBenchmarkController> {
  const _RunButton();

  @override
  Widget buildView(BuildContext context, AppBenchmarkController controller) {
    final style = FilledButton.styleFrom(
      // A state change must not leave frames running into a measurement.
      animationDuration: Duration.zero,
      minimumSize: const Size(96, 44),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    );
    if (!controller.isRunning.value) {
      return FilledButton.icon(
        style: style,
        onPressed: controller.hasSelection
            ? () => unawaited(controller.runAll())
            : null,
        icon: const Icon(Icons.play_arrow_rounded, size: 20),
        label: const Text('Run'),
      );
    }
    final stopping = controller.stopRequested.value;
    // Automation drives the runner itself, so there is no plan to stop.
    final canStop = controller.steps.value.isNotEmpty && !stopping;
    return FilledButton.icon(
      style: style,
      onPressed: canStop ? controller.stop : null,
      icon: const Icon(Icons.stop_rounded, size: 20),
      label: Text(stopping ? 'Stopping' : 'Stop'),
    );
  }
}

class _CopyMenu extends LView<AppBenchmarkController> {
  const _CopyMenu();

  @override
  Widget buildView(BuildContext context, AppBenchmarkController controller) {
    return PopupMenuButton<bool>(
      tooltip: 'Copy results',
      icon: const Icon(Icons.copy_rounded, size: 20),
      style: IconButton.styleFrom(animationDuration: Duration.zero),
      position: PopupMenuPosition.under,
      enabled: controller.results.isNotEmpty && !controller.isRunning.value,
      onSelected: (json) async {
        final messenger = ScaffoldMessenger.of(context);
        await controller.copyResults(json: json);
        messenger.showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            width: 320,
            duration: const Duration(seconds: 2),
            content: Text(json ? 'JSON copied' : 'Markdown report copied'),
          ),
        );
      },
      itemBuilder: (context) => const [
        PopupMenuItem(value: false, child: Text('Copy Markdown report')),
        PopupMenuItem(value: true, child: Text('Copy JSON with raw samples')),
      ],
    );
  }
}

/// The divider under the bar, which fills as steps complete.
class _ProgressRule extends StatelessWidget {
  const _ProgressRule(this.progress);

  final double? progress;

  @override
  Widget build(BuildContext context) {
    final colors = SheetColors.of(context);
    final value = progress;
    return Semantics(
      label: value == null ? null : 'Run progress',
      value: value == null ? null : '${(value * 100).round()}%',
      child: SizedBox(
        key: const ValueKey('run progress'),
        height: 3,
        width: double.infinity,
        child: ColoredBox(
          color: colors.line,
          child: FractionallySizedBox(
            alignment: Alignment.centerLeft,
            widthFactor: value ?? 0,
            child: ColoredBox(color: colors.ink),
          ),
        ),
      ),
    );
  }
}
