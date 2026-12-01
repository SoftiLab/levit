import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:levit_flutter/levit_flutter.dart';
import 'package:levit_monitor/spi.dart';

import '../client/devtools_client.dart';

import 'explorer_model.dart';
import 'task_groups.dart';

/// Owns the client-side [LevitStateSnapshot], live stream buffering, filters,
/// navigation state, and deterministic anomaly diagnostics for the DevTools UI.
class LevitInspectorController extends LevitController {
  /// Maximum history events retained in the DevTools UI buffer.
  static const int maxTimelineEvents = 500;

  /// Maximum error summaries retained in the DevTools UI buffer.
  static const int maxRecentErrors = 50;

  final LevitDevToolsClient _client;
  final bool _ownsClient;

  LevitStateSnapshot _snapshot = LevitStateSnapshot(
    maxEvents: maxTimelineEvents,
    maxVariables: 4096,
  )
    ..supportsInspection = false
    ..supportsReactiveDetails = false;
  final ListQueue<Map<String, dynamic>> _recentErrors = ListQueue();
  // Freeze the visible timeline while continuing to track the live graph.
  LevitStateSnapshot? _liveWhilePaused;
  final _pausedErrors = ListQueue<Map<String, dynamic>>();

  /// Watches are owned by this inspector and bound to the selected session.
  LevitWatchList? watchList;
  ListQueue<LevitEventEnvelope>? _duringRefresh;
  final _overflowTasks = ListQueue<LevitEventEnvelope>();

  final selection = LxVar<String?>(null);
  final explorerFilter = ExplorerFilter.all.lxVar();
  final explorerSearch = ''.lx;
  late final explorerInput =
      own(TextEditingController(), dispose: (c) => c.dispose());
  late final explorerFocus = own(FocusNode(), dispose: (n) => n.dispose());
  late final timelineFocus = own(FocusNode(), dispose: (n) => n.dispose());
  final _branchExpansion = <String, bool>{}.lx;
  final explorerReturnTab = LxVar<int?>(null);
  final detailOnMobile = false.lx;
  final relationSearch = ''.lx;
  final relatedSearch = ''.lx;
  late final relationInput =
      own(TextEditingController(), dispose: (c) => c.dispose());
  late final relatedInput =
      own(TextEditingController(), dispose: (c) => c.dispose());
  final relatedFilter = LxVar<String?>(null);
  final includeChildren = true.lx;
  final taskGroupSelection = LxVar<TaskGroupKey?>(null);
  final taskSelection = LxVar<String?>(null);
  final taskStatus = LxVar<String?>(null);
  final findingSelection = LxVar<String?>(null);
  final severity = LxVar<LevitDiagnosticSeverity?>(null);
  late final _explorer = lxComputed(() {
    revision();
    return ExplorerModel(_snapshot);
  });
  ExplorerModel get explorer => _explorer();
  Set<String> get collapsedBranches {
    final model = explorer;
    final overrides = _branchExpansion.value;
    return {
      for (final id in model.children.keys.whereType<String>())
        if (!(overrides[id] ?? (model.objects[id]?.collectionKind == null))) id,
    };
  }

  void expandBranch(String id, bool expand) => _branchExpansion[id] = expand;

  void expandAllBranches(bool expand) {
    _branchExpansion.value = {
      for (final id in explorer.children.keys.whereType<String>()) id: expand,
    };
  }

  ExplorerObject? get selectedObject {
    final model = explorer;
    final id = selection();
    return id == null ? model.children[null]?.firstOrNull : model.objects[id];
  }

  List<(ExplorerObject, int)> get visibleObjects => explorer
      .rows(explorerSearch(), explorerFilter(), highListenerThreshold(),
          collapsedBranches)
      .toList();

  void openObject(String id, {bool reveal = true}) {
    Levit.batch(() {
      if (reveal) {
        explorerInput.clear();
        explorerSearch.value = '';
        explorerFilter.value = ExplorerFilter.all;
      }
      final target = explorer.objects[id];
      if (target != null) {
        for (final parent in explorer.path(target)) {
          if (parent.id != id) expandBranch(parent.id, true);
        }
      }
      if (selection.value != id) {
        _clearDetailSearch();
      }
      selection.value = id;
      if (activeTabIndex.value == 1 || activeTabIndex.value == 2) {
        explorerReturnTab.value = activeTabIndex.value;
      }
      activeTabIndex.value = 0;
      detailOnMobile.value = true;
    });
  }

