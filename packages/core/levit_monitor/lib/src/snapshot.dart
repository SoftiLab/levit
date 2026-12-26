part of 'monitor_library.dart';

/// Redacted shadow state with optional bounded event retention (off by default).
/// Only immutable JSON envelopes are retained; live application objects are not.
///
/// {@category SPI}
class LevitStateSnapshot {
  /// Whether this producer reports view subscriptions and typed changes.
  bool supportsInspection = true;

  /// Whether the producer supports reactive kinds, previews and worker inspection.
  bool supportsReactiveDetails = true;

  /// Sequence of the latest applied delta.
  int lastSeq = -1;

  /// Active scopes keyed by scope ID.
  final scopes = <int, LevitScopeModel>{};

  /// Active dependency registrations keyed by `'<scopeId>:<registrationKey>'`.
  final dependencies = <String, LevitDependencyModel>{};

  /// Active reactive variables keyed by reactive ID.
  final variables = <int, LevitReactiveModel>{};

  /// Live task tree payloads bridged via `levit.tasks` / `tree` custom events
  /// (bounded FIFO at 256 entries; removed when `closed == true`).
  final taskTrees = <String, Map<String, dynamic>>{};

  /// Whether a task producer has advertised offload lifecycle reporting.
  bool supportsIsolateActivity = false;

  /// Confirmed running workers keyed by parent execution ID. At most one
  /// offload per execution is active. Starts survive timeline eviction.
  final activeIsolates = <String, LevitEventEnvelope>{};

  /// Maximum number of [LevitEventEnvelope]s retained in [events] (`0` disables
  /// history retention).
  final int maxEvents;

  /// Independently retained task transitions with the same capacity as [events].
  late final taskHistory = LevitTaskHistory._(maxEvents);

  /// Maximum number of reactive variable models retained before FIFO eviction
  /// (defaults to `4096`; evictions increment [droppedVariables]).
  final int maxVariables;

  /// Maximum number of scopes retained before silent FIFO eviction (defaults
  /// to `2048`).
  final int maxScopes;

  /// Maximum number of dependency registrations retained before silent FIFO
  /// eviction (defaults to `4096`).
  final int maxDependencies;

  /// Maximum number of active isolate entries retained before silent FIFO
  /// eviction (defaults to `1024`).
  final int maxActiveIsolates;

  /// Maximum number of view or dependency references retained per reactive
  /// (defaults to `512`).
  ///
  /// Computed `dependencies` (and restored snapshot `views`) are truncated to
  /// the first [maxVariableRefs] entries, whereas live `listener_add` events
  /// FIFO-evict the oldest `views` entry once the cap is reached.
  final int maxVariableRefs;

  final ListQueue<LevitEventEnvelope> _eventCache = ListQueue();

  /// Total history events evicted due to [maxEvents].
  int droppedHistoryEvents = 0;

  /// Total reactive variable models evicted due to [maxVariables].
  int droppedVariables = 0;

  /// Unmodifiable view of retained [LevitEventEnvelope] history.
  List<LevitEventEnvelope> get events => List.unmodifiable(_eventCache);

  /// Shared inspector query over ordered, redacted [history]. Without
  /// [sinceSeq] returns the newest matches. With a cursor, returns the first
  /// [limit] matches strictly after it, in sequence order. [limit] must be
  /// positive or a [RangeError] is thrown.
  ///
  /// A matching batch appears once, intact. Scope progress stores its ID in
  /// the compact scope record. `nextSinceSeq` is the last returned sequence
  /// or the supplied cursor on an empty page. `hasMore` means another forward
  /// page is available. `truncated` describes this query, independent of
  /// retention losses reported by [droppedHistoryEvents].
  static Map<String, dynamic> timelinePage(
    Iterable<LevitEventEnvelope> history, {
    required int limit,
    int? sinceSeq,
    String? category,
    String? type,
    int? scopeId,
    int? reactiveId,
  }) {
    if (limit < 1) throw RangeError.value(limit, 'limit');
    final page = ListQueue<Map<String, dynamic>>();
    var matched = 0;
    for (final event in history) {
      final data = event.data;
      final seq = data['seq'];
      if (sinceSeq != null && (seq is! int || seq <= sinceSeq)) continue;
      if (category != null && data['category'] != category) continue;
      if (type != null && event.type != type) continue;
      if (scopeId != null && data['scopeId'] != scopeId) {
        final scope = data['scope'];
        if (event.type != 'scope_progress' ||
            data['version'] != 1 ||
            scope is! List ||
            scope.isEmpty ||
            scope.first != scopeId) {
          continue;
        }
      }
      if (reactiveId != null &&
          data['reactiveId']?.toString() != '$reactiveId') {
        final entries = data['entries'];
        if (event.type != 'batch' ||
            entries is! List ||
            !entries.whereType<Map>().any(
                (entry) => entry['reactiveId']?.toString() == '$reactiveId')) {
          continue;
        }
      }
      matched++;
      if (page.length == limit) {
        if (sinceSeq != null) continue;
        page.removeFirst();
      }
      page.add(data);
    }
    return {
      'totalMatched': matched,
      'returned': page.length,
      'truncated': matched > page.length,
      'hasMore': sinceSeq != null && matched > page.length,
      'nextSinceSeq': page.lastOrNull?['seq'] ?? sinceSeq,
      'events': page.toList(),
    };
  }

