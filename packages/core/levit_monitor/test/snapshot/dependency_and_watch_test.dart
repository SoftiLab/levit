import 'dart:convert';

import 'package:levit_monitor/spi.dart';
import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

LevitEventEnvelope event(int seq, String type, Map<String, dynamic> fields) =>
    LevitEventEnvelope(
        {'sessionId': 'app', 'seq': seq, 'type': type, ...fields});

void main() {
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
    consumer.applyEnvelope(event(2, 'snapshot', {'state': producer.toJson()}));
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
