import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:levit_flutter/levit_flutter.dart';
import 'package:levit_monitor/spi.dart';

import '../client/devtools_client.dart';
import 'explorer_model.dart';

/// Owns the target-app connection, redacted [LevitStateSnapshot], live event
/// buffering, pause/resume freezing, conditional watches, and domain-specific
/// invalidation signals.
class InspectorSessionController extends LevitController with LevitTasksMixin {
  /// Maximum history events retained in the DevTools UI buffer.
  static const int maxTimelineEvents = 500;

  /// Maximum error summaries retained in the DevTools UI buffer.
  static const int maxRecentErrors = 50;

  InspectorSessionController(this._client);

  final LevitDevToolsClient _client;

  LevitStateSnapshot _snapshot = _createEmptySnapshot();
  final ListQueue<Map<String, dynamic>> _recentErrors = ListQueue();

  // Freeze the visible timeline while continuing to track the live graph.
  LevitStateSnapshot? _liveWhilePaused;
  final _pausedErrors = ListQueue<Map<String, dynamic>>();

  /// Watches are owned by this inspector and bound to the selected session.
  LevitWatchList? watchList;
  ListQueue<LevitEventEnvelope>? _duringRefresh;
  final _overflowTasks = ListQueue<LevitEventEnvelope>();
  final _overflowDiagnostics = ListQueue<LevitEventEnvelope>();
  String? _selectedExecutionId;

  static LevitStateSnapshot _createEmptySnapshot() => LevitStateSnapshot(
        maxEvents: maxTimelineEvents,
        maxVariables: 4096,
      )
        ..supportsInspection = false
        ..supportsReactiveDetails = false;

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

  /// Total dropped events reported by the target isolate.
  final droppedEvents = 0.lx.named('droppedEvents');

  /// Monotonic counter incremented on any snapshot/timeline/watch update.
  final revision = 0.lx.named('revision');

  /// Incremented only when the ownership graph, reactives, or errors change.
  final graphRevision = 0.lx.named('graphRevision');

  /// Incremented when retained timeline history changes.
  final timelineRevision = 0.lx.named('timelineRevision');

  /// Incremented only when task transitions, task trees, or snapshots update.
  final taskRevision = 0.lx.named('taskRevision');

  /// Incremented when watch rules, hits, or session watch state change.
  final watchRevision = 0.lx.named('watchRevision');

  /// Incremented when the connected target session ID changes.
  final sessionRevision = 0.lx.named('sessionRevision');

  /// Incremented when a full snapshot [refresh] completes.
  final refreshRevision = 0.lx.named('refreshRevision');

  late final _explorer = lxComputed(() {
    graphRevision();
    return ExplorerModel(_snapshot);
  }, name: 'explorer');

  late final _watchCount = lxComputed(() {
    watchRevision();
    return watchList?.watches.length ?? 0;
  }, name: 'watchCount');

  late final _sessionId = lxComputed(() {
    sessionRevision();
    return watchList?.sessionId;
  }, name: 'sessionId');

  /// Derived ownership tree model built from the latest graph snapshot.
  ExplorerModel get explorer => _explorer();

  /// Active watch count for focused toolbar updates.
  int get watchCount => _watchCount();

  /// Active target session identifier, if any.
  String? get sessionId => _sessionId();

  String? _snapshotSessionId;

  /// Identity supplied with the visible snapshot. A retained watch list can
  /// outlive a refresh against an older producer that omits this field.
  String? get snapshotSessionId {
    refreshRevision();
    return _snapshotSessionId;
  }

  /// Current redacted shadow state reconstructed from snapshot + live events.
  LevitStateSnapshot get snapshot => _snapshot;

  /// Unmodifiable view of recent error summaries.
  List<Map<String, dynamic>> get recentErrors =>
      List.unmodifiable(_recentErrors);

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

  /// Dismisses the active refresh error banner.
  void dismissError() => errorMessage.value = null;

  /// Keeps retained task history pinned to the currently inspected execution.
  void selectExecutionHistory(String? id) {
    _selectedExecutionId = id;
    _snapshot.taskHistory.select(id);
    _liveWhilePaused?.taskHistory.select(id);
  }