  /// Creates an empty shadow-state snapshot.
  ///
  /// Throws a [RangeError] if [maxEvents] < 0 or any capacity limit < 1.
  LevitStateSnapshot({
    this.maxEvents = 0,
    this.maxVariables = 4096,
    this.maxScopes = 2048,
    this.maxDependencies = 4096,
    this.maxActiveIsolates = 1024,
    this.maxVariableRefs = 512,
  }) {
    if (maxEvents < 0) throw RangeError.value(maxEvents, 'maxEvents');
    if (maxVariables < 1) throw RangeError.value(maxVariables, 'maxVariables');
    if (maxScopes < 1) throw RangeError.value(maxScopes, 'maxScopes');
    if (maxDependencies < 1) {
      throw RangeError.value(maxDependencies, 'maxDependencies');
    }
    if (maxActiveIsolates < 1) {
      throw RangeError.value(maxActiveIsolates, 'maxActiveIsolates');
    }
    if (maxVariableRefs < 1) {
      throw RangeError.value(maxVariableRefs, 'maxVariableRefs');
    }
  }

  void _putScope(int id, LevitScopeModel model) {
    if (!scopes.containsKey(id) && scopes.length >= maxScopes) {
      scopes.remove(scopes.keys.first);
    }
    scopes[id] = model;
  }

  void _putDependency(String key, LevitDependencyModel model) {
    if (!dependencies.containsKey(key) &&
        dependencies.length >= maxDependencies) {
      dependencies.remove(dependencies.keys.first);
    }
    dependencies[key] = model;
  }

  void _putActiveIsolate(String id, LevitEventEnvelope envelope) {
    if (!activeIsolates.containsKey(id) &&
        activeIsolates.length >= maxActiveIsolates) {
      activeIsolates.remove(activeIsolates.keys.first);
    }
    activeIsolates[id] = envelope;
  }

  /// Serializes the current shadow state into a JSON-compatible map.
  Map<String, dynamic> toJson() => _serialize(reconnect: false);

  Map<String, dynamic> _serialize({required bool reconnect}) => {
        'inspectionVersion': supportsInspection ? 1 : 0,
        if (supportsReactiveDetails) 'reactiveDetailsVersion': 1,
        'lastSeq': lastSeq,
        'scopes': scopes.values.map((e) => e.toJson()).toList(),
        'dependencies': dependencies.values.map((e) => e.toJson()).toList(),
        'variables': variables.values.map((e) => e.toJson()).toList(),
        'taskTrees': taskTrees,
        // Older readers replay recentTaskTransitions into their timeline.
        // Reserve that field for reconnects so a normal history fetch is unique.
        if (reconnect || taskHistory._recent.isNotEmpty)
          (reconnect ? 'recentTaskTransitions' : 'taskTransitions'):
              taskHistory.events.map((e) => e.data).toList(),
        if (reconnect) 'timelineFirstSeq': _eventCache.firstOrNull?.seq,
        if (supportsIsolateActivity)
          'activeIsolates': activeIsolates.values.map((e) => e.data).toList(),
        'historyComplete': false,
        'historyCapacity': maxEvents,
        'droppedHistoryEvents': droppedHistoryEvents,
        'droppedVariables': droppedVariables,
      };

  /// Freezes [event] and applies its envelope to this snapshot.
  void applyEvent(LevitMonitorEvent event) =>
      applyEnvelope(event.freeze().envelope);

  /// Redacts retained history entries and snapshot state for [reactiveId] after
  /// sensitivity is enabled, regardless of any active monitor event filter.
  void scrubSensitiveReactive(String reactiveId) {
    final model = variables[int.tryParse(reactiveId)];
    if (model != null) {
      model.isSensitive = true;
      model.inferredName = null;
      model.views.clear();
      model.structuredValue = null;
      if (model.value != null) {
        model.value = LevitMonitor.obfuscate(model.value);
      }
    }
    if (_eventCache.isEmpty) return;
    final updated = ListQueue<LevitEventEnvelope>(_eventCache.length);
    for (final envelope in _eventCache) {
      updated.add(_scrubEnvelopeForReactive(envelope, reactiveId));
    }
    _eventCache
      ..clear()
      ..addAll(updated);
  }

