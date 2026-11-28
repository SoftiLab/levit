import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:levit_devtools/levit_devtools.dart';
import 'package:levit_flutter/levit_flutter.dart';
import 'package:levit_monitor/levit_monitor.dart';

import 'ui/dashboard_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  Levit.enableAutoLinking();
  if (kDebugMode) {
    const token = String.fromEnvironment('LEVIT_MCP_TOKEN');
    const port = int.fromEnvironment('LEVIT_MCP_PORT', defaultValue: 9200);
    await LevitDevTools.attach(
      extraTransports: [
        if (token.isNotEmpty)
          LevitWebSocketTransport.connect(
            'ws://127.0.0.1:$port/ws',
            appId: 'levit-benchmarks',
            token: token,
          ),
      ],
    );
  }
  runApp(const BenchmarkApp());
}

class BenchmarkApp extends StatelessWidget {
  const BenchmarkApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Levit Benchmarks',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.blue),
        useMaterial3: true,
      ),
      home: const DashboardPage(),
    );
  }
}
