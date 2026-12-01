import 'package:levit_flutter/levit_flutter.dart';
import 'package:levit_monitor/spi.dart';

import 'inspector_session_controller.dart';
import 'task_groups.dart';

/// Derived execution list data for the selected task group.
typedef ExecutionListViewData = ({
  List<InspectedExecution> visible,
  List<String> statuses,
  Set<String> repeatedNames,
});

/// Owns the Tasks tab state, selection, status filtering, and memoized
/// task-group projections.
class TasksController extends LevitController {
  TasksController(this.session);

  final InspectorSessionController session;

  final groupSelection = LxVar<TaskGroupKey?>(null).named('taskGroupSelection');
  final executionSelection = LxVar<String?>(null).named('taskSelection');
  final statusFilter = LxVar<String?>(null).named('taskStatus');

  late final _executions =
      lxComputed<Map<String, List<LevitEventEnvelope>>>(() {
    session.taskRevision();
    final grouped = <String, List<LevitEventEnvelope>>{};
    for (final e in session.snapshot.taskHistory.events) {
      final id = e.data['attributes']['executionId'] as String;
      (grouped[id] ??= []).add(e);
    }
    for (final start in session.snapshot.activeIsolates.values) {
      final id = start.data['attributes']['executionId'] as String;
      final history = grouped.putIfAbsent(id, () => []);
      if (!history.any((event) => event.seq == start.seq)) {
        final index = history.indexWhere((event) => event.seq > start.seq);
        history.insert(index < 0 ? history.length : index, start);
      }
    }
    return grouped;
  }, name: 'executions');

  late final _taskGroups = lxComputed(() {
    session.taskRevision();
    return TaskGroups(session.snapshot.taskTrees, executions);
  }, name: 'taskGroups');

  late final _hasTaskData = lxComputed(
    () => taskGroups.rows.isNotEmpty || groupSelection() != null,
    name: 'hasTaskData',
  );

  late final _runningCount = lxComputed(
    () => taskGroups.byKey.values.fold<int>(0, (sum, g) => sum + g.running),
    name: 'runningTaskCount',
  );

  late final _selectedGroup = lxComputed<InspectedTaskGroup?>(() {
    final groups = taskGroups;
    final key = groupSelection();
    if (key == null) return groups.rows.firstOrNull?.$1;
    return groups.byKey[key];
  }, name: 'selectedTaskGroup');

  late final _selectedExecution = lxComputed<InspectedExecution?>(() {
    final group = selectedGroup;
    final id = executionSelection();
    if (group == null || id == null) return null;
    return group.executions[id];
  }, name: 'selectedTaskExecution');

  late final _visibleExecutions = lxComputed<ExecutionListViewData>(() {
    final group = selectedGroup;
    if (group == null) {
      return (visible: const [], statuses: const [], repeatedNames: const {});
    }
    final filter = statusFilter();
    final all = group.executions.values;
    final visible = all
        .where((e) => filter == null || e.status == filter)
        .toList()
        .reversed
        .toList();
    final statuses = {
      for (final e in all) e.status,
      if (filter != null) filter,
    }.toList()
      ..sort();
    final names = <String>{};
    final repeated = <String>{};
    for (final e in all) {
      if (!names.add(e.name)) repeated.add(e.name);
    }
    return (visible: visible, statuses: statuses, repeatedNames: repeated);
  }, name: 'visibleTaskExecutions');

  /// Retained task execution histories keyed by execution ID.
  Map<String, List<LevitEventEnvelope>> get executions => _executions();

  /// Hierarchical task groups joining snapshot trees and transition history.
  TaskGroups get taskGroups => _taskGroups();

  /// Whether any task groups exist or a group selection is currently active.
  bool get hasTaskData => _hasTaskData();

  /// Total number of currently running executions across all task groups.
  int get runningCount => _runningCount();

  /// Currently selected task group (defaults to the first group when unselected).
  InspectedTaskGroup? get selectedGroup => _selectedGroup();

  /// Currently selected execution within [selectedGroup], if present.
  InspectedExecution? get selectedExecution => _selectedExecution();

  /// Filtered executions, sorted status choices, and duplicate names for [selectedGroup].
  ExecutionListViewData get visibleExecutions => _visibleExecutions();

  @override
  void onInit() {
    super.onInit();
    LxWorker(session.sessionRevision, (_) => _resetForSession());
  }

  void _resetForSession() {
    Levit.batch(() {
      groupSelection.value = null;
      selectExecution(null);
      statusFilter.value = null;
    });
  }

  /// Selects a task group and clears any previous execution selection/filter.
  void openGroup(TaskGroupKey? group) {
    Levit.batch(() {
      groupSelection.value = group;
      selectExecution(null);
      statusFilter.value = null;
    });
  }

  /// Selects a specific execution inside [group].
  void openExecution(TaskGroupKey group, String executionId) {
    Levit.batch(() {
      groupSelection.value = group;
      selectExecution(executionId);
    });
  }

  /// Pins task history retention to [id] and updates the reactive selection.
  void selectExecution(String? id) {
    session.selectExecutionHistory(id);
    executionSelection.value = id;
  }

  /// Filters the execution list by status (`null` shows all statuses).
  void setStatusFilter(String? status) {
    statusFilter.value = status == '' ? null : status;
  }
}