  void _clearDetailSearch() {
    relationInput.clear();
    relationSearch.value = '';
    relatedInput.clear();
    relatedSearch.value = '';
    relatedFilter.value = null;
  }

  void filterObjects(ExplorerFilter filter) {
    explorerInput.clear();
    explorerSearch.value = '';
    explorerFilter.value = filter;
    if (filter != ExplorerFilter.all) {
      final model = explorer;
      final first = model.objects.values
          .where(
            (n) => model.matches(n, filter, highListenerThreshold()),
          )
          .firstOrNull;
      if (first != null) openObject(first.id, reveal: false);
    }
    activeTabIndex.value = 0;
    detailOnMobile.value = false;
  }

  /// Arms a watch from user-entered JSON (strings use double quotes).
  void armWatch(int id, String op, String json) {
    final list = watchList;
    if (list == null || !attached.value || loading.value) {
      throw StateError('Waiting for a connected session.');
    }
    list.create(_liveWhilePaused ?? _snapshot, id, op, jsonDecode(json));
    revision.value++;
  }

  /// Removes a watch from this inspector.
  void removeWatch(int id) {
    watchList?.remove(id);
    revision.value++;
  }

  void _selectSession(String? sessionId) {
    if (sessionId == null || watchList?.sessionId == sessionId) return;
    watchList = LevitWatchList(sessionId);
    selection.value = null;
    _clearDetailSearch();
    detailOnMobile.value = false;
    _branchExpansion.clear();
    explorerReturnTab.value = null;
    taskGroupSelection.value = null;
    selectExecution(null);
    taskStatus.value = null;
    findingSelection.value = null;
    _liveWhilePaused = null;
    _pausedErrors.clear();
    pausedCount.value = 0;
  }

  /// Whether the target isolate has `LevitDevTools` / `LevitMonitor` attached.
  final attached = false.lx.named('attached');

  /// Whether a snapshot refresh is currently in progress.
  final loading = false.lx.named('loading');

  /// Whether live event ingestion is currently paused.
  final paused = false.lx.named('paused');

  /// Number of events queued while paused.
  final pausedCount = 0.lx.named('pausedCount');

  /// Last connection or refresh error, if any.
  final errorMessage = LxVar<String?>(null).named('errorMessage');

  /// Monotonic counter incremented whenever snapshot data changes.
  final revision = 0.lx.named('revision');

  /// Total dropped events reported by the target isolate.
  final droppedEvents = 0.lx.named('droppedEvents');

  /// Active tab index for State Explorer, Tasks, Diagnostics and Timeline.
  final activeTabIndex = 0.lx.named('activeTabIndex');

  /// Search query for the Timeline tab.
  final timelineSearch = ''.lx.named('timelineSearch');

  /// Optional category filter (`state`, `di`, `log`, `custom`, `error`) for Timeline.
  final timelineCategory = LxVar<String?>(null).named('timelineCategory');

  /// Configurable high-listener warning threshold for Diagnostics.
  final highListenerThreshold = LevitSnapshotDiagnostics
      .defaultHighListenerThreshold.lx
      .named('highListenerThreshold');

  /// Owned text controller for the Timeline search input.
  late final TextEditingController timelineSearchController = own(
    TextEditingController(),
    dispose: (controller) => controller.dispose(),
  );

  late final _findings = lxComputed(() {
    revision();
    return LevitSnapshotDiagnostics.analyze(
      _snapshot,
      recentErrors: recentErrors,
      highListenerThreshold: highListenerThreshold(),
    );
  }, name: 'findings');

  late final _filteredTimeline = lxComputed(() {
    revision();
    final query = timelineSearch().trim().toLowerCase();
    final category = timelineCategory();
    final matched = <LevitEventEnvelope>[];
    for (final envelope in _snapshot.events.reversed) {
      if (!matchesEvent(envelope, category, query)) continue;
      matched.add(envelope);
    }
    return matched;
  }, name: 'filteredTimeline');

  late final _taskGroups =
      lxComputed(() => TaskGroups(snapshot.taskTrees, executions));

  TaskGroups get taskGroups => _taskGroups();

  void openTaskGroup(TaskGroupKey? group) {
    Levit.batch(() {
      taskGroupSelection.value = group;
      selectExecution(null);
      taskStatus.value = null;
    });
  }

