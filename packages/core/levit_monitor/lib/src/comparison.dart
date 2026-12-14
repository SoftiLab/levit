part of 'monitor_library.dart';

typedef _Evidence = Map<String, Object?>;
typedef _Rows = Map<Object, _Evidence>;

/// Inspector SPI for an in-memory, metadata-only observation of one session.
///
/// Captures scalar identifiers and lifecycle counters on demand. Holds no
/// references to the original models, values, previews, events or task arguments.
/// Discard the baseline when the producer session changes. Identifiers are
/// meaningful only within that session. This SPI is unstable.
///
/// {@category SPI}
final class LevitSnapshotBaseline {
  /// Producer session supplied by the inspector at capture time.
  final String sessionId;

  /// Last observed sequence, or -1 before any events.
  final int lastSeq;

  final _Rows _scopes = {};
  final _Rows _registrations = {};
  final _Rows _dependencies = {};
  final _Rows _reactives = {};
  final _Rows _isolates = {};
  final _notes = <String>{};

  /// Read-only observed counts. Active isolates are omitted for older producers.
  late final Map<String, int> counts;

  /// Copies lifecycle metadata, including at most [LevitStateSnapshot.maxDependencies]
  /// progress records in addition to the bounded scope and dependency tables.
  /// Registration keys from scope progress remain distinct from DI event keys.
  LevitSnapshotBaseline.capture(this.sessionId, LevitStateSnapshot snapshot)
      : lastSeq = snapshot.lastSeq {
    var pending = 0;
    var instances = 0;
    var listeners = 0;
    for (final scope in snapshot.scopes.values) {
      final progress = scope.progress;
      pending += scope.pendingInitializations;
      _scopes[scope.id] = Map.unmodifiable({
        'id': scope.id,
        'name': scope.name,
        'parentScopeId': scope.parentScopeId,
        'isClosing': progress['isClosing'] == true,
        'pendingInitializations': _number(progress['pendingInitializations']),
      });
      final registrations = progress['registrations'];
      if (registrations is! List) {
        _notes.add(
            'Scope progress is incomplete. Registration counts may be partial.');
        continue;
      }
      for (final row in registrations.whereType<Map>()) {
        final key = row['key'];
        if (key is! String || row['aliasOf'] != null) continue;
        if (_registrations.length >= snapshot.maxDependencies) {
          _notes.add('Registration progress reached the inspector limit.');
          break;
        }
        final owned = _number(row['ownedInstances']);
        if (row['isFactory'] == true) instances += owned;
        _registrations['${scope.id}:$key'] = Map.unmodifiable({
          'scopeId': scope.id,
          'key': key,
          'isFactory': row['isFactory'] == true,
          'isClosing': row['isClosing'] == true,
          'pendingInitializations': _number(row['pendingInitializations']),
          'ownedInstances': owned,
        });
      }
    }
    for (final dep in snapshot.dependencies.values) {
      _dependencies['${dep.scopeId}:${dep.key}'] = Map.unmodifiable({
        'scopeId': dep.scopeId,
        'key': dep.key,
        'status': dep.status.name,
        'type': dep.type.name,
        'isFactory': dep.isFactory,
        'isAsync': dep.isAsync,
        'isLazy': dep.isLazy,
      });
    }
    for (final v in snapshot.variables.values) {
      listeners += v.listenerCount;
      _reactives[v.id] = Map.unmodifiable({
        'id': v.id,
        'ownerId': v.ownerId,
        'cleanupOwnerId': v.cleanupOwnerId,
        'listenerCount': v.listenerCount,
        'viewCount': v.views.length,
        'workerSourceId': v.workerSourceId,
      });
    }
    if (snapshot.supportsIsolateActivity) {
      for (final entry in snapshot.activeIsolates.entries) {
        final start = entry.value.data['seq'];
        if (start is! int) {
          _notes.add(
              'An isolate has no start sequence. Its continuity is unknown.');
        }
        _isolates[entry.key] = Map.unmodifiable({
          'executionId': entry.key,
          'startSeq': start is int ? start : null,
        });
      }
    } else {
      _notes.add('Isolate activity unavailable at one or both observations.');
    }
    if (snapshot.droppedVariables > 0) {
      _notes.add(
          'Reactive records were evicted. Missing IDs may reflect retention limits.');
    }
    if (_scopes.length >= snapshot.maxScopes ||
        _dependencies.length >= snapshot.maxDependencies ||
        _isolates.length >= snapshot.maxActiveIsolates) {
      _notes.add(
          'A snapshot table reached capacity. Some records may be missing.');
    }
    counts = Map.unmodifiable({
      'scopes': _scopes.length,
      'dependencies': _dependencies.length,
      'registrations': _registrations.length,
      'factoryInstances': instances,
      'pendingInitializations': pending,
      'reactives': _reactives.length,
      'listeners': listeners,
      if (snapshot.supportsIsolateActivity) 'activeIsolates': _isolates.length,
    });
  }

