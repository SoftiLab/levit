part of 'mcp_tools.dart';

final _eventPageInputs = {
  'sinceSeq': Schema.int(
    description:
        'Exclusive cursor. Start at -1 and reuse nextSinceSeq to read forward. Omit for the latest matches.',
  ),
  'untilSeq': Schema.int(
    description:
        'Inclusive upper bound for events. Keep this fixed across pages to isolate a reproduction.',
  ),
  'limit': Schema.int(
    description: 'Maximum events returned (default 50).',
    minimum: 1,
    maximum: 200,
  ),
};

Iterable<LevitEventEnvelope> _through(
  Iterable<LevitEventEnvelope> events,
  Map<String, Object?> args,
) {
  final end = args['untilSeq'] as int?;
  if (end == null) return events;
  return events.where((e) => e.data['seq'] is int && e.seq <= end);
}

/// One request's view of a session. Do not pin executions in the shared
/// history, since other clients can be investigating different runs.
final class _TaskExecutions {
  final LevitStateSnapshot snapshot;
  final _runs = <String, List<LevitEventEnvelope>>{};

  _TaskExecutions(this.snapshot) {
    // Active starts may have aged out of the transition buffer or be the
    // only evidence when history is disabled. Overlapping copies count once.
    final bySeq = <int, LevitEventEnvelope>{
      for (final start in snapshot.activeIsolates.values)
        if (start.data['seq'] is int) start.seq: start,
      for (final event in snapshot.taskHistory.events) event.seq: event,
    };
    final ordered =
        bySeq.values.toList()..sort((a, b) => a.seq.compareTo(b.seq));
    for (final event in ordered) {
      final id = event.data['attributes']['executionId'] as String;
      (_runs[id] ??= []).add(event);
    }
  }

  bool hasOwner(String owner) => _runs.values.any(
    (run) => run.last.data['attributes']['ownerPath'] == owner,
  );

  Map<String, Object?> _summary(List<LevitEventEnvelope> run) {
    final last = run.last.data['attributes'] as Map;
    // Isolate and terminal transitions may omit the last progress report.
    final progress =
        run.reversed
            .map((event) => event.data['attributes']['progress'])
            .whereType<num>()
            .firstOrNull;
    return {
      for (final key in const [
        'executionId',
        'taskId',
        'ownerPath',
        'groupId',
        'parentGroupId',
        'taskSensitive',
        'phase',
        'transition',
        'attempt',
        'maxRetries',
        'outcome',
        'skipReason',
        'cancellationReason',
        'queueDurationUs',
        'runDurationUs',
      ])
        if (last.containsKey(key)) key: last[key],
      if (progress != null) 'progress': progress,
      'firstSeq': run.first.seq,
      'lastSeq': run.last.seq,
      'transitionCount': run.length,
    };
  }

  Map<String, Object?> summaries(Map<String, Object?> args) {
    final before = args['beforeSeq'] as int?;
    final limit = args['limit'] as int? ?? 20;
    final matches =
        _runs.values.where((run) {
            final last = run.last;
            final fields = last.data['attributes'] as Map;
            return (before == null || last.seq < before) &&
                (args['ownerPath'] == null ||
                    fields['ownerPath'] == args['ownerPath']) &&
                (args['taskId'] == null || fields['taskId'] == args['taskId']);
          }).toList()
          ..sort((a, b) => b.last.seq.compareTo(a.last.seq));
    final page = matches.take(limit).map(_summary).toList();
    return {
      'executions': page,
      'totalMatched': matches.length,
      'truncated': matches.length > limit,
      'nextBeforeSeq': page.lastOrNull?['lastSeq'],
    };
  }

  Map<String, dynamic> inspect(Map<String, Object?> args) {
    final id = args['executionId'] as String;
    final run = _runs[id];
    if (run == null) {
      throw StateError(
        'No retained transitions or active isolate for this execution. '
        'Check sessionId and inspect_task_tree for available execution IDs.',
      );
    }
    return {
      'execution': _summary(run),
      'isolateActivityAvailable': snapshot.supportsIsolateActivity,
      'activeIsolate': snapshot.activeIsolates[id]?.data['attributes'],
      'historyCapacity': snapshot.maxEvents,
      'historyComplete': false,
      ...LevitStateSnapshot.timelinePage(
        _through(run, args),
        sinceSeq: args['sinceSeq'] as int?,
        limit: args['limit'] as int? ?? 50,
      ),
    };
  }
}
