import 'package:material_ui/material_ui.dart';

import 'benchmark_controller.dart';
import 'dashboard_page.dart';
import 'dashboard_theme.dart';

class BenchmarkApp extends StatelessWidget {
  const BenchmarkApp({super.key, this.onControllerReady});

  /// Gives automation access to the controller owned by the dashboard scope.
  final ValueChanged<AppBenchmarkController>? onControllerReady;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Levit Benchmarks',
      debugShowCheckedModeBanner: false,
      theme: dashboardTheme(Brightness.light),
      darkTheme: dashboardTheme(Brightness.dark),
      home: DashboardPage(onControllerReady: onControllerReady),
    );
  }
}
