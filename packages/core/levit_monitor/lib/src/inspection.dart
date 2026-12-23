part of 'monitor_library.dart';

/// Searchable one-hop relationships in a single session's snapshot.
///
/// IDs are opaque and can be passed back as an anchor for either direction.
/// {@category SPI}
extension LevitDependencyInspection on LevitStateSnapshot {
  /// Searches live nodes or lists one-hop neighbors of [anchor], filtered by
  /// [query] and capped at [limit] returned nodes.
  ///
  /// Returns a JSON-ready map containing `'viewSubscriptionsAvailable'`,
  /// `'reactiveDetailsAvailable'`, `'total'`, `'nodes'` (each with `'id'`,
  /// `'kind'`, `'name'`, optional `'reactiveId'`, plus `'relation'` in
  /// `{'owns', 'observes', 'reads'}` and `'direction'` in
  /// `{'outgoing', 'incoming'}` when [anchor] is provided), and optional
  /// `'anchor'`.
  ///
  /// Throws a [StateError] if [anchor] does not match a known node in this
  /// snapshot.
  Map<String, dynamic> inspectDependencies({
    String? anchor,
    String query = '',
    int limit = 100,
  }) {
    final nodes = <String, Map<String, dynamic>>{};
    final links = <Map<String, dynamic>>[];
    void node(String id, String kind, String name, {int? reactiveId}) {
      nodes[id] = {
        'id': id,
        'kind': kind,
        'name': name,
        if (reactiveId != null) 'reactiveId': reactiveId
      };
    }

    void edge(String from, String to, String relation) {
      if (anchor == null ||
          !nodes.containsKey(from) ||
          !nodes.containsKey(to)) {
        return;
      }
      if (anchor == from || anchor == to) {
        final outgoing = anchor == from;
        links.add({
          ...nodes[outgoing ? to : from]!,
          'relation': relation,
          'direction': outgoing ? 'outgoing' : 'incoming',
        });
      }
    }

    for (final scope in scopes.values) {
      node('scope:${scope.id}', 'scope', scope.name);
    }
    for (final entry in dependencies.entries) {
      node('registration:${entry.key}', entry.value.type.name, entry.value.key);
    }
    for (final v in variables.values) {
      node('reactive:${v.id}', 'reactive', v.name, reactiveId: v.id);
      if (v.ownerView case final owner?) {
        node(v.ownerNodeId, 'view', owner.label);
      }
      for (final view in v.views.entries) {
        node('view:${view.key}', 'view', view.value);
      }
    }
    if (anchor != null) {
      if (!nodes.containsKey(anchor)) {
        throw StateError('Unknown dependency node $anchor.');
      }
      for (final scope in scopes.values) {
        edge('scope:${scope.parentScopeId}', 'scope:${scope.id}', 'owns');
      }
      for (final entry in dependencies.entries) {
        edge('scope:${entry.value.scopeId}', 'registration:${entry.key}',
            'owns');
      }
      for (final v in variables.values) {
        final id = 'reactive:${v.id}';
        if (v.ownerView != null) {
          edge('scope:${v.scopeId}', v.ownerNodeId, 'owns');
        }
        edge(v.ownerNodeId, id, 'owns');
        if (v.workerSourceId case final int source) {
          edge(id, 'reactive:$source', 'observes');
        }
        for (final upstream in v.dependencies) {
          edge(id, 'reactive:$upstream', 'reads');
        }
        for (final view in v.views.keys) {
          edge('view:$view', id, 'observes');
        }
      }
    }
    final needle = query.trim().toLowerCase();
    final matches = (anchor == null ? nodes.values : links)
        .where((n) => '${n['name']} ${n['kind']} ${n['id']}'
            .toLowerCase()
            .contains(needle))
        .toList();
    matches
        .sort((a, b) => (a['name'] as String).compareTo(b['name'] as String));
    return {
      if (anchor != null) 'anchor': nodes[anchor],
      'viewSubscriptionsAvailable': supportsInspection,
      'reactiveDetailsAvailable': supportsReactiveDetails,
      'total': matches.length,
      'nodes': matches.take(limit).toList(),
    };
  }
}

