import 'package:levit_flutter/levit_flutter.dart';

import '../client/devtools_client.dart';
import 'diagnostics_controller.dart';
import 'explorer_controller.dart';
import 'inspector_navigation_controller.dart';
import 'inspector_preferences.dart';
import 'inspector_session_controller.dart';
import 'tasks_controller.dart';
import 'timeline_controller.dart';

/// Wires the full DevTools inspector dependency graph into [scope].
///
/// Shared by both `LevitDevToolsScreen` and unit tests so tests exercise the
/// exact production controller wiring inside an isolated `LevitTestScope`.
void configureInspectorScope(
  LevitScope scope, {
  LevitDevToolsClient? client,
}) {
  LevitFlutter.ensureInitialized();

  final resolvedClient = client ?? scope.find<LevitDevToolsClient>();
  final preferences = scope.findStore(inspectorPreferencesStore);

  final session = scope.put(
    () => InspectorSessionController(resolvedClient),
  );
  final navigation = scope.put(
    () => InspectorNavigationController(session),
  );

  // Feature controllers are instantiated eagerly so their session-reset
  // LxWorkers stay attached before any tab is visited.
  scope.put(() => ExplorerController(session, navigation, preferences));
  scope.put(() => TasksController(session));
  scope.put(() => DiagnosticsController(session, preferences));
  scope.put(() => TimelineController(session, navigation));
}
