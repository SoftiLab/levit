/// @docImport 'websocket_relay.dart';
library;

import 'dart:collection';

import 'package:levit_monitor/levit_monitor.dart' show LevitMonitor;
import 'package:levit_monitor/spi.dart';

/// State and telemetry metadata for one monitored Levit application session.
///
/// {@category Session & Diagnostics}
final class LevitMcpSession {
  /// Stable session identifier reported by the producer or assigned on connect.
  final String sessionId;

  /// Optional human-readable application identifier (`?appId=`).
  String? appId;

  /// Whether at least one producer WebSocket is currently attached.
  bool connected;

  /// Timestamp when this session was first created.
  final DateTime createdAt;

  /// Timestamp of the most recent connection or event activity.
  DateTime lastActivityAt;

  /// Total number of envelopes applied to this session.
  int eventCount = 0;

  /// Bounded redacted shadow state reconstructed from incoming events.
  final LevitStateSnapshot snapshot;

  /// Conditional watches retained for this producer session by this MCP server.
  late final watchList = LevitWatchList(sessionId);
  LevitSnapshotBaseline? _baseline;

  // Bounded ring of recent diagnostic errors.
  final ListQueue<Map<String, dynamic>> _recentErrors = ListQueue();
  final Set<Object> _connections = Set<Object>.identity();

  /// Maximum error entries retained per session.
  final int maxRecentErrors;

  /// Creates a new session record initialized at [now].
  ///
  /// Allocates a bounded [LevitStateSnapshot] with [historyCapacity] events and
  /// [maxVariables] reactive variables, and caps [recentErrors] at
  /// [maxRecentErrors] (defaults to `50`).
  LevitMcpSession({
    required this.sessionId,
    this.appId,
    required this.connected,
    required DateTime now,
    required int historyCapacity,
    required int maxVariables,
    this.maxRecentErrors = 50,
  }) : createdAt = now,
       lastActivityAt = now,
       snapshot =
           LevitStateSnapshot(
               maxEvents: historyCapacity,
               maxVariables: maxVariables,
             )
             ..supportsInspection = false
             ..supportsReactiveDetails = false;

  /// Unmodifiable view of recent error summaries for this session.
  List<Map<String, dynamic>> get recentErrors =>
      List.unmodifiable(_recentErrors);

  /// Records an error payload into the bounded FIFO error ring.
  ///
  /// No-op when [maxRecentErrors] `<= 0`. Otherwise evicts the oldest entry
  /// when [maxRecentErrors] is already reached.
  void recordError(Map<String, dynamic> errorSummary) {
    if (maxRecentErrors <= 0) return;
    if (_recentErrors.length == maxRecentErrors) {
      _recentErrors.removeFirst();
    }
    _recentErrors.add(errorSummary);
  }

  /// Retroactively obfuscates retained errors belonging to [reactiveId] after
  /// sensitivity is enabled.
  void scrubSensitiveReactive(String reactiveId) {
    if (_recentErrors.isEmpty) return;
    final updated = ListQueue<Map<String, dynamic>>(_recentErrors.length);
    for (final entry in _recentErrors) {
      if (entry['reactiveId']?.toString() == reactiveId &&
          entry.containsKey('error')) {
        updated.add({
          ...entry,
          'error': LevitMonitor.obfuscate(entry['error']),
        });
      } else {
        updated.add(entry);
      }
    }
    _recentErrors
      ..clear()
      ..addAll(updated);
  }

  /// Summarizes this session for `list_sessions` and `levit://sessions`.
  /// `lastSeq` is the latest applied sequence (-1 before the first delta).
  /// `historyCapacity` applies separately to timeline events and task history.
  /// `baselineSeq` is present only while a local comparison baseline exists.
  Map<String, dynamic> toSummaryJson() => {
    'sessionId': sessionId,
    'appId': appId,
    'connected': connected,
    'lastSeq': snapshot.lastSeq,
    if (_baseline != null) 'baselineSeq': _baseline?.lastSeq,
    'historyCapacity': snapshot.maxEvents,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'lastActivityAt': lastActivityAt.toUtc().toIso8601String(),
    'eventCount': eventCount,
    'scopeCount': snapshot.scopes.length,
    'dependencyCount': snapshot.dependencies.length,
    'variableCount': snapshot.variables.length,
    'taskTreeCount': snapshot.taskTrees.length,
    'errorCount': _recentErrors.length,
    'droppedHistoryEvents': snapshot.droppedHistoryEvents,
    'droppedVariables': snapshot.droppedVariables,
  };
}

/// Internal MCP operations for one baseline per retained session.
extension SessionComparison on LevitMcpSession {
  /// Captures a connected observation. Throws [StateError] on conflict.
  LevitSnapshotBaseline captureBaseline() {
    if (!connected) throw StateError('Connect the session before capture.');
    if (_baseline != null) {
      throw StateError(
        'A baseline already exists. Compare it or call clear_baseline first.',
      );
    }
    return _baseline = LevitSnapshotBaseline.capture(sessionId, snapshot);
  }

