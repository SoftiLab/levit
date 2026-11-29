import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:levit_devtools/levit_devtools.dart';
import 'package:levit_flutter/levit_flutter.dart';
import 'package:levit_flutter/tasks.dart';
import 'package:levit_monitor/levit_monitor.dart';
import 'data/platform.dart';
import 'data/repository.dart';
import 'workspace/workspace.dart';
import 'workspace/home.dart';
import 'lab/lab.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  Levit.enableAutoLinking();
  if (kDebugMode) {
    const token = String.fromEnvironment('LEVIT_MCP_TOKEN'),
        port = int.fromEnvironment('LEVIT_MCP_PORT', defaultValue: 9200);
    await LevitDevTools.attach(
      enableWorkerStatistics: true,
      extraTransports: [
        if (token.isNotEmpty)
          LevitWebSocketTransport.connect(
            'ws://127.0.0.1:$port/ws',
            appId: 'field-desk',
            token: token,
          ),
      ],
    );
    LevitTaskTelemetry.attach(emit: LevitMonitor.emitCustomEvent);
  }
  runApp(
    FieldDesk(
      open: () => openWorkspace(
        name: const String.fromEnvironment(
          'FIELD_DESK_WORKSPACE',
          defaultValue: 'workspace',
        ),
      ),
    ),
  );
}

class FieldDesk extends StatelessWidget {
  const FieldDesk({super.key, required this.open});
  final Future<WorkRepository> Function() open;
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Field Desk',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      useMaterial3: true,
      fontFamily: 'Roboto',
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xff186c59),
        surface: const Color(0xfffaf9f5),
      ),
      scaffoldBackgroundColor: const Color(0xfffaf9f5),
      inputDecorationTheme: const InputDecorationTheme(
        border: OutlineInputBorder(),
        filled: true,
        fillColor: Colors.white,
      ),
    ),
    builder: (context, child) => LAsyncScope(
      name: 'Field Desk',
      configure: (scope) async {
        final repo = await open();
        scope.put<WorkRepository>(() => repo);
      },
      loading: (_) => const Center(child: CircularProgressIndicator()),
      error: (_, e) =>
          Material(child: Center(child: Text('Could not open workspace: $e'))),
      child: LScopedView<WorkspaceController>(
        scopeName: 'Workspace',
        autoWatch: false,
        configure: (scope) {
          scope.put(
            () => WorkspaceController(
              scope.find<WorkRepository>(),
              filterStore.findIn(scope),
              selectionStore.findIn(scope),
            ),
          );
          if (kDebugMode) {
            scope.put(() => LabController(scope.find<WorkspaceController>()));
          }
        },
        builder: (_, _) => child ?? const SizedBox.shrink(),
      ),
    ),
    home: const WorkspacePage(),
  );
}