  static int _number(Object? value) => value is int ? value : 0;

  /// Compares this baseline with the current retained state without advancing it.
  ///
  /// Throws [StateError] for a different session or earlier cursor, and
  /// [RangeError] for a per-category sample [limit] outside 1–50 (default 10).
  /// Scope and reactive IDs identify instances. Registrations identify slots,
  /// so replacing the object in a slot with identical metadata is invisible.
  /// Only a newer cursor produces findings. A finding describes observations
  /// at two endpoints and cannot establish continuous activity or a leak.
  LevitSnapshotComparison compare(String sessionId, LevitStateSnapshot snapshot,
      {int limit = 10}) {
    RangeError.checkValueInInterval(limit, 1, 50, 'limit');
    if (this.sessionId != sessionId || snapshot.lastSeq < lastSeq) {
      throw StateError(
          'Session changed or sequence moved backwards. Clear the baseline and capture again.');
    }
    final now = LevitSnapshotBaseline.capture(sessionId, snapshot);
    return LevitSnapshotComparison._(this, now, limit);
  }
}

/// Unstable inspector SPI for the difference between two retained observations.
///
/// Totals cover all captured rows, including those outside the evidence samples.
/// A removal means the row is absent from the second observation. For example,
/// scope disposal can prune a reactive without an individual close event.
///
/// {@category SPI}
final class LevitSnapshotComparison {
  /// Producer session common to both endpoints.
  final String sessionId;

  /// Inclusive cursor at baseline capture.
  final int baselineSeq;

  /// Inclusive cursor at comparison time.
  final int lastSeq;

  /// Before, after and signed delta per counter available at both endpoints.
  final totals = <String, Map<String, int>>{};

  /// Changed tables only. Each included added, removed or changed group
  /// contains a full count and a bounded sample sorted by ID or slot key.
  final changes = <String, Map<String, dynamic>>{};

  /// Lifecycle leads with bounded evidence, independent of the live health check.
  final findings = <LevitDiagnosticFinding>[];

  /// Missing capabilities, incomplete progress or possible retention losses.
  final List<String> notes;