  void openExecution(TaskGroupKey group, String executionId) {
    Levit.batch(() {
      taskGroupSelection.value = group;
      selectExecution(executionId);
    });
  }

  void selectExecution(String? id) {
    _snapshot.taskHistory.select(id);
    _liveWhilePaused?.taskHistory.select(id);
    taskSelection.value = id;
  }

  /// Creates an inspector controller backed by [_client].
  LevitInspectorController(this._client, {bool ownsClient = true})
      : _ownsClient = ownsClient;

  /// Current redacted shadow state reconstructed from snapshot + live events.
  LevitStateSnapshot get snapshot => _snapshot;

  /// Unmodifiable view of recent error summaries.
  List<Map<String, dynamic>> get recentErrors =>
      List.unmodifiable(_recentErrors);

  /// Live deterministic diagnostic findings computed from [snapshot].
  List<LevitDiagnosticFinding> get findings => _findings();

  /// Whether any active diagnostic finding has error severity.
  bool get hasErrorFindings =>
      findings.any((f) => f.severity == LevitDiagnosticSeverity.error);

  /// Filtered timeline events in reverse-chronological order (newest first).
  List<LevitEventEnvelope> get filteredTimeline => _filteredTimeline();

  @override
  void onInit() {
    super.onInit();
    own(_client.events.listen(_handleIncomingEvent));
    own(
      _client.connectionChanges.listen((connected) {
        if (connected) {
          unawaited(refresh());
        } else {
          attached.value = false;
        }
      }),
    );
    unawaited(refresh());
  }

  /// Hydrates the client snapshot and history from the connected target isolate.
  Future<void> refresh() async {
    if (isClosed) return;
    final pending = ListQueue<LevitEventEnvelope>.from(
        _duringRefresh ?? const <LevitEventEnvelope>[]);
    _duringRefresh = pending;
    loading.value = true;
    errorMessage.value = null;
    try {
      final result = await _client.fetchSnapshot();
      if (isClosed || !identical(pending, _duringRefresh)) return;

      attached.value = result.attached;
      droppedEvents.value = result.droppedEvents;

      final nextSnapshot = LevitStateSnapshot(
        maxEvents: maxTimelineEvents,
        maxVariables: 4096,
      )
        ..supportsInspection = false
        ..supportsReactiveDetails = false;
      if (result.attached && result.snapshot != null) {
        final session = result.snapshot!['sessionId'] as String?;
        _selectSession(session);
        nextSnapshot.taskHistory.select(taskSelection.value);
        nextSnapshot.applyEnvelope(
          LevitEventEnvelope({
            'sessionId': session ?? 'devtools',
            'seq': 0,
            'timestamp': DateTime.now().toUtc().toIso8601String(),
            'type': 'snapshot',
            'category': 'system',
            'state': result.snapshot,
          }),
        );
        final history = await _client.fetchHistory(limit: maxTimelineEvents);
        if (isClosed || !identical(pending, _duringRefresh)) return;
        nextSnapshot.taskHistory.select(taskSelection.value);
        _mergeTaskHistory(nextSnapshot,
            (_liveWhilePaused ?? _snapshot).taskHistory.events, session);
        _mergeTaskHistory(nextSnapshot, _overflowTasks, session);
        _overflowTasks.clear();
        final ordered = <int, LevitEventEnvelope>{
          for (final event in [...history, ...pending])
            if (session == null || event.sessionId == session) event.seq: event,
        };
        final snapshotSeq = nextSnapshot.lastSeq;
        final events = ordered.values.toList()
          ..sort((a, b) => a.seq.compareTo(b.seq));
        for (final event in events) {
          final seq = event.seq;
          watchList?.observe(event);
          if (seq > snapshotSeq &&
              (snapshotSeq >= 0 || pending.contains(event))) {
            nextSnapshot.applyEnvelope(event);
          } else {
            nextSnapshot.retainHistory(event);
          }
        }
        watchList?.reconcile(nextSnapshot);
        pending.clear();
      }

      _snapshot = nextSnapshot;
      _recentErrors
        ..clear()
        ..addAll(result.recentErrors.take(maxRecentErrors));
      _liveWhilePaused = null;
      _pausedErrors.clear();
      pausedCount.value = 0;

      revision.value++;
      if (selection.value != null &&
          !explorer.objects.containsKey(selection.value)) {
        selection.value = null;
        detailOnMobile.value = false;
        _clearDetailSearch();
      }
    } catch (error) {
      if (!isClosed && identical(_duringRefresh, pending)) {
        errorMessage.value = '$error';
      }
    } finally {
      if (!isClosed && identical(_duringRefresh, pending)) {
        _duringRefresh = null;
        _mergeTaskHistory(_liveWhilePaused ?? _snapshot, _overflowTasks,
            watchList?.sessionId);
        _overflowTasks.clear();
        for (final event in pending) {
          _handleIncomingEvent(event);
        }
        loading.value = false;
      }
    }
  }