  /// Applies a previously serialized event, also used for inspector replay.
  ///
  /// Throws a [FormatException] if a `snapshot` payload has a non-Map `state`
  /// or if a `scope_progress` payload is malformed/unsupported. Note that
  /// `scope_dispose` retains view-owned variables until their own
  /// `reactive_dispose` arrives.
  void applyEnvelope(LevitEventEnvelope envelope) {
    final data = envelope.data;
    if (envelope.type == 'snapshot') {
      final rawState = data['state'];
      if (rawState is! Map) {
        throw const FormatException('Invalid snapshot state payload.');
      }
      _restore(Map<String, dynamic>.from(rawState));
      if (rawState['snapshotKind'] == 'reconnect' && data['seq'] is int) {
        lastSeq = max(lastSeq, envelope.seq);
      }
      return;
    }
    // Only scope and dependency events carry these fields.
    late final scopeId = data['scopeId'] as int?;
    late final key = data['key'] as String?;
    late final depKey = '$scopeId:$key';
    switch (envelope.type) {
      case 'scope_progress':
        if (data['version'] != 1) {
          throw FormatException(
            'Unsupported scope progress version: ${data['version']}',
          );
        }
        final record = _validateScopeProgress(data['scope']);
        final id = record[0] as int;
        final ancestry = record[4] as List;
        final scope = scopes[id] ??
            LevitScopeModel(
              id: id,
              name: record[1] as String,
              parentScopeId: ancestry.isEmpty ? null : ancestry.first[0] as int,
            );
        scope._wireProgress = record;
        scope._progress = null;
        _putScope(id, scope);
      case 'scope_create':
        _putScope(
          scopeId!,
          LevitScopeModel(
            id: scopeId,
            name: data['scopeName'] as String,
            parentScopeId: data['parentScopeId'] as int?,
          ),
        );
      case 'scope_dispose':
        scopes.remove(scopeId);
        dependencies.removeWhere((_, value) => value.scopeId == scopeId);
        // A mounted route widget can outlive its DI scope during replacement
        // or while rendering an initialization error. Its close event retires it.
        variables.removeWhere(
            (_, value) => value.scopeId == scopeId && value.ownerView == null);
      case 'di_register':
        final resolvedScopeId = scopeId!;
        final scopeName = data['scopeName'] as String;
        final depModel = LevitDependencyModel(
          scopeId: resolvedScopeId,
          key: key!,
          isLazy: data['isLazy'] as bool,
          isFactory: data['isFactory'] as bool,
          isAsync: data['isAsync'] as bool,
          status: LevitDependencyStatus.registered,
        );
        if (!scopes.containsKey(resolvedScopeId)) {
          _putScope(
            resolvedScopeId,
            LevitScopeModel(id: resolvedScopeId, name: scopeName),
          );
        }
        _putDependency(depKey, depModel);
      case 'di_delete':
        dependencies.remove(depKey);
      case 'di_instance_create':
        dependencies[depKey]?.status = LevitDependencyStatus.creating;
      case 'di_instance_init_failed':
        final dep = dependencies[depKey];
        if (dep != null) {
          if (!dep.isLazy && !dep.isFactory) {
            dependencies.remove(depKey);
          } else if (data['ownedInstances'] == 0) {
            dep.status = LevitDependencyStatus.registered;
            dep.value = null;
            dep.type = LevitDependencyType.other;
          } else {
            dep.status = LevitDependencyStatus.active;
          }
        }
      case 'di_instance_init':
        final dep = dependencies[depKey];
        if (dep != null) {
          dep.status = LevitDependencyStatus.active;
          dep.value = data['instance'] as String?;
          dep.type = switch (data['dependencyType']) {
            'controller' => LevitDependencyType.controller,
            'store' => LevitDependencyType.store,
            _ => LevitDependencyType.other,
          };
        }
      case 'custom':
        if (_isTaskTransition(envelope)) {
          final a = data['attributes'];
          if (a is Map &&
              a['isolateActivityVersion'] == 1 &&
              a['executionId'] is String) {
            supportsIsolateActivity = true;
            final id = a['executionId'] as String;
            if (a['transition'] == 'isolateStarted') {
              _putActiveIsolate(id, envelope);
            } else if (a['transition'] == 'isolateFinished' ||
                a['phase'] == 'completed' ||
                a['phase'] == 'retryWaiting') {
              activeIsolates.remove(id);
            }
          }
        }
        if (data['namespace'] == 'levit.tasks' &&
            data['name'] == 'tree' &&
            data['attributes'] is Map) {
          final tree = Map<String, dynamic>.from(data['attributes'] as Map);
          final owner = tree['ownerPath'] as String;
          if (tree['closed'] == true) {
            taskTrees.remove(owner);
          } else {
            if (!taskTrees.containsKey(owner) && taskTrees.length >= 256) {
              taskTrees.remove(taskTrees.keys.first);
            }
            taskTrees[owner] = tree;
          }
        }
      case 'batch':
        final rawEntries = data['entries'] as List;
        // The envelope has already frozen every nested map. Check all entry
        // shapes before applying the first one, without copying their fields.
        final entries =
            List<Map<String, dynamic>>.from(rawEntries, growable: false);
        for (final entry in entries) {
          _applyVariable(entry, 'state_change');
        }
      default:
        if (data['reactiveId'] != null) _applyVariable(data, envelope.type);
    }
    if (data['seq'] case final int seq) lastSeq = max(lastSeq, seq);
    retainHistory(envelope);
  }

