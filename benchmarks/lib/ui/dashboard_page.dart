import 'package:flutter/material.dart';
import 'package:gap/gap.dart';
import 'package:levit_flutter/levit_flutter.dart';

import '../controllers/benchmark_controller.dart';
import '../controllers/benchmark_settings_controller.dart';
import 'benchmark_result_card.dart';

class DashboardPage extends LScopedView<BenchmarkSettingsController> {
  const DashboardPage({super.key})
    : super(scopeName: 'BenchmarkDashboard', autoWatch: false);

  @override
  void onConfigureScope(LevitScope scope) {
    final settings = scope.put(BenchmarkSettingsController.new);
    scope.put(() => AppBenchmarkController(settings));
  }

  @override
  Widget buildView(BuildContext context, BenchmarkSettingsController settings) {
    final runs = context.levit.find<AppBenchmarkController>();
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 800;
        return Scaffold(
          appBar: AppBar(
            title: const Text('Levit Benchmarks'),
            actions: [
              if (compact)
                for (final icon in [Icons.settings, Icons.play_arrow])
                  Builder(
                    builder: (context) => IconButton(
                      icon: Icon(icon),
                      onPressed: Scaffold.of(context).openEndDrawer,
                    ),
                  ),
              IconButton(
                icon: const Icon(Icons.copy),
                tooltip: 'Copy Results',
                onPressed: runs.copyResults,
              ),
              IconButton(
                icon: const Icon(Icons.data_object),
                tooltip: 'Copy JSON with raw samples',
                onPressed: () => runs.copyResults(json: true),
              ),
            ],
          ),
          endDrawer: compact ? const _SettingsPanel(inDrawer: true) : null,
          body: Builder(
            builder: (context) {
              if (compact && settings.takeInitialDrawerRequest()) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (context.mounted) Scaffold.of(context).openEndDrawer();
                });
              }
              return Row(
                children: [
                  if (!compact)
                    const SizedBox(
                      width: 380,
                      child: Card(
                        margin: EdgeInsets.all(8),
                        child: _SettingsPanel(),
                      ),
                    ),
                  Expanded(
                    child: Card(
                      margin: EdgeInsets.fromLTRB(compact ? 8 : 0, 8, 8, 8),
                      child: const _BenchmarkSurface(),
                    ),
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }
}

class _SettingsPanel extends LView<BenchmarkSettingsController> {
  const _SettingsPanel({this.inDrawer = false}) : super(autoWatch: false);
  final bool inDrawer;

  @override
  Widget buildView(
    BuildContext context,
    BenchmarkSettingsController settings,
  ) => Padding(
    padding: const EdgeInsets.all(16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _ChoiceHeading('Frameworks', settings.frameworks),
        LWatch(
          () => Column(children: _tiles(settings.frameworks, (f) => f.label)),
        ),
        const Gap(16),
        _ChoiceHeading('Benchmarks', settings.benchmarks),
        Expanded(
          child: LWatch(
            () =>
                ListView(children: _tiles(settings.benchmarks, (b) => b.name)),
          ),
        ),
        const Gap(20),
        _RunButton(inDrawer),
      ],
    ),
  );

  List<Widget> _tiles<T>(
    BenchmarkChoices<T> choices,
    String Function(T) label,
  ) => [
    for (final item in choices.options)
      CheckboxListTile(
        title: Text(label(item)),
        value: choices.selected.contains(item),
        onChanged: (_) => choices.toggle(item),
      ),
  ];
}

class _ChoiceHeading<T> extends StatelessWidget {
  const _ChoiceHeading(this.title, this.choices);
  final String title;
  final BenchmarkChoices<T> choices;

  @override
  Widget build(BuildContext context) => Row(
    spacing: 8,
    children: [
      Expanded(
        child: Text(
          title,
          style: Theme.of(context).textTheme.titleLarge,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      TextButton(onPressed: choices.selectAll, child: const Text('All')),
      TextButton(onPressed: choices.clear, child: const Text('None')),
    ],
  );
}

class _RunButton extends LView<AppBenchmarkController> {
  const _RunButton(this.inDrawer);
  final bool inDrawer;

  @override
  Widget buildView(BuildContext context, AppBenchmarkController runs) {
    if (runs.isRunning()) {
      return Column(
        children: [
          LinearProgressIndicator(value: runs.progress()),
          const Gap(8),
          Text(runs.currentStatus()),
        ],
      );
    }
    return SizedBox(
      width: double.infinity,
      child: FilledButton.icon(
        onPressed: () {
          if (inDrawer) Navigator.of(context).pop();
          runs.runAll();
        },
        icon: const Icon(Icons.play_arrow),
        label: const Text('Run All Benchmarks'),
      ),
    );
  }
}

class _BenchmarkSurface extends LView<AppBenchmarkController> {
  const _BenchmarkSurface();

  @override
  Widget buildView(BuildContext context, AppBenchmarkController runs) {
    final active = runs.activeBenchmarkWidget();
    if (active != null) {
      return Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: Colors.white),
          Positioned.fill(child: Builder(builder: active)),
          const Positioned(
            top: 20,
            left: 20,
            child: Material(
              color: Colors.transparent,
              child: Text(
                'Running UI Benchmark...',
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
    if (runs.results.isEmpty && !runs.isRunning()) {
      return const Center(child: Text('Press Run to start benchmarks.'));
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        for (final group in runs.resultGroups) BenchmarkResultCard(group),
      ],
    );
  }
}