  /// Arms a watch from user-entered JSON (strings use double quotes).
  void armWatch(int id, String op, String json) {
    final list = watchList;
    if (list == null || !attached.value || loading.value) {
      throw StateError('Waiting for a connected session.');
    }
    list.create(_liveWhilePaused ?? _snapshot, id, op, jsonDecode(json));
    Levit.batch(() {
      watchRevision.value++;
      revision.value++;
    });
  }

  /// Removes a watch from this inspector.
  void removeWatch(int id) {
    watchList?.remove(id);
    Levit.batch(() {
      watchRevision.value++;
      revision.value++;
    });
  }

  void _selectSession(String? nextSessionId) {
    if (nextSessionId == null || watchList?.sessionId == nextSessionId) return;
    watchList = LevitWatchList(nextSessionId);
    _selectedExecutionId = null;
    _liveWhilePaused = null;
    _pausedErrors.clear();
    Levit.batch(() {
      pausedCount.value = 0;
      watchRevision.value++;
      sessionRevision.value++;
    });
  }

  /// Hydrates the client snapshot and history from the connected target isolate.
  ///
  /// Uses [LevitTasksMixin.runLatestOrNull] so overlapping refreshes cancel
  /// stale fetches cooperatively and controller teardown drains in-flight work.
  Future<void> refresh() async {
    if (isClosing || isClosed) return;
    await runLatestOrNull('refresh', (task) async {
      final pending = ListQueue<LevitEventEnvelope>.from(
        _duringRefresh ?? const <LevitEventEnvelope>[],
      );
      _duringRefresh = pending;
      Levit.batch(() {
        loading.value = true;
        errorMessage.value = null;
      });

      try {
        final result = await _client.fetchSnapshot();
        if (task.isCancelled ||
            isClosing ||
            isClosed ||
            !identical(pending, _duringRefresh)) {
          return;
        }

        final nextSnapshot = _createEmptySnapshot();
        final errors = result.recentErrors;
        final nextErrors = ListQueue<Map<String, dynamic>>.from(
          errors.skip(errors.length > maxRecentErrors
              ? errors.length - maxRecentErrors
              : 0),
        );
        String? session;
        if (result.attached && result.snapshot != null) {
          session = result.snapshot!['sessionId'] as String?;
          _selectSession(session);
          nextSnapshot.taskHistory.select(_selectedExecutionId);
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
          for (final label in result.inferredNames.entries) {
            final model = nextSnapshot.variables[label.key];
            if (model != null && model.name == '?' && !model.isSensitive) {
              model.inferredName = label.value;
            }
          }
          final history = await _client.fetchHistory(
            limit: maxTimelineEvents,
          );
          if (task.isCancelled ||
              isClosing ||
              isClosed ||
              !identical(pending, _duringRefresh)) {
            return;
          }
          nextSnapshot.taskHistory.select(_selectedExecutionId);
          _mergeTaskHistory(
            nextSnapshot,
            (_liveWhilePaused ?? _snapshot).taskHistory.events,
            session,
          );
          _mergeTaskHistory(nextSnapshot, _overflowTasks, session);
          _overflowTasks.clear();

          final buffered = <int, LevitEventEnvelope>{
            for (final event in [..._overflowDiagnostics, ...pending])
              if (session == null || event.sessionId == session)
                event.seq: event,
          };
          final ordered = <int, LevitEventEnvelope>{
            for (final event in history)
              if (session == null || event.sessionId == session)
                event.seq: event,
            ...buffered,
          };
          final snapshotSeq = nextSnapshot.lastSeq;
          // An empty snapshot has an explicit -1. Legacy snapshots without a
          // cursor can only be advanced by events buffered during this fetch.
          final hasCursor = result.snapshot!['lastSeq'] is int;
          final lastErrorSeq = nextErrors.lastOrNull?['seq'] as int? ?? -1;
          final events = ordered.values.toList()
            ..sort((a, b) => a.seq.compareTo(b.seq));
          for (final event in events) {
            final seq = event.seq;
            watchList?.observe(event);
            final isBuffered = buffered.containsKey(seq);
            final isNew = seq > snapshotSeq && (hasCursor || isBuffered);
            if (isNew) {
              nextSnapshot.applyEnvelope(event);
            } else {
              nextSnapshot.retainHistory(event);
            }
            // Delivery to the transport can lag the graph snapshot. Its
            // error ring therefore has a separate sequence boundary.
            if (isNew || isBuffered) {
              if (seq > lastErrorSeq) {
                _recordError(nextErrors, event);
              }
              if (event.type == 'reactive_metadata' &&
                  event.data['isSensitive'] == true) {
                _scrubErrorsFor(nextErrors, '${event.data['reactiveId']}');
              }
            }
          }
          watchList?.reconcile(nextSnapshot);
          pending.clear();
          _overflowDiagnostics.clear();
        }

        _snapshot = nextSnapshot;
        _snapshotSessionId = session;
        _recentErrors
          ..clear()
          ..addAll(nextErrors);
        for (final variable
            in nextSnapshot.variables.values.where((v) => v.isSensitive)) {
          _scrubErrorsFor(_recentErrors, variable.id.toString());
        }
        _liveWhilePaused = null;
        _pausedErrors.clear();

        Levit.batch(() {
          attached.value = result.attached;
          droppedEvents.value = result.droppedEvents;
          pausedCount.value = 0;
          graphRevision.value++;
          timelineRevision.value++;
          taskRevision.value++;
          watchRevision.value++;
          revision.value++;
          refreshRevision.value++;
        });
      } catch (error) {
        if (!task.isCancelled &&
            !isClosing &&
            !isClosed &&
            identical(_duringRefresh, pending)) {
          errorMessage.value = '$error';
        }
      } finally {
        if (!task.isCancelled &&
            !isClosing &&
            !isClosed &&
            identical(_duringRefresh, pending)) {
          _duringRefresh = null;
          _mergeTaskHistory(
            _liveWhilePaused ?? _snapshot,
            _overflowTasks,
            watchList?.sessionId,
          );
          _overflowTasks.clear();
          Levit.batch(() {
            for (final event in _overflowDiagnostics.followedBy(pending)) {
              _handleIncomingEvent(event);
            }
            _overflowDiagnostics.clear();
            loading.value = false;
          });
        }
      }
    });
  }