  /// Adds a historical event already represented by the hydrated snapshot.
  void retainHistory(LevitEventEnvelope envelope) {
    taskHistory.retain(envelope);
    if (maxEvents > 0) {
      if (_eventCache.length == maxEvents) {
        _eventCache.removeFirst();
        droppedHistoryEvents++;
      }
      _eventCache.add(envelope);
    }
  }

  static List _validateScopeProgress(Object? raw) {
    if (raw is! List || raw.length < 7) {
      throw const FormatException('Invalid scope progress record.');
    }
    final id = raw[0];
    final name = raw[1];
    final flags = raw[2];
    final pending = raw[3];
    final ancestry = raw[4];
    final ownedChildren = raw[5];
    final registrations = raw[6];
    if (id is! int ||
        name is! String ||
        flags is! int ||
        pending is! int ||
        ancestry is! List ||
        ownedChildren is! List ||
        registrations is! List) {
      throw const FormatException('Invalid scope progress field types.');
    }
    for (final parent in ancestry) {
      if (parent is! List ||
          parent.length < 2 ||
          parent[0] is! int ||
          parent[1] is! String) {
        throw const FormatException('Invalid scope progress ancestry entry.');
      }
    }
    for (final child in ownedChildren) {
      if (child is! List ||
          child.length < 2 ||
          child[0] is! int ||
          child[1] is! String) {
        throw const FormatException('Invalid scope progress child entry.');
      }
    }
    for (final entry in registrations) {
      if (entry is! List ||
          entry.length < 6 ||
          entry[0] is! String ||
          entry[1] is! String ||
          (entry[2] != null && entry[2] is! String) ||
          entry[3] is! int ||
          entry[4] is! int ||
          entry[5] is! int) {
        throw const FormatException(
          'Invalid scope progress registration entry.',
        );
      }
    }
    return raw;
  }

  static Map<String, dynamic> _expandScopeProgress(List record) {
    final flags = record[2] as int;
    final parsedAncestry = <Map<String, dynamic>>[
      for (final parent in record[4] as List)
        {'id': parent[0], 'name': parent[1]},
    ];
    final parsedChildren = <Map<String, dynamic>>[
      for (final child in record[5] as List) {'id': child[0], 'name': child[1]},
    ];
    final parsedRegistrations = <Map<String, dynamic>>[];
    for (final entry in record[6] as List) {
      final entryFlags = entry[3] as int;
      parsedRegistrations.add({
        'key': entry[0] as String,
        'type': entry[1] as String,
        'aliasOf': entry[2] as String?,
        'isFactory': entryFlags & 1 != 0,
        'isAsync': entryFlags & 2 != 0,
        'isLazy': entryFlags & 4 != 0,
        'permanent': entryFlags & 8 != 0,
        'isInstantiated': entryFlags & 16 != 0,
        'isClosing': entryFlags & 32 != 0,
        'pendingInitializations': entry[4] as int,
        'ownedInstances': entry[5] as int,
      });
    }
    return {
      'id': record[0],
      'name': record[1],
      'isClosing': flags & 1 != 0,
      'isDisposed': flags & 2 != 0,
      'pendingInitializations': record[3],
      'parentScopeId':
          parsedAncestry.isEmpty ? null : parsedAncestry.first['id'] as int,
      'ancestry': parsedAncestry,
      'ownedChildren': parsedChildren,
      'registrations': parsedRegistrations,
    };
  }

