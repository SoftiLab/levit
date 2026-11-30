import 'package:flutter/material.dart';
import 'package:levit_flutter/levit_flutter.dart';

import 'src/dashboard/benchmark_app.dart';

export 'src/dashboard/benchmark_app.dart' show BenchmarkApp;

void main() {
  Levit.enableAutoLinking();
  runApp(const BenchmarkApp());
}
