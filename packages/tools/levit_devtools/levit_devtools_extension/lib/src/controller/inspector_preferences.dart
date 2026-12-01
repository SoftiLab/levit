import 'package:levit_flutter/levit_flutter.dart';
import 'package:levit_monitor/spi.dart';

/// Lightweight UI preferences shared across the Explorer and Diagnostics tabs.
///
/// Hosted in [inspectorPreferencesStore] so tests and nested scopes can
/// override defaults without mutating global state.
final class InspectorPreferences {
  /// Configurable high-listener warning threshold for Diagnostics and Explorer.
  final highListenerThreshold = LevitSnapshotDiagnostics
      .defaultHighListenerThreshold.lx
      .named('highListenerThreshold');

  /// Whether related object events in Explorer include owned descendants.
  final includeChildren = true.lx.named('includeChildren');
}

/// Scoped preference recipe resolved via `scope.findStore(inspectorPreferencesStore)`
/// or `context.levit.findStore(inspectorPreferencesStore)`.
final inspectorPreferencesStore = LevitStore<InspectorPreferences>(
  (_) => InspectorPreferences(),
  name: 'inspectorPreferences',
);