  LevitSnapshotComparison._(
      LevitSnapshotBaseline before, LevitSnapshotBaseline after, int limit)
      : sessionId = before.sessionId,
        baselineSeq = before.lastSeq,
        lastSeq = after.lastSeq,
        notes = {...before._notes, ...after._notes}.toList() {
    for (final entry in before.counts.entries) {
      final current = after.counts[entry.key];
      if (current == null) continue;
      totals[entry.key] = {
        'before': entry.value,
        'after': current,
        'delta': current - entry.value
      };
    }

    final closing = _Sample(limit);
    final pending = _Sample(limit);
    final factories = _Sample(limit);
    final listeners = _Sample(limit);
    final unowned = _Sample(limit);
    final lostCleanup = _Sample(limit);
    final isolates = _Sample(limit);

    void diff(String name, _Rows oldRows, _Rows newRows,
        [void Function(_Evidence?, _Evidence)? observe]) {
      final added = _Sample(limit);
      final removed = _Sample(limit);
      final changed = _Sample(limit);
      final ids = {...oldRows.keys, ...newRows.keys}.toList()
        ..sort((a, b) => a is int
            ? a.compareTo(b as int)
            : (a as String).compareTo(b as String));
      for (final id in ids) {
        final old = oldRows[id];
        final current = newRows[id];
        if (current == null) {
          removed.add(old!);
          continue;
        }
        if (old == null) {
          added.add(current);
        } else if (current.keys.any((key) => current[key] != old[key])) {
          changed.add({'before': old, 'after': current});
        }
        if (lastSeq > baselineSeq) observe?.call(old, current);
      }
      final groups = {
        if (added.count > 0) 'added': added.json,
        if (removed.count > 0) 'removed': removed.json,
        if (changed.count > 0) 'changed': changed.json,
      };
      if (groups.isNotEmpty) changes[name] = groups;
    }

    void checkPending(_Evidence old, _Evidence current) {
      if ((old['pendingInitializations'] as int) > 0 &&
          (current['pendingInitializations'] as int) > 0) {
        pending.add({
          'scopeId': current['scopeId'] ?? current['id'],
          if (current.containsKey('key')) 'key': current['key'],
          'before': old['pendingInitializations'],
          'after': current['pendingInitializations']
        });
      }
    }

    diff('scopes', before._scopes, after._scopes, (old, current) {
      if (old == null) return;
      if (old['isClosing'] == true && current['isClosing'] == true) {
        closing.add(current);
      }
      checkPending(old, current);
    });
    diff('dependencies', before._dependencies, after._dependencies);
    diff('registrations', before._registrations, after._registrations,
        (old, current) {
      if (old == null) return;
      checkPending(old, current);
      if (old['isFactory'] == true &&
          current['isFactory'] == true &&
          (current['ownedInstances'] as int) > (old['ownedInstances'] as int)) {
        factories.add({
          'scopeId': current['scopeId'],
          'key': current['key'],
          'before': old['ownedInstances'],
          'after': current['ownedInstances']
        });
      }
    });
    diff('reactives', before._reactives, after._reactives, (old, current) {
      final count = current['listenerCount'] as int;
      if (old == null) {
        if (count > 0 &&
            const {null, '', '?'}.contains(current['ownerId']) &&
            current['cleanupOwnerId'] == null) {
          unowned.add(current);
        }
        return;
      }
      if (count > 0 &&
          old['cleanupOwnerId'] != null &&
          current['cleanupOwnerId'] == null) {
        lostCleanup.add({
          'id': current['id'],
          'previousCleanupOwnerId': old['cleanupOwnerId'],
          'listenerCount': count
        });
      }
      if (count > (old['listenerCount'] as int)) {
        listeners.add({
          'id': current['id'],
          'before': old['listenerCount'],
          'after': count
        });
      }
    });
    if (totals.containsKey('activeIsolates')) {
      diff('activeIsolates', before._isolates, after._isolates, (old, current) {
        if (current['startSeq'] != null &&
            old?['startSeq'] == current['startSeq']) {
          isolates.add(current);
        }
      });
    }

    void report(_Sample evidence, String code, String message) {
      if (evidence.count == 0) return;
      findings.add(LevitDiagnosticFinding(
          code: code,
          severity: LevitDiagnosticSeverity.info,
          message: '${evidence.count} $message',
          details: evidence.json));
    }

    report(closing, 'persistent_closing_scopes',
        'scope(s) were closing at both observations.');
    report(pending, 'persistent_pending',
        'scope or registration slot(s) had pending work at both observations.');
    report(factories, 'factory_growth',
        'factory slot(s) owned more instances at comparison time.');
    report(
        listeners, 'listener_growth', 'existing reactive(s) gained listeners.');
    report(unowned, 'new_unowned_listeners',
        'new reactive(s) had listeners without observed ownership.');
    report(lostCleanup, 'cleanup_registration_lost',
        'reactive(s) had listeners after losing an observed cleanup registration.');
    report(isolates, 'persistent_isolates',
        'isolate start(s) were active at both observations.');
  }

  /// Serializes endpoint cursors, totals, sampled changes, findings and notes.
  Map<String, dynamic> toJson() => {
        'sessionId': sessionId,
        'baselineSeq': baselineSeq,
        'lastSeq': lastSeq,
        'totals': totals,
        'changes': changes,
        'findings': [for (final finding in findings) finding.toJson()],
        'notes': notes,
      };
}

final class _Sample {
  _Sample(this.limit);
  final int limit;
  final _items = <_Evidence>[];
  int count = 0;

  void add(_Evidence item) {
    count++;
    if (_items.length < limit) _items.add(item);
  }

  Map<String, dynamic> get json => {'count': count, 'sample': _items};
}