/// Conditional watch owned by one inspector and one producer session.
/// {@category SPI}
final class LevitConditionalWatch {
  /// Identifier within this inspector's watch list.
  final int id;

  /// Exact reactive instance being observed.
  final int reactiveId;

  /// Comparison operator.
  final String operator;

  /// Typed JSON scalar to compare with each incoming change.
  final Object? operand;
  final int _armedAfter;
  final _hits = ListQueue<Map<String, dynamic>>();
  int _lastMatchedWrite = -1;
  bool _ended = false;
  int _dropped = 0;

  LevitConditionalWatch._(
      this.id, this.reactiveId, this.operator, this.operand, this._armedAfter);

  /// Summary and optionally retained redacted matches, oldest first.
  Map<String, dynamic> toJson({bool includeHits = false}) => {
        'watchId': id,
        'reactiveId': reactiveId,
        'operator': operator,
        'value': operand,
        'ended': _ended,
        'hitCount': _hits.length,
        'droppedHits': _dropped,
        if (includeHits) 'hits': _hits.toList(),
      };

  bool _matches(Object? value) {
    if (operator == '==') return value == operand;
    if (operator == '!=') return value != operand;
    final threshold = operand;
    if (value is! num || threshold is! num) return false;
    return switch (operator) {
      '>' => value > threshold,
      '>=' => value >= threshold,
      '<' => value < threshold,
      '<=' => value <= threshold,
      _ => false,
    };
  }
}

/// Bounded client-side watches for one producer session. Feed ordered events
/// through [observe] and arm against the current redacted snapshot.
/// {@category SPI}
final class LevitWatchList {
  /// Producer session to which all instance IDs belong.
  final String sessionId;

  /// Creates an independent watch registry for [sessionId].
  LevitWatchList(this.sessionId);

  final _rules = <int, LevitConditionalWatch>{};
  final _context = ListQueue<LevitEventEnvelope>();
  int _nextId = 1;
  int _lastSeq = -1;

  /// Watches in creation order, including ended watches.
  Iterable<LevitConditionalWatch> get watches => _rules.values;

  /// Arms an instance watch on subsequent scalar changes for [reactiveId].
  ///
  /// Supported [operator] values are `'=='`, `'!='`, `'<'`, `'<='`, `'>'`, and
  /// `'>='`. Each watch retains up to 50 matching hits (with overflow counted
  /// in `droppedHits`) and up to 5 surrounding context summaries per hit.
  ///
  /// Throws:
  /// - [StateError] if `!snapshot.supportsInspection`, if [reactiveId] is
  ///   missing or sensitive, or if 32 watches are already registered.
  /// - [FormatException] if [operator] is unsupported, [operand] is not a
  ///   JSON scalar ([isLevitScalar]), or an ordering operator is paired with a
  ///   non-numeric [operand].
  LevitConditionalWatch create(LevitStateSnapshot snapshot, int reactiveId,
      String operator, Object? operand) {
    if (!snapshot.supportsInspection) {
      throw StateError('Typed changes unavailable from this producer.');
    }
    final target = snapshot.variables[reactiveId];
    if (target == null || target.isSensitive) {
      throw StateError('Select a live non-sensitive reactive.');
    }
    if (!isLevitScalar(operand) ||
        !const {'==', '!=', '<', '<=', '>', '>='}.contains(operator) ||
        (operator != '==' && operator != '!=' && operand is! num)) {
      throw const FormatException(
          'Use a scalar for equality or a number for ordering.');
    }
    if (_rules.length >= 32) {
      throw StateError('Remove a watch before adding another (limit 32).');
    }
    final rule = LevitConditionalWatch._(_nextId++, reactiveId, operator,
        operand, max(_lastSeq, snapshot.lastSeq));
    _rules[rule.id] = rule;
    return rule;
  }