  void _applyVariable(Map<String, dynamic> data, String type) {
    final rawId = data['reactiveId'];
    final id = rawId is int ? rawId : int.parse(rawId.toString());
    if (type == 'reactive_dispose') {
      variables.remove(id);
      return;
    }
    var model = variables[id];
    if (model == null) {
      if (variables.length >= maxVariables) {
        variables.remove(variables.keys.first);
        droppedVariables++;
      }
      model = variables[id] = LevitReactiveModel(
        id: id,
        name: data['name'] as String? ?? '?',
        ownerId: data['ownerId'] as String?,
      );
    }
    if (data['name'] != null) model.name = data['name'] as String;
    if (data.containsKey('ownerId')) {
      final nextOwnerId = data['ownerId'] as String?;
      if (nextOwnerId != model.ownerId) {
        model.inferredName = null;
        model.ownerId = nextOwnerId;
        model.parseOwnerId();
      }
    }
    if (data.containsKey('cleanupOwnerId')) {
      model.cleanupOwnerId = data['cleanupOwnerId'] as String?;
      model.inferredName = null;
    }
    if (data['isSensitive'] == true) model.inferredName = null;
    model.isSensitive = data['isSensitive'] as bool? ?? model.isSensitive;
    model.reactiveKind = data['reactiveKind'] as String? ?? model.reactiveKind;
    model.workerSourceId =
        data['workerSourceId'] as int? ?? model.workerSourceId;
    model.workerStatisticsEnabled = data['workerStatisticsEnabled'] as bool? ??
        model.workerStatisticsEnabled;
    if (type == 'reactive_metadata' && model.isSensitive) {
      model.views.clear();
      scrubSensitiveReactive(id.toString());
      if (model.value != null) {
        model.value = LevitMonitor.obfuscate(model.value);
      }
    }
    if (type == 'reactive_init' || type == 'state_change') {
      final incoming =
          data[type == 'reactive_init' ? 'initialValue' : 'newValue'];
      model.value =
          model.isSensitive && data['isSensitive'] != true && incoming != null
              ? LevitMonitor.obfuscate(incoming)
              : incoming;
      model.valueType = data['valueType'] as String?;
      model.structuredValue = model.isSensitive
          ? null
          : data['structuredValue'] as Map? ??
              (supportsReactiveDetails && data.containsKey('typedValue')
                  ? Map<String, Object?>.unmodifiable(
                      {'value': data['typedValue']})
                  : null);
    } else if (type == 'graph_change') {
      model.dependencies = (data['dependencies'] as List)
          .take(maxVariableRefs)
          .map((d) => int.parse(d['id'].toString()))
          .toList();
    } else if (type == 'listener_add') {
      model.listenerCount++;
      final context = data['context'];
      if (!model.isSensitive &&
          context is Map &&
          context['data'] is Map &&
          context['data']['kind'] == 'view' &&
          context['id'] is int) {
        final view = context['data'] as Map;
        final viewId = context['id'] as int;
        if (!model.views.containsKey(viewId) &&
            model.views.length >= maxVariableRefs) {
          model.views.remove(model.views.keys.first);
        }
        model.views[viewId] =
            (view['label'] ?? view['runtimeType'] ?? context['type'])
                .toString();
      }
    } else if (type == 'listener_remove') {
      final context = data['context'];
      if (context is Map &&
          context['data'] is Map &&
          context['data']['kind'] == 'view') {
        model.views.remove(context['id']);
      }
      model.listenerCount = (model.listenerCount - 1).clamp(0, 999999);
    }
  }