  void _mergeTaskHistory(LevitStateSnapshot target,
      Iterable<LevitEventEnvelope> events, String? session) {
    for (final event in events) {
      if (event.sessionId == session) target.taskHistory.retain(event);
    }
  }

  void _handleIncomingEvent(LevitEventEnvelope envelope) {
    if (isClosed) return;
    final pending = _duringRefresh;
    if (pending != null) {
      if (pending.length == maxTimelineEvents) {
        final oldest = pending.removeFirst();
        watchList?.observe(oldest);
        if (matchesEvent(oldest, 'tasks', '')) {
          if (_overflowTasks.length == maxTimelineEvents) {
            _overflowTasks.removeFirst();
          }
          _overflowTasks.add(oldest);
        }
      }
      pending.add(envelope);
      return;
    }
    if (watchList != null && watchList!.sessionId != envelope.sessionId) {
      unawaited(refresh());
      return;
    }
    _selectSession(envelope.sessionId);
    watchList?.observe(envelope);
    if (!attached.value) {
      attached.value = true;
    }
    final live = paused.value
        ? (_liveWhilePaused ??= _copySnapshot(_snapshot, _snapshot.events))
        : _snapshot;
    if (envelope.seq <= live.lastSeq) return;
    final priorTasks = envelope.type == 'snapshot'
        ? live.taskHistory.events
        : const <LevitEventEnvelope>[];
    live.applyEnvelope(envelope);
    _mergeTaskHistory(live, priorTasks, envelope.sessionId);
    if (envelope.type == 'snapshot') watchList?.reconcile(live);
    final errorSummary = LevitSnapshotDiagnostics.extractErrorSummary(envelope);
    if (errorSummary != null) {
      final errors = paused.value ? _pausedErrors : _recentErrors;
      if (errors.length == maxRecentErrors) errors.removeFirst();
      errors.add(errorSummary);
    }
    if (paused.value) {
      if (envelope.type == 'snapshot') {
        for (final variable
            in live.variables.values.where((v) => v.isSensitive)) {
          _redactPausedVariable(variable);
        }
      } else if (envelope.type == 'reactive_metadata' &&
          envelope.data['isSensitive'] == true) {
        final id = int.tryParse('${envelope.data['reactiveId']}');
        final variable = live.variables[id];
        if (variable != null) _redactPausedVariable(variable);
      }
      if (pausedCount.value < maxTimelineEvents) pausedCount.value++;
    }
    revision.value++;
  }

  void _redactPausedVariable(LevitReactiveModel live) {
    final visible = _snapshot.variables[live.id];
    if (visible != null) {
      visible.isSensitive = true;
      visible.value = live.value;
      visible.views.clear();
    }
    _snapshot.scrubSensitiveReactive(live.id.toString());
  }

  /// Pauses the displayed timeline. Watches continue to use the live graph.
  void togglePause() {
    paused.value = !paused.value;
    if (paused.value) return;
    _snapshot = _liveWhilePaused ?? _snapshot;
    _liveWhilePaused = null;
    _recentErrors.addAll(_pausedErrors);
    while (_recentErrors.length > maxRecentErrors) {
      _recentErrors.removeFirst();
    }
    _pausedErrors.clear();
    pausedCount.value = 0;
    revision.value++;
  }

  LevitStateSnapshot _copySnapshot(
      LevitStateSnapshot source, Iterable<LevitEventEnvelope> history) {
    final next = LevitStateSnapshot(maxEvents: maxTimelineEvents);
    next.taskHistory.select(taskSelection.value);
    next.applyEnvelope(LevitEventEnvelope({
      'sessionId': watchList?.sessionId ?? 'devtools',
      'seq': 0,
      'type': 'snapshot',
      'category': 'system',
      'state': source.toJson(),
    }));
    for (final event in history) {
      next.retainHistory(event);
    }
    return next;
  }

