import 'package:material_ui/material_ui.dart';

import 'benchmark_controller.dart';
import 'dashboard_page.dart';

class BenchmarkApp extends StatelessWidget {
  const BenchmarkApp({super.key, this.onControllerReady});

  /// Gives automation access to the controller owned by the dashboard scope.
  final ValueChanged<AppBenchmarkController>? onControllerReady;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Levit Benchmarks',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.blue),
        useMaterial3: true,
      ),
      home: DashboardPage(onControllerReady: onControllerReady),
    );
  }
}
