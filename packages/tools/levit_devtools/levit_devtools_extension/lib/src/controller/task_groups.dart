import 'package:levit_monitor/spi.dart';

typedef TaskGroupKey = ({String? owner, String? id});

/// One execution from retained transitions or an application's group snapshot.
class InspectedExecution {
  const InspectedExecution(this.id, this.fields, [this.history = const []]);
  final String id;
  final Map fields;
  final List<LevitEventEnvelope> history;
  String get name => (fields['taskId'] ?? fields['name'] ?? id).toString();
  num? get progress {
    // Isolate and lifecycle transitions don't repeat the last reported value.
    for (final event in history.reversed) {
      if (event.data['attributes']['progress'] case final num progress) {
        return progress;
      }
    }
    return fields['progress'] as num?;
  }

  String get status => (fields['outcome'] ??
          fields['phase'] ??
          fields['state'] ??
          fields['status'] ??
          fields['transition'] ??
          'Unavailable')
      .toString();
}

class InspectedTaskGroup {
  InspectedTaskGroup(this.key);
  final TaskGroupKey key;
  TaskGroupKey? parent;
  Map? snapshot;
  final executions = <String, InspectedExecution>{};
  String? get ownerLabel => key.owner == '?' ? null : key.owner;
  String get name => (snapshot?['name'] ?? key.id ?? 'Ungrouped').toString();
  int get running =>
      snapshot?['runningCount'] as int? ??
      executions.values.where((e) => e.status == 'running').length;
  int get queued =>
      snapshot?['pendingCount'] as int? ??
      executions.values.where((e) => e.status == 'queued').length;
}

/// Joins snapshot groups and transitions by owner and group ID. Only matching
/// execution IDs share history, including across retries.
class TaskGroups {
  final byKey = <TaskGroupKey, InspectedTaskGroup>{};
  final rows = <(InspectedTaskGroup, int)>[];

  TaskGroups(Map<String, Map<String, dynamic>> trees,
      Map<String, List<LevitEventEnvelope>> histories) {
    InspectedTaskGroup ensure(String? owner, String? id) {
      final key = (owner: owner, id: id);
      return byKey.putIfAbsent(key, () => InspectedTaskGroup(key));
    }

    void addTree(String owner, Map tree, TaskGroupKey? parent) {
      final group = ensure(owner, tree['id'] as String?);
      group.snapshot = tree;
      group.parent = parent;
      for (final id
          in (tree['executionIds'] as List? ?? const []).whereType<String>()) {
        group.executions[id] = InspectedExecution(id, const {});
      }
      for (final task
          in (tree['tasks'] as List? ?? const []).whereType<Map>()) {
        final id = task['executionId'] ?? task['id'];
        if (id is String) group.executions[id] = InspectedExecution(id, task);
      }
      for (final child
          in (tree['children'] as List? ?? const []).whereType<Map>()) {
        if (child['id'] is String) addTree(owner, child, group.key);
      }
    }

    for (final entry in trees.entries) {
      final tree = entry.value['tree'];
      addTree(entry.key, tree is Map ? tree : entry.value, null);
    }
    for (final entry in histories.entries) {
      final fields = entry.value.last.data['attributes'] as Map;
      final owner = fields['ownerPath'] as String?;
      final group = ensure(owner, fields['groupId'] as String?);
      if (fields['parentGroupId'] case final String parentId) {
        group.parent = ensure(owner, parentId).key;
      }
      group.executions[entry.key] =
          InspectedExecution(entry.key, fields, entry.value);
    }

    final children = <TaskGroupKey?, List<InspectedTaskGroup>>{};
    for (final group in byKey.values) {
      (children[group.parent] ??= []).add(group);
    }
    final visited = <TaskGroupKey>{};
    void visit(InspectedTaskGroup group, int depth) {
      if (!visited.add(group.key)) return;
      rows.add((group, depth));
      for (final child in children[group.key] ?? const <InspectedTaskGroup>[]) {
        visit(child, depth + 1);
      }
    }

    for (final group in children[null] ?? const <InspectedTaskGroup>[]) {
      visit(group, 0);
    }
    // Keep groups navigable even if a custom snapshot contains a parent cycle.
    for (final group in byKey.values) {
      if (!visited.contains(group.key)) visit(group, 0);
    }
  }
}
