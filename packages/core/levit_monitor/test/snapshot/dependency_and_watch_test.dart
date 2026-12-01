import 'dart:convert';

import 'package:levit_monitor/spi.dart';
import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

LevitEventEnvelope event(int seq, String type, Map<String, dynamic> fields) =>
    LevitEventEnvelope(
        {'sessionId': 'app', 'seq': seq, 'type': type, ...fields});

void main() {
  test(
      'a mounted route owns its signal through reconnect and scope replacement',
      () {
    final state = LevitStateSnapshot();
    const view = 'view:LAsyncRouteScope#12';
    expect(
        LevitReactiveModel.nodeForOwnerPath('view::LAsyncRouteScope#12'), view);
    expect(LevitReactiveModel.nodeForOwnerPath('2:InspectionController'),
        'registration:2:InspectionController');
    state.applyEnvelope(
        event(1, 'scope_create', {'scopeId': 2, 'scopeName': 'Inspection'}));
    state.applyEnvelope(event(2, 'reactive_init', {
      'reactiveId': '7',
      'name': 'routeVisibility',
      'ownerId': 'view:2:LAsyncRouteScope#12',
    }));
    final restored = LevitStateSnapshot()
      ..applyEnvelope(event(3, 'snapshot', {'state': state.toJson()}));
    List<String> related(String id) =>
        (restored.inspectDependencies(anchor: id)['nodes'] as List)
            .map((n) => n['id'] as String)
            .toList();
    expect(related('scope:2'), [view]);
    expect(related(view), unorderedEquals(['scope:2', 'reactive:7']));
    expect(related('reactive:7'), [view]);
    restored.applyEnvelope(event(4, 'scope_dispose', {'scopeId': 2}));
    expect(related(view), ['reactive:7']);
    restored.applyEnvelope(
        event(5, 'scope_create', {'scopeId': 3, 'scopeName': 'Inspection'}));
    restored.applyEnvelope(event(6, 'reactive_metadata',
        {'reactiveId': '7', 'ownerId': 'view:3:LAsyncRouteScope#12'}));
    expect(related(view), unorderedEquals(['scope:3', 'reactive:7']));
    restored.applyEnvelope(event(7, 'reactive_dispose', {'reactiveId': '7'}));
    expect(related('scope:3'), isEmpty);
    expect(() => related(view), throwsStateError);
  });
  const id = {'reactiveId': '7', 'name': 'progress'};
  final view = {
    'id': 12,
    'type': 'LWatch',
    'data': {'kind': 'view', 'runtimeType': 'RunButton'}
  };

  test('late inspectors can follow both directions until a view unsubscribes',
      () {
    final producer = LevitStateSnapshot();
    producer.applyEnvelope(event(1, 'listener_add', {...id, 'context': view}));
    final consumer = LevitStateSnapshot();
    consumer.applyEnvelope(event(2, 'snapshot', {
      'state': {...producer.toJson(), 'snapshotKind': 'reconnect'}
    }));
    expect(consumer.lastSeq, 2);
    List nodes(String anchor) =>
        consumer.inspectDependencies(anchor: anchor)['nodes'] as List;
    expect(nodes('reactive:7').single, containsPair('name', 'RunButton'));
    expect(nodes('view:12').single, containsPair('direction', 'outgoing'));
    consumer
        .applyEnvelope(event(3, 'listener_remove', {...id, 'context': view}));
    expect(nodes('reactive:7'), isEmpty);
    expect(() => nodes('view:12'), throwsStateError);
    consumer.applyEnvelope(event(4, 'snapshot', {
      'state': {'variables': []}
    }));
    expect(consumer.inspectDependencies()['viewSubscriptionsAvailable'], false);
    expect(() => LevitWatchList('app').create(consumer, 7, '==', 1),
        throwsStateError);
  });

  test('scope and controller ownership lead to the inputs of a computed value',
      () {
    final state = LevitStateSnapshot()
      ..applyEnvelope(
          event(1, 'scope_create', {'scopeId': 1, 'scopeName': 'app'}))
      ..applyEnvelope(event(2, 'scope_create', {
        'scopeId': 2,
        'scopeName': 'dashboard',
        'parentScopeId': 1,
      }))
      ..applyEnvelope(event(3, 'di_register', {
        'scopeId': 2,
        'scopeName': 'dashboard',
        'key': 'Runner',
        'isLazy': false,
        'isAsync': false,
        'isFactory': false,
      }))
      ..applyEnvelope(event(4, 'di_instance_init', {
        'scopeId': 2,
        'key': 'Runner',
        'dependencyType': 'controller',
      }))
      ..applyEnvelope(event(5, 'reactive_init', {...id, 'ownerId': '2:Runner'}))
      ..applyEnvelope(event(6, 'graph_change', {
        'reactiveId': 8,
        'name': 'percent',
        'dependencies': [
          {'id': 7}
        ],
      }));
    List nodes(String anchor) =>
        state.inspectDependencies(anchor: anchor)['nodes'] as List;
    expect(nodes('scope:1').single, containsPair('name', 'dashboard'));
    final controller =
        nodes('scope:2').singleWhere((n) => n['kind'] == 'controller');
    expect(controller['id'], 'registration:2:Runner');
    expect(nodes('registration:2:Runner').map((n) => n['id']),
        containsAll(['scope:2', 'reactive:7']));
    expect(nodes('reactive:8').single, containsPair('direction', 'outgoing'));
    final dependents =
        state.inspectDependencies(anchor: 'reactive:7', query: 'PERCENT');
    expect((dependents['nodes'] as List).single,
        containsPair('relation', 'reads'));
  });

  test(
      'watches distinguish scalars, record a transient overshoot and ignore replay',
      () {
    final state = LevitStateSnapshot()
      ..applyEnvelope(event(1, 'reactive_init', id));
    final registry = LevitWatchList('app');
    final half = registry.create(state, 7, '==', 0.5);
    final high = registry.create(state, 7, '>', 1);
    final string = registry.create(state, 7, '==', '1');
    final nil = registry.create(state, 7, '==', null);
    final entries = [
      for (final value in [0.5, 1, 1.5, 1, '1', null])
        {...id, 'typedValue': value}
    ];
    final batch = event(2, 'batch', {'entries': entries});
    registry
      ..observe(batch)
      ..observe(batch)
      ..observe(event(3, 'state_change', id));
    for (final watch in [half, high, string, nil]) {
      expect(watch.toJson()['hitCount'], 1);
    }
    final hit = (high.toJson(includeHits: true)['hits'] as List).single;
    expect(hit['change']['entryIndex'], 2);
    expect(hit['context'], hasLength(2));
    registry.observe(event(4, 'reactive_dispose', id));
    registry.observe(
        event(5, 'state_change', {...id, 'reactiveId': '8', 'typedValue': 2}));
    expect(high.toJson()['ended'], true);
    expect(high.toJson()['hitCount'], 1);
  });

  test('numeric ordering respects its boundary and ignores nonnumeric changes',
      () {
    final state = LevitStateSnapshot()
      ..applyEnvelope(event(1, 'reactive_init', id));
    final registry = LevitWatchList('app');
    final lower = registry.create(state, 7, '<', 1);
    final inclusive = registry.create(state, 7, '<=', 1);
    for (final (i, value) in ['0', 0, 1, 2].indexed) {
      registry
          .observe(event(i + 2, 'state_change', {...id, 'typedValue': value}));
    }
    expect(lower.toJson()['hitCount'], 1);
    expect(inclusive.toJson()['hitCount'], 2);
  });

  test('removing a watch frees a slot and invalid predicates never occupy one',
      () {
    final state = LevitStateSnapshot()
      ..applyEnvelope(event(1, 'reactive_init', id));
    final registry = LevitWatchList('app');
    expect(() => registry.create(state, 8, '==', 0), throwsStateError);
    for (final (operator, operand) in [
      ('>', '1'),
      ('~', 1),
      ('==', [1])
    ]) {
      expect(() => registry.create(state, 7, operator, operand),
          throwsFormatException);
    }
    final rules = List.generate(32, (i) => registry.create(state, 7, '==', i));
    expect(() => registry.create(state, 7, '==', 32), throwsStateError);
    registry.remove(rules.first.id);
    expect(() => registry.get(rules.first.id), throwsStateError);
    final last = registry.create(state, 7, '==', 32);
    expect(registry.get(last.id), same(last));
    expect(registry.watches, hasLength(32));
  });

  test(
      'a complete snapshot ends missing watches and scrubs newly sensitive hits',
      () {
    final state = LevitStateSnapshot()
      ..applyEnvelope(event(1, 'reactive_init', id))
      ..applyEnvelope(event(2, 'reactive_init', {'reactiveId': 8}));
    final registry = LevitWatchList('app');
    final private = registry.create(state, 7, '==', true);
    final removed = registry.create(state, 8, '==', true);
    registry.observe(event(3, 'state_change', {...id, 'typedValue': true}));
    expect(private.toJson()['hitCount'], 1);
    state.applyEnvelope(
        event(4, 'reactive_metadata', {...id, 'isSensitive': true}));
    state.applyEnvelope(event(5, 'reactive_dispose', {'reactiveId': 8}));
    registry.reconcile(state);
    expect(removed.toJson()['ended'], true);
    expect(private.toJson()['ended'], true);
    expect(private.toJson()['hitCount'], 0);
  });

  test(
      'watch retention is bounded and late sensitivity clears inference from hits',
      () {
    final state = LevitStateSnapshot()
      ..applyEnvelope(event(1, 'reactive_init', id));
    final registry = LevitWatchList('app');
    final rule = registry.create(state, 7, '!=', false);
    for (var i = 2; i < 62; i++) {
      registry
          .observe(event(i, 'state_change', {...id, 'typedValue': 'private'}));
    }
    expect(rule.toJson()['hitCount'], 50);
    expect(rule.toJson()['droppedHits'], 10);
    final other = registry.create(state, 7, '==', 'not-a-match');
    registry
        .observe(event(62, 'reactive_metadata', {...id, 'isSensitive': true}));
    expect(other.toJson()['ended'], true);
    expect(
        jsonEncode(rule.toJson(includeHits: true)), isNot(contains('private')));
  });

  test(
      'batch summaries of individually streamed writes do not duplicate matches',
      () {
    final state = LevitStateSnapshot()
      ..applyEnvelope(event(10, 'reactive_init', id));
    final registry = LevitWatchList('app');
    final rule = registry.create(state, 7, '>=', 1);
    registry.observe(event(11, 'state_change', {...id, 'typedValue': 1}));
    registry.observe(event(14, 'batch', {
      'entries': [
        {...id, 'typedValue': 1, 'writeSeq': 11},
        {...id, 'typedValue': 2, 'writeSeq': 13},
      ]
    }));
    expect(rule.toJson()['hitCount'], 2);
  });

  test(
      'sensitive scalar values are absent on the wire and scrubbed from history',
      () {
    final target = 'old secret'.lxVar(isSensitive: true);
    final change = LevitReactiveChange(
        oldValue: 'old secret', newValue: 'new secret', valueType: String);
    final single = LevitReactiveChangeEvent(
        sessionId: 'app', reactive: target, change: change);
    final batch = LevitReactiveBatchEvent(
        sessionId: 'app', change: LevitReactiveBatch([(target, change)]));
    for (final envelope in [
      single.freeze().envelope,
      batch.freeze().envelope
    ]) {
      expect(envelope.encode(), isNot(contains('typedValue')));
      expect(envelope.encode(), isNot(contains('secret')));
    }
    final state = LevitStateSnapshot(maxEvents: 5);
    state.applyEnvelope(event(1, 'batch', {
      'entries': [
        {...id, 'typedValue': 'private', 'newValue': 'private'}
      ]
    }));
    state.applyEnvelope(
        event(2, 'reactive_metadata', {...id, 'isSensitive': true}));
    expect(state.events.first.encode(), isNot(contains('private')));
  });
}