  /// Compares retained observations. Throws [StateError] without a baseline.
  LevitSnapshotComparison compareSnapshot(int limit) {
    final baseline = _baseline;
    if (baseline == null) throw StateError('Call capture_baseline first.');
    return baseline.compare(sessionId, snapshot, limit: limit);
  }

  /// Releases the baseline, returning whether one was present.
  bool clearBaseline() {
    final hadBaseline = _baseline != null;
    _baseline = null;
    return hadBaseline;
  }
}

/// Multi-session bounded store backing [LevitWebSocketRelay] and MCP tools.
///
/// {@category Session & Diagnostics}
final class LevitSessionStore {
  /// Maximum number of tracked sessions retained simultaneously.
  final int maxSessions;

  /// Maximum number of recent events retained in each session's snapshot.
  final int historyCapacity;

  /// Maximum number of reactive variables tracked in each session's snapshot.
  final int maxVariables;
  final DateTime Function() _clock;
  final LinkedHashMap<String, LevitMcpSession> _sessions = LinkedHashMap();

  /// Creates a bounded session store.
  ///
  /// Defaults to [maxSessions] = `16`, [historyCapacity] = `500`, and
  /// [maxVariables] = `4096`. Pass [clock] to supply deterministic timestamps
  /// in tests.
  LevitSessionStore({
    this.maxSessions = 16,
    this.historyCapacity = 500,
    this.maxVariables = 4096,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// All tracked sessions in insertion order.
  List<LevitMcpSession> get sessions => List.unmodifiable(_sessions.values);

  /// Looks up a session by exact [sessionId], or returns `null`.
  LevitMcpSession? operator [](String sessionId) => _sessions[sessionId];

  /// Registers or reactivates a session when a producer connects or emits.
  ///
  /// At capacity, evicts the disconnected session that has been inactive the
  /// longest. Throws [StateError] if [maxSessions] active sessions are already
  /// connected and no disconnected session can be evicted.
  LevitMcpSession openSession(
    String sessionId, {
    String? appId,
    Object? connectionToken,
  }) {
    final now = _clock();
    final existing = _sessions[sessionId];
    if (existing != null) {
      if (connectionToken != null) {
        existing._connections.add(connectionToken);
      }
      existing.connected = true;
      existing.lastActivityAt = now;
      if (appId != null && appId.isNotEmpty) {
        existing.appId = appId;
      }
      return existing;
    }

    final evictKey = _findEvictionCandidate();
    if (_sessions.length >= maxSessions && evictKey == null) {
      throw StateError('Session capacity ($maxSessions) reached.');
    }
    if (evictKey != null) _sessions.remove(evictKey);

    final created = LevitMcpSession(
      sessionId: sessionId,
      appId: (appId != null && appId.isNotEmpty) ? appId : null,
      connected: true,
      now: now,
      historyCapacity: historyCapacity,
      maxVariables: maxVariables,
    );
    if (connectionToken != null) {
      created._connections.add(connectionToken);
    }
    _sessions[sessionId] = created;
    return created;
  }

  String? _findEvictionCandidate() {
    if (_sessions.length < maxSessions) return null;
    LevitMcpSession? idle;
    for (final session in _sessions.values) {
      if (session.connected) continue;
      if (idle == null ||
          session.lastActivityAt.isBefore(idle.lastActivityAt)) {
        idle = session;
      }
    }
    return idle?.sessionId;
  }

  /// Marks [sessionId] as disconnected while retaining its latest snapshot.
  ///
  /// When [connectionToken] is provided, the session remains connected until
  /// its last tracked connection closes.
  void markDisconnected(String sessionId, {Object? connectionToken}) {
    final session = _sessions[sessionId];
    if (session == null) return;
    if (connectionToken != null) {
      session._connections.remove(connectionToken);
      if (session._connections.isNotEmpty) return;
    } else {
      session._connections.clear();
    }
    session.connected = false;
    session.lastActivityAt = _clock();
  }

  /// Applies an incoming [envelope] to [sessionId], opening or reactivating
  /// the session automatically.
  ///
  /// Validation runs before committing a new session or evicting a
  /// disconnected session, so malformed envelopes leave the store unchanged.
  /// Non-snapshot envelopes with an integer `seq <= snapshot.lastSeq` are
  /// ignored as duplicates (while `seq: 0` is accepted on fresh sessions whose
  /// initial `lastSeq` is `-1`). Snapshot and `reactive_metadata` envelopes
  /// marking a reactive as `isSensitive: true` retroactively scrub matching
  /// entries in [LevitMcpSession.recentErrors]. A snapshot that moves the
  /// sequence backwards starts a new run: it clears the baseline and, if the
  /// state has a `lastSeq`, the recent errors, and ends every watch.
  ///
  /// Increments [LevitMcpSession.eventCount], updates
  /// [LevitMcpSession.lastActivityAt], and records failed setup, reactive
  /// errors and error or fatal logs in [LevitMcpSession.recentErrors].
  ///
  /// Throws [StateError] if [sessionId] is new and [maxSessions] connected
  /// sessions are already active.
  LevitMcpSession applyEnvelope(
    String sessionId,
    LevitEventEnvelope envelope, {
    String? appId,
    Object? connectionToken,
  }) {
    final existing = _sessions[sessionId];
    final isNew = existing == null;
    final evictKey = isNew ? _findEvictionCandidate() : null;
    if (isNew && _sessions.length >= maxSessions && evictKey == null) {
      throw StateError('Session capacity ($maxSessions) reached.');
    }

    final now = _clock();
    final session =
        existing ??
        LevitMcpSession(
          sessionId: sessionId,
          appId: (appId != null && appId.isNotEmpty) ? appId : null,
          connected: true,
          now: now,
          historyCapacity: historyCapacity,
          maxVariables: maxVariables,
        );

    final seq = envelope.data['seq'];
    final isSnapshot = envelope.type == 'snapshot';
    if (!isSnapshot && seq is int && seq <= session.snapshot.lastSeq) {
      if (!isNew) {
        if (connectionToken != null) session._connections.add(connectionToken);
        session.connected = true;
        session.lastActivityAt = now;
      }
      return session;
    }

    // Validate and apply envelope before committing new/evicted sessions.
    final previousSeq = session.snapshot.lastSeq;
    session.snapshot.applyEnvelope(envelope);
    if (isSnapshot && session.snapshot.lastSeq < previousSeq) {
      session.clearBaseline();
      // The producer restarted with the same ID. Its sequence numbers and
      // reactive IDs no longer refer to anything observed before. Without a
      // cursor in the snapshot, a restart cannot be told from a reconnect.
      if ((envelope.data['state'] as Map)['lastSeq'] is int) {
        session._recentErrors.clear();
        session.watchList.restart();
      }
    }

    if (isNew) {
      if (evictKey != null) _sessions.remove(evictKey);
      _sessions[sessionId] = session;
    }
    if (connectionToken != null) {
      session._connections.add(connectionToken);
    }
    session.connected = true;
    if (appId != null && appId.isNotEmpty) {
      session.appId = appId;
    }

    final data = envelope.data;
    if (isSnapshot) {
      session.watchList.reconcile(session.snapshot);
      for (final variable in session.snapshot.variables.values) {
        if (variable.isSensitive) {
          session.scrubSensitiveReactive(variable.id.toString());
        }
      }
    } else if (envelope.type == 'reactive_metadata' &&
        data['isSensitive'] == true &&
        data['reactiveId'] != null) {
      session.scrubSensitiveReactive(data['reactiveId'].toString());
    }
    if (seq is int && data['sessionId'] == sessionId) {
      session.watchList.observe(envelope);
    }
    session.eventCount++;
    session.lastActivityAt = now;

    final summary = LevitSnapshotDiagnostics.extractErrorSummary(envelope);
    if (summary != null) {
      session.recordError({
        ...summary,
        // Older clients read log text from this field.
        if (summary['data'] != null) 'message': summary['data'],
      });
    }
    return session;
  }

  /// Resolves a target session for an MCP tool call.
  ///
  /// When [sessionId] is omitted:
  /// - Selects the single connected session if exactly one is connected.
  /// - Otherwise selects the single retained session if exactly one exists.
  /// - Otherwise returns an explanatory error message.
  ({LevitMcpSession? session, String? error}) resolveSession(
    String? sessionId,
  ) {
    if (sessionId != null && sessionId.isNotEmpty) {
      final session = _sessions[sessionId];
      if (session == null) {
        return (
          session: null,
          error:
              'Unknown sessionId "$sessionId". '
              'Call list_sessions to see available sessions.',
        );
      }
      return (session: session, error: null);
    }

    if (_sessions.isEmpty) {
      return (
        session: null,
        error:
            'No Levit sessions have connected yet. Attach LevitMonitor with '
            'LevitWebSocketTransport.connect(...) in your app.',
      );
    }

    final connected = _sessions.values.where((s) => s.connected).toList();
    if (connected.length == 1) {
      return (session: connected.first, error: null);
    }
    if (_sessions.length == 1) {
      return (session: _sessions.values.first, error: null);
    }

    final ids = _sessions.keys.join(', ');
    return (
      session: null,
      error: 'Multiple sessions available ($ids). Specify a sessionId.',
    );
  }
}