  void _restore(Map<String, dynamic> state) {
    final nextTaskTrees = <String, Map<String, dynamic>>{};
    for (final entry in (state['taskTrees'] as Map? ?? {}).entries.take(256)) {
      nextTaskTrees[entry.key as String] = Map<String, dynamic>.from(
        entry.value as Map,
      );
    }
    final nextDroppedHistory = state['droppedHistoryEvents'] as int? ?? 0;
    var nextDroppedVariables = state['droppedVariables'] as int? ?? 0;
    final nextScopes = <int, LevitScopeModel>{};
    for (final s in state['scopes'] as List? ?? []) {
      final scope = LevitScopeModel(
        id: s['id'] as int,
        name: s['name'] as String,
        parentScopeId: s['parentScopeId'] as int?,
      );
      scope.progress = Map<String, dynamic>.from(s['progress'] as Map? ?? {});
      if (!nextScopes.containsKey(scope.id) && nextScopes.length >= maxScopes) {
        nextScopes.remove(nextScopes.keys.first);
      }
      nextScopes[scope.id] = scope;
    }
    final nextDependencies = <String, LevitDependencyModel>{};
    for (final d in state['dependencies'] as List? ?? []) {
      final dep = LevitDependencyModel(
        scopeId: d['scopeId'] as int,
        key: d['key'] as String,
        isLazy: d['isLazy'] as bool,
        isFactory: d['isFactory'] as bool,
        isAsync: d['isAsync'] as bool,
        status: LevitDependencyStatus.values.byName(d['status'] as String),
        type: LevitDependencyType.values.byName(
          d['type'] as String? ?? 'other',
        ),
        value: d['value'] as String?,
      );
      final depKey = '${dep.scopeId}:${dep.key}';
      if (!nextDependencies.containsKey(depKey) &&
          nextDependencies.length >= maxDependencies) {
        nextDependencies.remove(nextDependencies.keys.first);
      }
      nextDependencies[depKey] = dep;
    }
    final nextVariables = <int, LevitReactiveModel>{};
    for (final v in state['variables'] as List? ?? []) {
      final model = LevitReactiveModel(
        id: v['id'] as int,
        name: v['name'] as String,
        ownerId: v['ownerId'] as String?,
        isSensitive: v['isSensitive'] as bool? ?? false,
      );
      model.cleanupOwnerId = v['cleanupOwnerId'] as String?;
      model.value = v['value'];
      model.valueType = v['valueType'] as String?;
      model.reactiveKind = v['reactiveKind'] as String?;
      model.workerSourceId = v['workerSourceId'] as int?;
      model.workerStatisticsEnabled = v['workerStatisticsEnabled'] as bool?;
      if (!model.isSensitive) {
        model.structuredValue = v['structuredValue'] as Map?;
      }
      model.listenerCount = v['listenerCount'] as int? ?? 0;
      if (!model.isSensitive) {
        for (final view in (v['views'] as List? ?? []).take(maxVariableRefs)) {
          model.views[view['id'] as int] = view['label'] as String;
        }
      }
      model.dependencies = List<int>.from(
        (v['dependencies'] as List? ?? []).take(maxVariableRefs),
      );
      if (!nextVariables.containsKey(model.id) &&
          nextVariables.length >= maxVariables) {
        nextVariables.remove(nextVariables.keys.first);
        nextDroppedVariables++;
      }
      nextVariables[model.id] = model;
    }
    final replay = state['recentTaskTransitions'] as List?;
    final transitions =
        (state['taskTransitions'] as List? ?? replay ?? const [])
            .map((e) => LevitEventEnvelope(Map<String, dynamic>.from(e as Map)))
            .where(_isTaskTransition)
            .toList();
    final rawIsolates = state['activeIsolates'] as List?;
    final nextIsolates = <String, LevitEventEnvelope>{};
    for (final raw in rawIsolates ?? const []) {
      final start = LevitEventEnvelope(Map<String, dynamic>.from(raw as Map));
      final execId = start.data['attributes']['executionId'] as String;
      if (!nextIsolates.containsKey(execId) &&
          nextIsolates.length >= maxActiveIsolates) {
        nextIsolates.remove(nextIsolates.keys.first);
      }
      nextIsolates[execId] = start;
    }
    supportsIsolateActivity = rawIsolates != null;
    activeIsolates
      ..clear()
      ..addAll(nextIsolates);
    supportsReactiveDetails = state['reactiveDetailsVersion'] == 1;
    supportsInspection = state['inspectionVersion'] == 1;
    lastSeq = state['lastSeq'] as int? ?? -1;
    scopes
      ..clear()
      ..addAll(nextScopes);
    dependencies
      ..clear()
      ..addAll(nextDependencies);
    variables
      ..clear()
      ..addAll(nextVariables);
    taskTrees
      ..clear()
      ..addAll(nextTaskTrees);
    _eventCache.clear();
    taskHistory._recent.clear();
    taskHistory._selected.clear();
    droppedHistoryEvents = nextDroppedHistory;
    droppedVariables = nextDroppedVariables;
    for (final transition in transitions) {
      if (replay != null &&
          transition.seq >= (state['timelineFirstSeq'] as int? ?? -1)) {
        retainHistory(transition);
      } else {
        taskHistory.retain(transition);
      }
    }
  }
}

/// A serializable representation of a dependency injection scope.
///
/// A [LevitScopeModel] describes a scope node (including its parent relationship) in
/// a transport-friendly form.
///
/// {@category SPI}
class LevitScopeModel {
  /// The scope identifier.
  final int id;

  /// The human-readable scope name.
  final String name;

  /// The parent scope identifier, if this scope has a parent.
  final int? parentScopeId;

  /// Initialization and cleanup metadata from the latest progress event.
  Map<String, dynamic> get progress =>
      _progress ??= LevitStateSnapshot._expandScopeProgress(_wireProgress!);

  /// Registrations with in-flight initialization or cleanup, including those
  /// being removed. Older producers can omit registration progress.
  Iterable<Map> get pendingRegistrations sync* {
    final registrations = progress['registrations'];
    if (registrations is List) {
      for (final registration in registrations.whereType<Map>()) {
        final pending = registration['pendingInitializations'];
        if (pending is int && pending > 0) yield registration;
      }
    }
  }

  /// Total tracked operations on the scope and its registrations. Scope-level
  /// progress only counts work tracked independently of a registration.
  int get pendingInitializations {
    final pending = progress['pendingInitializations'];
    var total = pending is int ? pending : 0;
    for (final registration in pendingRegistrations) {
      total += registration['pendingInitializations'] as int;
    }
    return total;
  }

  /// Replaces the scope's progress metadata and invalidates cached wire fields.
  set progress(Map<String, dynamic> value) {
    _progress = value;
    _wireProgress = null;
  }

  // Envelopes are deeply frozen and validated on arrival. Expand their
  // compact records only if this revision is inspected before it is replaced.
  Map<String, dynamic>? _progress = const {};
  List? _wireProgress;

  /// Creates a scope snapshot model.
  ///
  /// [id] is the scope identifier.
  /// [name] is the scope name.
  /// [parentScopeId] is the parent scope identifier, if any.
  LevitScopeModel({required this.id, required this.name, this.parentScopeId});

  /// Converts this model to a JSON-serializable map.
  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'parentScopeId': parentScopeId,
        'progress': progress,
      };
}