  /// Finds a watch by [id], throwing [StateError] when unknown.
  LevitConditionalWatch get(int id) =>
      _rules[id] ?? (throw StateError('Unknown watch $id.'));

  /// Removes watch [id] and its retained history.
  ///
  /// Throws [StateError] if [id] is unknown.
  void remove(int id) {
    get(id);
    _rules.remove(id);
  }

  /// Prepares for a producer that restarted with the same session ID.
  ///
  /// Ends every watch, since reactive IDs of the new run belong to other
  /// instances, and accepts sequence numbers from the start again. Hits that
  /// were already retained stay readable.
  void restart() {
    for (final rule in watches) {
      rule._ended = true;
    }
    _context.clear();
    _lastSeq = -1;
  }

  /// Reconciles ended instances and redaction after hydrating a snapshot.
  void reconcile(LevitStateSnapshot snapshot) {
    for (final rule in watches) {
      if (!snapshot.variables.containsKey(rule.reactiveId) &&
          snapshot.droppedVariables == 0) {
        rule._ended = true;
      }
    }
    for (final variable
        in snapshot.variables.values.where((v) => v.isSensitive)) {
      _scrub(variable.id);
    }
  }

  void _scrub(int id) {
    // Context stores summaries without values. A hit on this reactive, however,
    // would reveal the old value via its predicate even after masking the event.
    for (final rule in watches.where((w) => w.reactiveId == id)) {
      rule._hits.clear();
      rule._dropped = 0;
      rule._ended = true;
    }
  }

  /// Records new live changes once, including individually indexed batch entries.
  void observe(LevitEventEnvelope event) {
    if (event.sessionId != sessionId || event.seq <= _lastSeq) return;
    _lastSeq = event.seq;
    final data = event.data;
    if (event.type == 'snapshot') return;
    if (event.type == 'batch') {
      var index = 0;
      for (final item in data['entries'] as List) {
        _record(event, item as Map, index++);
      }
    } else {
      _record(event, data, null);
    }
  }

  void _record(LevitEventEnvelope event, Map data, int? index) {
    final id = int.tryParse('${data['reactiveId']}');
    final sensitive = data['isSensitive'] == true;
    if (sensitive && id != null) _scrub(id);
    final summary = LevitEventEnvelope({
      'seq': event.seq,
      'type': event.type,
      'timestamp': event.data['timestamp'],
      if (index != null) 'entryIndex': index,
      if (id != null) 'reactiveId': id,
      if (data['name'] is String) 'name': data['name'],
      if (data['key'] is String) 'key': data['key'],
      if (data['scopeId'] is int) 'scopeId': data['scopeId'],
    });
    for (final rule in watches) {
      if (rule._ended ||
          rule.reactiveId != id ||
          event.seq <= rule._armedAfter) {
        continue;
      }
      if (event.type == 'reactive_dispose') rule._ended = true;
      if (event.type != 'state_change' && index == null) continue;
      final value = data['typedValue'];
      if (!data.containsKey('typedValue') ||
          !isLevitScalar(value) ||
          !rule._matches(value)) {
        continue;
      }
      final rawWriteSeq = data['writeSeq'];
      final writeSeq = rawWriteSeq is int ? rawWriteSeq : event.seq;
      if (writeSeq <= rule._armedAfter ||
          (data.containsKey('writeSeq') &&
              writeSeq <= rule._lastMatchedWrite)) {
        continue;
      }
      rule._lastMatchedWrite = max(rule._lastMatchedWrite, writeSeq);
      if (rule._hits.length == 50) {
        rule._hits.removeFirst();
        rule._dropped++;
      }
      rule._hits.add(LevitEventEnvelope({
        'change': {
          ...summary.data,
          'oldValue': data['oldValue'],
          'value': value
        },
        'context': [for (final previous in _context) previous.data],
      }).data);
    }
    if (_context.length == 5) _context.removeFirst();
    _context.add(summary);
  }
}
