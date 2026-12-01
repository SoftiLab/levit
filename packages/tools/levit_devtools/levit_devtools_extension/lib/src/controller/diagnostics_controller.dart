import 'package:levit_flutter/levit_flutter.dart';
import 'package:levit_monitor/spi.dart';

import 'inspector_preferences.dart';
import 'inspector_session_controller.dart';

/// Owns deterministic diagnostic findings, severity filtering, and finding selection.
class DiagnosticsController extends LevitController {
  DiagnosticsController(this.session, this.preferences);

  final InspectorSessionController session;
  final InspectorPreferences preferences;

  final findingSelection = LxVar<String?>(null).named('findingSelection');
  final severity = LxVar<LevitDiagnosticSeverity?>(null).named('severity');

  late final _findings = lxComputed(() {
    session.graphRevision();
    return LevitSnapshotDiagnostics.analyze(
      session.snapshot,
      recentErrors: session.recentErrors,
      highListenerThreshold: preferences.highListenerThreshold(),
    );
  }, name: 'findings');

  late final _findingsCount = lxComputed(
    () => findings.length,
    name: 'findingsCount',
  );

  late final _hasErrorFindings = lxComputed(
    () => findings.any((f) => f.severity == LevitDiagnosticSeverity.error),
    name: 'hasErrorFindings',
  );

  late final _filteredFindings = lxComputed(() {
    final activeSeverity = severity();
    return findings
        .where((f) => activeSeverity == null || f.severity == activeSeverity)
        .toList();
  }, name: 'filteredFindings');

  late final _selectedFinding = lxComputed<LevitDiagnosticFinding?>(() {
    final list = filteredFindings;
    final code = findingSelection();
    return list.where((f) => f.code == code).firstOrNull ?? list.firstOrNull;
  }, name: 'selectedFinding');

  /// All active deterministic diagnostic findings.
  List<LevitDiagnosticFinding> get findings => _findings();

  /// Total count of active findings (equality-checked for focused toolbar updates).
  int get findingsCount => _findingsCount();

  /// Whether any active diagnostic finding has error severity.
  bool get hasErrorFindings => _hasErrorFindings();

  /// Findings filtered by [severity].
  List<LevitDiagnosticFinding> get filteredFindings => _filteredFindings();

  /// Currently selected finding (defaults to the first visible finding).
  LevitDiagnosticFinding? get selectedFinding => _selectedFinding();

  @override
  void onInit() {
    super.onInit();
    LxWorker(session.sessionRevision, (_) {
      findingSelection.value = null;
    });
  }

  /// Selects a finding by code (`null` returns to the finding list on narrow layouts).
  void selectFinding(String? code) => findingSelection.value = code;

  /// Updates the active severity filter by enum name (`''` clears the filter).
  void setSeverityByName(String? name) {
    severity.value =
        LevitDiagnosticSeverity.values.where((s) => s.name == name).firstOrNull;
  }

  /// Updates the high-listener warning threshold in [preferences].
  void setHighListenerThreshold(int threshold) {
    preferences.highListenerThreshold.value = threshold;
  }
}