  void _mergeTaskHistory(
    LevitStateSnapshot target,
    Iterable<LevitEventEnvelope> events,
    String? session,
  ) {
    for (final event in events) {
      if (event.sessionId == session) target.taskHistory.retain(event);
    }
  }

  void _handleIncomingEvent(LevitEventEnvelope envelope) {
    if (isClosing || isClosed) return;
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
        } else if (LevitSnapshotDiagnostics.extractErrorSummary(oldest) !=
                null ||
            (oldest.type == 'reactive_metadata' &&
                oldest.data['isSensitive'] == true)) {
          // Keep errors and later sensitivity changes when ordinary traffic
          // fills the timeline before the history response arrives.
          if (_overflowDiagnostics.length == maxRecentErrors) {
            _overflowDiagnostics.removeFirst();
          }
          _overflowDiagnostics.add(oldest);
        }
      }
      pending.add(envelope);
      return;
    }
    if (watchList != null && watchList!.sessionId != envelope.sessionId) {
      unawaited(refresh());
      return;
    }

    Levit.batch(() {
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

      final isError =
          _recordError(paused.value ? _pausedErrors : _recentErrors, envelope);

      var redactedPaused = false;
      if (envelope.type == 'snapshot') {
        for (final variable
            in live.variables.values.where((v) => v.isSensitive)) {
          final idStr = variable.id.toString();
          _scrubErrorsFor(_recentErrors, idStr);
          _scrubErrorsFor(_pausedErrors, idStr);
          if (paused.value) {
            _redactPausedVariable(variable);
            redactedPaused = true;
          }
        }
      } else if (envelope.type == 'reactive_metadata' &&
          envelope.data['isSensitive'] == true) {
        final rawId = envelope.data['reactiveId'];
        if (rawId != null) {
          final idStr = rawId.toString();
          _scrubErrorsFor(_recentErrors, idStr);
          _scrubErrorsFor(_pausedErrors, idStr);
        }
        if (paused.value) {
          final id = int.tryParse('$rawId');
          final variable = live.variables[id];
          if (variable != null) {
            _redactPausedVariable(variable);
            redactedPaused = true;
          }
        }
      }
      if (paused.value && pausedCount.value < maxTimelineEvents) {
        pausedCount.value++;
      }

      final hasWatches = watchList?.watches.isNotEmpty ?? false;
      final watchRelevant = hasWatches &&
          const {'state_change', 'batch', 'reactive_dispose', 'snapshot'}
              .contains(envelope.type);
      if (watchRelevant) {
        watchRevision.value++;
      }

      if (paused.value) {
        if (redactedPaused) {
          graphRevision.value++;
          timelineRevision.value++;
        }
      } else {
        timelineRevision.value++;
        final isTaskEvent = envelope.type == 'snapshot' ||
            (envelope.type == 'custom' &&
                envelope.data['namespace'] == 'levit.tasks');
        if (isTaskEvent) {
          taskRevision.value++;
        }
        final affectsGraph =
            (envelope.type != 'log' && envelope.type != 'custom') || isError;
        if (affectsGraph) {
          graphRevision.value++;
        }
      }
      revision.value++;
    });
  }

  bool _recordError(
      ListQueue<Map<String, dynamic>> errors, LevitEventEnvelope event) {
    final summary = LevitSnapshotDiagnostics.extractErrorSummary(event);
    if (summary == null) return false;
    if (errors.length == maxRecentErrors) errors.removeFirst();
    errors.add(summary);
    return true;
  }

  void _scrubErrorsFor(
    ListQueue<Map<String, dynamic>> queue,
    String reactiveId,
  ) {
    if (queue.isEmpty) return;
    final updated = queue.map((entry) {
      if (entry['reactiveId']?.toString() != reactiveId) return entry;
      return <String, dynamic>{
        ...entry,
        if (entry.containsKey('error')) 'error': '***',
        if (entry.containsKey('stackTrace')) 'stackTrace': '***',
      };
    }).toList(growable: false);
    queue
      ..clear()
      ..addAll(updated);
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
    Levit.batch(() {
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
      graphRevision.value++;
      timelineRevision.value++;
      taskRevision.value++;
      watchRevision.value++;
      revision.value++;
    });
  }

  LevitStateSnapshot _copySnapshot(
    LevitStateSnapshot source,
    Iterable<LevitEventEnvelope> history,
  ) {
    final next = LevitStateSnapshot(maxEvents: maxTimelineEvents);
    next.taskHistory.select(_selectedExecutionId);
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
        live,
        live.events.where((e) => e.seq > _snapshot.lastSeq),
      );
    }
    _snapshot = _copySnapshot(_snapshot, const []);
    Levit.batch(() {
      timelineRevision.value++;
      revision.value++;
    });
  }

  /// Evaluates whether an event envelope matches a category filter and query.
  bool matchesEvent(LevitEventEnvelope e, String? filter, String query) {
    final d = e.data;
    final matches = switch (filter) {
      null => true,
      'tasks' => d['namespace'] == 'levit.tasks' && d['name'] == 'transition',
      'diagnostics' => e.type == 'reactive_error' ||
          e.type == 'di_instance_init_failed' ||
          e.category == 'error' ||
          (e.type == 'log' &&
              (d['level'] == 'error' || d['level'] == 'fatal')) ||
          e.type == 'scope_progress' ||
          e.type == 'listener_add' ||
          e.type == 'listener_remove',
      'error' => e.type == 'reactive_error' || e.category == 'error',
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

  /// Exports the current redacted snapshot with an optional frozen comparison.
  /// The comparison carries its own endpoints and may predate the live state.
  String exportRedactedJson(List<LevitDiagnosticFinding> findings,
      {LevitSnapshotComparison? comparison}) {
    const encoder = JsonEncoder.withIndent('  ');
    return encoder.convert({
      'snapshot': _snapshot.toJson(),
      'recentErrors': recentErrors,
      'findings': findings.map((f) => f.toJson()).toList(),
      if (comparison != null && comparison.sessionId == snapshotSessionId)
        'comparison': comparison.toJson(),
      'droppedEvents': droppedEvents.value,
    });
  }
}