/// The lifecycle state of a dependency registration within a scope.
///
/// {@category SPI}
enum LevitDependencyStatus {
  /// Registered lazily and not yet instantiated.
  registered,

  /// Currently running its builder or asynchronous initialization.
  creating,

  /// Instantiated and active in its scope.
  active,
}

/// A coarse classification of a resolved dependency instance.
///
/// {@category SPI}
enum LevitDependencyType {
  /// A `LevitController` instance.
  controller,

  /// A `LevitStore` / `LevitAsyncStore` instance holder.
  store,

  /// Any other service or dependency object.
  other,
}

/// A serializable representation of a dependency registration.
///
/// A [LevitDependencyModel] describes the registration metadata and current instance
/// state as observed by [LevitStateSnapshot].
///
/// {@category SPI}
class LevitDependencyModel {
  /// The owning scope identifier.
  final int scopeId;

  /// The registration key within the scope.
  final String key;

  /// Whether this registration is lazy (created on first lookup).
  final bool isLazy;

  /// Whether this registration is a factory (created on every lookup).
  final bool isFactory;

  /// Whether this registration uses an asynchronous builder.
  final bool isAsync;

  /// The current registration lifecycle status.
  LevitDependencyStatus status;

  /// The detected instance classification.
  LevitDependencyType type;

  /// A runtime-type placeholder for the active instance (formatted as
  /// `'<TypeName>'`), or `null` when not yet instantiated. Never retains or
  /// stringifies application instance data.
  String? value;

  /// Creates a dependency snapshot model.
  ///
  /// [scopeId] is the owning scope identifier.
  /// [key] is the registration key within the scope.
  /// [isLazy] indicates whether the registration is lazy.
  /// [isFactory] indicates whether the registration is a factory.
  /// [isAsync] indicates whether the registration is asynchronous.
  /// [status] is the current lifecycle status.
  /// [type] is the detected classification of the instance.
  /// [value] is a string representation of the instance, if present.
  LevitDependencyModel({
    required this.scopeId,
    required this.key,
    required this.isLazy,
    required this.isFactory,
    required this.isAsync,
    required this.status,
    this.type = LevitDependencyType.other,
    this.value,
  });

  /// Converts this model to a JSON-serializable map.
  Map<String, dynamic> toJson() => {
        'scopeId': scopeId,
        'key': key,
        'isLazy': isLazy,
        'isFactory': isFactory,
        'isAsync': isAsync,
        'status': status.name,
        'type': type.name,
        'value': value,
      };
}

/// A serializable representation of a reactive object and its metadata.
///
/// A [LevitReactiveModel] describes a reactive variable, including its owner
/// information, listener count, and dependency graph links.
///
/// {@category SPI}
class LevitReactiveModel {
  /// The reactive identifier.
  final int id;

  /// The reactive name, if provided by the producer.
  String name;

  /// The owner identifier associated with the reactive, if any.
  String? ownerId;

  /// Last observed direct cleanup registration. Null means unverified.
  /// Independent of assigned owner metadata and of successful disposal.
  String? cleanupOwnerId;
  WeakReference<LevitController>? _cleanupOwner;
  int? _fieldHash;

  /// Optional inspector-local field label. Never exported in snapshots.
  String? inferredName;

  /// Explicit metadata takes precedence over VM inference and a stable ID.
  String get displayName => name != '?'
      ? name
      : inferredName ??
          '${ownerKey ?? "anonymous"} · ${reactiveKind ?? "reactive"} #$id';

  /// Whether the value should be treated as sensitive for display/export.
  bool isSensitive;

  /// The latest stringified value as observed by the monitor.
  dynamic value;

  /// The runtime type name of [value], if known.
  String? valueType;

  /// Stable producer-supplied family, independent of the current value type.
  String? reactiveKind;

  /// Bounded JSON preview. A present map can represent an explicit null value.
  Map<dynamic, dynamic>? structuredValue;

  /// Session-local reactive ID of the source borrowed by this worker.
  int? workerSourceId;

  /// Distinguishes disabled statistics from a worker that has never executed.
  bool? workerStatisticsEnabled;

  // Parsed owner metadata for monitor queries.

  /// The parsed scope identifier from [ownerId], if present.
  int? scopeId;

  /// The parsed owner key from [ownerId], if present.
  String? ownerKey;

  /// Mounted widget that owns this reactive, independently of its observers.
  ({String key, String label})? ownerView;

  /// Inspector node for the widget or dependency that owns this reactive.
  String get ownerNodeId => switch (ownerView) {
        final view? => 'view:${view.key}',
        null => 'registration:$ownerId',
      };

  static final _viewPath = RegExp(r'^view:(\d*):(([^:#]+)#\d+)$');

  /// Resolves an event's owner path even after its reactive has been closed.
  static String nodeForOwnerPath(String path) {
    final match = _viewPath.firstMatch(path);
    return match == null ? 'registration:$path' : 'view:${match[2]}';
  }

  // Upstream reactive IDs in the dependency graph.