  /// Clears locally retained timeline history without modifying the target app.
  void clearLocalTimeline() {
    final live = _liveWhilePaused;
    if (live != null) {
      _liveWhilePaused = _copySnapshot(
          live, live.events.where((e) => e.seq > _snapshot.lastSeq));
    }
    _snapshot = _copySnapshot(_snapshot, const []);
    revision.value++;
  }

  bool matchesEvent(LevitEventEnvelope e, String? filter, String query) {
    final d = e.data;
    final matches = switch (filter) {
      null => true,
      'tasks' => d['namespace'] == 'levit.tasks' && d['name'] == 'transition',
      'diagnostics' => e.category == 'error' ||
          (e.type == 'log' &&
              (d['level'] == 'error' || d['level'] == 'fatal')) ||
          e.type == 'scope_progress' ||
          e.type == 'listener_add' ||
          e.type == 'listener_remove',
      'updates' => e.type == 'state_change' || e.type == 'batch',
      'workers' =>
        e.type == 'state_change' && d.containsKey('workerStatisticsEnabled'),
      'subscriptions' =>
        e.type == 'listener_add' || e.type == 'listener_remove',
      'creation' =>
        const {'scope_create', 'di_register', 'reactive_init'}.contains(e.type),
      _ => e.category == filter,
    };
    return matches &&
        (query.isEmpty ||
            ('#${e.seq} ${e.encode()}')
                .toLowerCase()
                .contains(query.toLowerCase()));
  }

  Map<String, List<LevitEventEnvelope>> get executions {
    revision();
    final grouped = <String, List<LevitEventEnvelope>>{};
    for (final e in snapshot.taskHistory.events) {
      final id = e.data['attributes']['executionId'] as String;
      (grouped[id] ??= []).add(e);
    }
    for (final start in snapshot.activeIsolates.values) {
      final id = start.data['attributes']['executionId'] as String;
      final history = grouped.putIfAbsent(id, () => []);
      if (!history.any((event) => event.seq == start.seq)) {
        final index = history.indexWhere((event) => event.seq > start.seq);
        history.insert(index < 0 ? history.length : index, start);
      }
    }
    return grouped;
  }

  /// Builds a concise single-line summary for a timeline [envelope].
  String summarizeEvent(LevitEventEnvelope envelope) {
    final data = envelope.data;
    if (envelope.type == 'log') {
      return '${data['level'] ?? 'log'} · ${data['data'] ?? data['error'] ?? ''}';
    }
    if (matchesEvent(envelope, 'tasks', '') && data['attributes'] is Map) {
      final a = data['attributes'] as Map;
      if (a['isolateStep'] != null) {
        final step = "Isolate step ${a['isolateStep']}";
        final us = a['isolateDurationUs'];
        final detail = a['transition'] == 'isolateStarted'
            ? 'started'
            : "${a['isolateOutcome']}${us == null ? ' before startup' : ' · $us µs'}";
        return "${a['taskId']} · $step · $detail · attempt ${a['attempt']}";
      }
      return "${a['taskId']} · ${a['transition']} · attempt ${a['attempt']}";
    }
    if (envelope.type == 'state_change') {
      final name = data['name'] ?? data['reactiveId'];
      return '$name: ${data['oldValue']} → ${data['newValue']}';
    }
    if (data['scopeName'] != null) {
      return 'scope: ${data['scopeName']}'
          '${data['key'] != null ? ' • ${data['key']}' : ''}';
    }
    if (data['error'] != null) return 'error: ${data['error']}';
    if (data['name'] != null) return '${data['name']}';
    return data['timestamp']?.toString() ?? '';
  }

  /// Exports a pretty-printed, redacted JSON snapshot for sharing/bug reports.
  String exportRedactedJson() {
    const encoder = JsonEncoder.withIndent('  ');
    return encoder.convert({
      'snapshot': _snapshot.toJson(),
      'recentErrors': recentErrors,
      'findings': findings.map((f) => f.toJson()).toList(),
      'droppedEvents': droppedEvents.value,
    });
  }

  @override
  Future<void> onClose() async {
    if (_ownsClient) {
      await _client.dispose();
    }
    await super.onClose();
  }
}
