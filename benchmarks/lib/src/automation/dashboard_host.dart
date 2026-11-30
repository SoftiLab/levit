import 'package:flutter/material.dart';
import 'package:levit_flutter/levit_flutter.dart';

import '../dashboard/benchmark_app.dart';
import '../dashboard/benchmark_controller.dart';

/// Mount the unmodified dashboard so the sidebar, viewport and bindings match
/// the interactive app. Automation runs outside the measured operations.
Future<AppBenchmarkController> mountBenchmarkDashboard() async {
  WidgetsFlutterBinding.ensureInitialized();
  Levit.enableAutoLinking();
  AppBenchmarkController? controller;
  runApp(BenchmarkApp(onControllerReady: (value) => controller = value));
  await WidgetsBinding.instance.endOfFrame.timeout(const Duration(seconds: 5));
  final dashboard = controller;
  if (dashboard == null) throw StateError('Dashboard did not mount');
  await Future<void>.delayed(const Duration(milliseconds: 300));
  return dashboard;
}

Future<void> unmountBenchmarkDashboard() async {
  runApp(const SizedBox.shrink());
  await WidgetsBinding.instance.endOfFrame.timeout(const Duration(seconds: 5));
  await Levit.reset(force: true);
}