  /// The IDs of upstream reactive dependencies for this reactive.
  List<int> dependencies = [];

  /// Mounted Flutter view IDs and display labels observing this reactive.
  final views = <int, String>{};

  /// The number of active listeners currently attached to this reactive.
  int listenerCount = 0;

  /// Creates a reactive snapshot model.
  ///
  /// [id] is the reactive identifier.
  /// [name] is the reactive name.
  /// [ownerId] is the owner identifier, if any.
  /// [isSensitive] indicates whether the reactive value is considered sensitive.
  LevitReactiveModel({
    required this.id,
    required this.name,
    this.ownerId,
    this.isSensitive = false,
  }) {
    parseOwnerId();
  }

  /// Resets and parses [ownerId] into [scopeId], [ownerKey], and (for
  /// `view:<scopeId>:<label>#<id>` paths) [ownerView].
  void parseOwnerId() {
    final current = ownerId;
    scopeId = null;
    ownerKey = null;
    ownerView = null;
    if (current == null) return;
    final view = _viewPath.firstMatch(current);
    if (view != null) {
      scopeId = int.tryParse(view[1]!);
      final key = view[2]!;
      ownerKey = key;
      ownerView = (key: key, label: view[3]!);
      return;
    }
    final sep = current.indexOf(':');
    if (sep >= 0) {
      // Owner path format is "<scopeId>:<registrationKey>".
      scopeId = int.tryParse(current.substring(0, sep));
      ownerKey = current.substring(sep + 1);
    } else {
      ownerKey = current;
    }
  }

  /// Converts this model to a JSON-serializable map.
  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'ownerId': ownerId,
        if (cleanupOwnerId != null) 'cleanupOwnerId': cleanupOwnerId,
        'isSensitive': isSensitive,
        'value': value,
        'valueType': valueType,
        if (reactiveKind != null) 'reactiveKind': reactiveKind,
        if (structuredValue != null && !isSensitive)
          'structuredValue': structuredValue,
        if (workerSourceId != null) 'workerSourceId': workerSourceId,
        if (workerStatisticsEnabled != null)
          'workerStatisticsEnabled': workerStatisticsEnabled,
        'scopeId': scopeId,
        'ownerKey': ownerKey,
        'dependencies': dependencies,
        'listenerCount': listenerCount,
        'views': [
          for (final e in views.entries) {'id': e.key, 'label': e.value}
        ],
      };
}

LevitEventEnvelope _scrubEnvelopeForReactive(
  LevitEventEnvelope envelope,
  String reactiveId,
) {
  final data = envelope.data;
  if (envelope.type == 'snapshot') {
    final state = data['state'] as Map;
    final variables = state['variables'] as List? ?? const [];
    final index = variables.indexWhere((v) => v['id'].toString() == reactiveId);
    if (index < 0) return envelope;
    final model = Map<String, dynamic>.from(variables[index] as Map)
      ..remove('structuredValue')
      ..['isSensitive'] = true
      ..['views'] = const [];
    if (model['value'] != null) {
      model['value'] = LevitMonitor.obfuscate(model['value']);
    }
    return LevitEventEnvelope({
      ...data,
      'state': {
        ...state,
        'variables': [...variables]..[index] = model
      },
    });
  }
  if (envelope.type == 'batch') {
    final entries = data['entries'] as List;
    var changed = false;
    final nextEntries = <Object?>[];
    for (final entry in entries) {
      if (entry is Map && entry['reactiveId']?.toString() == reactiveId) {
        changed = true;
        final copy = Map<String, dynamic>.from(entry);
        copy.remove('typedValue');
        copy.remove('structuredValue');
        copy['isSensitive'] = true;
        if (copy['oldValue'] != null) {
          copy['oldValue'] = LevitMonitor.obfuscate(copy['oldValue']);
        }
        if (copy['newValue'] != null) {
          copy['newValue'] = LevitMonitor.obfuscate(copy['newValue']);
        }
        nextEntries.add(copy);
      } else {
        nextEntries.add(entry);
      }
    }
    if (!changed) return envelope;
    return LevitEventEnvelope(
      Map<String, dynamic>.from(data)..['entries'] = nextEntries,
    );
  }

  if (data['reactiveId']?.toString() != reactiveId) return envelope;
  final copy = Map<String, dynamic>.from(data);
  copy.remove('typedValue');
  copy.remove('structuredValue');
  copy['isSensitive'] = true;
  for (final key in const [
    'initialValue',
    'oldValue',
    'newValue',
    'error',
    'stack',
    'stackTrace',
    'context',
  ]) {
    if (copy[key] != null) {
      copy[key] = LevitMonitor.obfuscate(copy[key]);
    }
  }
  return LevitEventEnvelope(copy);
}

bool _isTaskTransition(LevitEventEnvelope e) =>
    e.type == 'custom' &&
    e.data['namespace'] == 'levit.tasks' &&
    e.data['name'] == 'transition';
