import 'package:gap/gap.dart';
import 'package:levit_flutter/levit_flutter.dart';
import 'package:material_ui/material_ui.dart';

import '../harness/benchmark.dart';
import 'benchmark_controller.dart';

class BenchmarkSelectionPanel extends StatelessWidget {
  final AppBenchmarkController controller;
  final bool isInDrawer;

  const BenchmarkSelectionPanel({
    required this.controller,
    this.isInDrawer = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            spacing: 8,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Text(
                  'Frameworks',
                  style: Theme.of(context).textTheme.titleLarge,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              TextButton(
                onPressed: () => controller.toggleAllFrameworks(true),
                child: Text("All"),
              ),
              TextButton(
                onPressed: () => controller.toggleAllFrameworks(false),
                child: Text("None"),
              ),
            ],
          ),
          LWatch(() {
            return Column(
              children: Framework.values.map((fw) {
                return CheckboxListTile(
                  title: Text(fw.label),
                  value: controller.selectedFrameworks.contains(fw),
                  onChanged: (val) => controller.toggleFramework(fw),
                );
              }).toList(),
            );
          }),
          Gap(16),
          Row(
            spacing: 8,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Text(
                  'Benchmarks',
                  style: Theme.of(context).textTheme.titleLarge,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              TextButton(
                onPressed: () => controller.toggleAllBenchmarks(true),
                child: Text("All"),
              ),
              TextButton(
                onPressed: () => controller.toggleAllBenchmarks(false),
                child: Text("None"),
              ),
            ],
          ),
          Expanded(
            child: LWatch(() {
              return ListView(
                children: controller.availableBenchmarks.map((bench) {
                  return CheckboxListTile(
                    title: Text(bench.name),
                    // subtitle: Text(bench.description,
                    //     maxLines: 1, overflow: TextOverflow.ellipsis),
                    value: controller.selectedBenchmarks.contains(bench),
                    onChanged: (val) => controller.toggleBenchmark(bench),
                  );
                }).toList(),
              );
            }),
          ),
          const Gap(20),
          LWatch(() {
            if (controller.isRunning.value) {
              return Column(
                children: [
                  LinearProgressIndicator(value: controller.progress.value),
                  const Gap(8),
                  Text(controller.currentStatus.value),
                ],
              );
            }
            return SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () {
                  if (isInDrawer) {
                    Navigator.of(context).pop();
                  }
                  controller.runAll();
                },
                icon: const Icon(Icons.play_arrow),
                label: const Text('Run All Benchmarks'),
              ),
            );
          }),
        ],
      ),
    );
  }
}
