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
      if (event.data['attributes'] case final Map attrs) {
        if (attrs['progress'] case final num progress) {
          return progress;
        }
      }
    }
    final raw = fields['progress'];
    return raw is num ? raw : null;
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
  int get running {
    final raw = snapshot?['runningCount'];
    return raw is int
        ? raw
        : executions.values.where((e) => e.status == 'running').length;
  }

  int get queued {
    final raw = snapshot?['pendingCount'];
    return raw is int
        ? raw
        : executions.values.where((e) => e.status == 'queued').length;
  }
}

/// Joins snapshot groups and transitions by owner and group ID. Only matching
/// execution IDs share history, including across retries.
class TaskGroups {
  static const int _maxTreeDepth = 32;

  final byKey = <TaskGroupKey, InspectedTaskGroup>{};
  final rows = <(InspectedTaskGroup, int)>[];

  TaskGroups(Map<String, Map<String, dynamic>> trees,
      Map<String, List<LevitEventEnvelope>> histories) {
    InspectedTaskGroup ensure(String? owner, String? id) {
      final key = (owner: owner, id: id);
      return byKey.putIfAbsent(key, () => InspectedTaskGroup(key));
    }

    void addTree(String owner, Map tree, TaskGroupKey? parent, int depth) {
      if (depth >= _maxTreeDepth) return;
      final rawId = tree['id'];
      final group = ensure(owner, rawId is String ? rawId : null);
      group.snapshot = tree;
      group.parent = parent;
      final rawExecIds = tree['executionIds'];
      if (rawExecIds is List) {
        for (final id in rawExecIds.whereType<String>()) {
          group.executions[id] = InspectedExecution(id, const {});
        }
      }
      final rawTasks = tree['tasks'];
      if (rawTasks is List) {
        for (final task in rawTasks.whereType<Map>()) {
          final id = task['executionId'] ?? task['id'];
          if (id is String) group.executions[id] = InspectedExecution(id, task);
        }
      }
      final rawChildren = tree['children'];
      if (rawChildren is List) {
        for (final child in rawChildren.whereType<Map>()) {
          if (child['id'] is String) {
            addTree(owner, child, group.key, depth + 1);
          }
        }
      }
    }

    for (final entry in trees.entries) {
      final tree = entry.value['tree'];
      addTree(entry.key, tree is Map ? tree : entry.value, null, 0);
    }
    for (final entry in histories.entries) {
      if (entry.value.isEmpty) continue;
      final rawFields = entry.value.last.data['attributes'];
      if (rawFields is! Map) continue;
      final fields = rawFields;
      final rawOwner = fields['ownerPath'];
      final owner = rawOwner is String ? rawOwner : null;
      final rawGroupId = fields['groupId'];
      final group = ensure(owner, rawGroupId is String ? rawGroupId : null);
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
