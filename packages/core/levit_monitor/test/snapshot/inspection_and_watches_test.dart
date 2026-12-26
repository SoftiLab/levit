import 'dart:async';
import 'dart:convert';

import 'package:levit/levit.dart';
import 'package:levit_monitor/levit_monitor.dart';
import 'package:levit_monitor/spi.dart';
import 'package:test/test.dart';

LevitEventEnvelope event(int seq, String type, Map<String, dynamic> fields) =>
    LevitEventEnvelope(
        {'sessionId': 'app', 'seq': seq, 'type': type, ...fields});

class _Unprintable {
  @override
  String toString() => throw StateError('cannot display');
}

void main() {
  group('dependency and watch', () {
    test(
        'a mounted route owns its signal through reconnect and scope replacement',
        () {
      final state = LevitStateSnapshot();
      const view = 'view:LRouteScope.async#12';
      expect(LevitReactiveModel.nodeForOwnerPath('view::LRouteScope.async#12'),
          view);
      expect(LevitReactiveModel.nodeForOwnerPath('2:InspectionController'),
          'registration:2:InspectionController');
      state.applyEnvelope(
          event(1, 'scope_create', {'scopeId': 2, 'scopeName': 'Inspection'}));
      state.applyEnvelope(event(2, 'reactive_init', {
        'reactiveId': '7',
        'name': 'routeVisibility',
        'ownerId': 'view:2:LRouteScope.async#12',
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
          {'reactiveId': '7', 'ownerId': 'view:3:LRouteScope.async#12'}));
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
      producer
          .applyEnvelope(event(1, 'listener_add', {...id, 'context': view}));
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
      expect(
          consumer.inspectDependencies()['viewSubscriptionsAvailable'], false);
      expect(() => LevitWatchList('app').create(consumer, 7, '==', 1),
          throwsStateError);
    });

    test(
        'scope and controller ownership lead to the inputs of a computed value',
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
        ..applyEnvelope(
            event(5, 'reactive_init', {...id, 'ownerId': '2:Runner'}))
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
      registry.observe(event(
          5, 'state_change', {...id, 'reactiveId': '8', 'typedValue': 2}));
      expect(high.toJson()['ended'], true);
      expect(high.toJson()['hitCount'], 1);
    });

    test(
        'numeric ordering respects its boundary and ignores nonnumeric changes',
        () {
      final state = LevitStateSnapshot()
        ..applyEnvelope(event(1, 'reactive_init', id));
      final registry = LevitWatchList('app');
      final lower = registry.create(state, 7, '<', 1);
      final inclusive = registry.create(state, 7, '<=', 1);
      for (final (i, value) in ['0', 0, 1, 2].indexed) {
        registry.observe(
            event(i + 2, 'state_change', {...id, 'typedValue': value}));
      }
      expect(lower.toJson()['hitCount'], 1);
      expect(inclusive.toJson()['hitCount'], 2);
    });

    test(
        'removing a watch frees a slot and invalid predicates never occupy one',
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
      final rules =
          List.generate(32, (i) => registry.create(state, 7, '==', i));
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
        registry.observe(
            event(i, 'state_change', {...id, 'typedValue': 'private'}));
      }
      expect(rule.toJson()['hitCount'], 50);
      expect(rule.toJson()['droppedHits'], 10);
      final other = registry.create(state, 7, '==', 'not-a-match');
      registry.observe(
          event(62, 'reactive_metadata', {...id, 'isSensitive': true}));
      expect(other.toJson()['ended'], true);
      expect(jsonEncode(rule.toJson(includeHits: true)),
          isNot(contains('private')));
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
  });

  group('reactive inspection', () {
    late LevitStateSnapshot snapshot;
    setUp(() async {
      snapshot = LevitStateSnapshot();
      await LevitMonitor.attach(
          transport: LevitMultiTransport([]), historyCapacity: 100);
      addTearDown(LevitMonitor.detach);
    });
    void refresh() => snapshot.applyEvent(
        LevitSnapshotEvent(sessionId: 'test', state: LevitMonitor.snapshot!));
    test(
        'reactive families and worker edges survive hydration without activating sources',
        () async {
      var computations = 0;
      var subscriptions = 0;
      final count = 0.lx;
      final computed = LxComputed(() => ++computations);
      final stream = LxStream.defer(() {
        subscriptions++;
        return Stream<int>.empty();
      });
      final future = LxFuture<int>.idle();
      final values = <LxReactive<dynamic>>[
        count,
        <int>[].lx,
        <String, int>{}.lx,
        <int>{}.lx,
        computed,
        LxComputed.async(() async => 42),
        stream,
        future
      ];
      final worker = LxWorker(count.asReadable, (_) {}, enableMonitoring: true);
      final disabled = LxWorker(count, (_) {}, enableMonitoring: false);
      addTearDown(() async {
        for (final v in <LxReactive<dynamic>>[
          worker,
          disabled,
          ...values.reversed
        ]) {
          await v.dispose();
        }
      });
      refresh();
      expect(values.map((x) => snapshot.variables[x.id]?.reactiveKind), [
        'var',
        'list',
        'map',
        'set',
        'computed',
        'asyncComputed',
        'stream',
        'future'
      ]);
      expect(computations, 1);
      expect(subscriptions, 0);
      expect(snapshot.variables[worker.id]?.structuredValue?['value'],
          containsPair('runCount', 0));
      expect(snapshot.variables[disabled.id]?.workerStatisticsEnabled, false);
      expect(snapshot.variables[disabled.id]?.structuredValue, isNull);
      count.value++;
      refresh();
      expect(snapshot.variables[worker.id]?.workerStatisticsEnabled, true);
      expect(snapshot.variables[worker.id]?.structuredValue?['value'],
          containsPair('runCount', 1));
      expect(
          snapshot.inspectDependencies(
              anchor: 'reactive:${worker.id}')['nodes'],
          contains(containsPair('id', 'reactive:${count.id}')));
      await worker.dispose();
      refresh();
      expect(
          snapshot.inspectDependencies(anchor: 'reactive:${count.id}')['nodes'],
          isNot(contains(containsPair('id', 'reactive:${worker.id}'))));
      snapshot.applyEvent(LevitSnapshotEvent(
          sessionId: 'old', state: {'inspectionVersion': 1}));
      expect(snapshot.supportsInspection, true);
      expect(snapshot.supportsReactiveDetails, false);
    });

    test('async worker reports processing, timing and redacted failure',
        () async {
      final input = 0.lx;
      final completion = Completer<void>();
      final uncaught = <Object>[];
      final zone = Zone.current.fork(
          specification: ZoneSpecification(
              handleUncaughtError: (_, __, ___, error, ____) =>
                  uncaught.add(error)));
      final worker = zone.run(() => LxWorker(
          input,
          (_) => Future.wait<void>([
                completion.future
                    .then((_) => throw StateError('private worker failure')),
              ]),
          enableMonitoring: true));
      addTearDown(input.dispose);
      addTearDown(worker.dispose);
      Map stats() {
        refresh();
        return snapshot.variables[worker.id]!.structuredValue!['value'] as Map;
      }

      zone.run(() => input.value++);
      expect(stats(), containsPair('isProcessing', true));
      completion.complete();
      await Future<void>.delayed(Duration.zero);
      expect(uncaught, [isStateError]);
      final finished = stats();
      expect(finished['runCount'], 1);
      expect(finished['isAsync'], true);
      expect(finished['isProcessing'], false);
      expect(finished['error'], '***');
      expect(finished['lastDurationUs'], isNonNegative);
      expect(finished['totalDurationUs'], finished['lastDurationUs']);
      expect(DateTime.tryParse(finished['lastRun'] as String), isNotNull);
      expect(jsonEncode(LevitMonitor.history.map((e) => e.data).toList()),
          isNot(contains('private worker failure')));
    });

    test(
        'batch previews freeze at each write and sensitivity scrubs retained values',
        () async {
      final rx = LxVar<Object?>(null);
      final secret = LxVar('private', isSensitive: true);
      addTearDown(rx.dispose);
      addTearDown(secret.dispose);
      // A monitor may publish just the batch, even when nested values are mutable.
      LevitMonitor.setFilter((event) => event is! LevitReactiveChangeEvent);
      addTearDown(() => LevitMonitor.setFilter(null));
      final items = <Object?>[secret, 1];
      Levit.batch(() {
        rx.value = {'items': items};
        items.add(2);
      });
      final batch = LevitMonitor.history.lastWhere((e) => e.type == 'batch');
      final entry = (batch.data['entries'] as List).single as Map;
      expect(entry['structuredValue'], {
        'value': {
          'items': ['***', 1]
        }
      });
      refresh();
      expect(
          snapshot.variables[rx.id]?.structuredValue, entry['structuredValue']);
      rx.isSensitive = true;
      refresh();
      expect(snapshot.variables[rx.id]?.structuredValue, isNull);
      expect(jsonEncode(LevitMonitor.history.map((e) => e.data).toList()),
          isNot(contains('private')));
      for (final e in LevitMonitor.history
          .where((e) => e.data['reactiveId'] == '${rx.id}')) {
        expect(e.data.containsKey('structuredValue'), false);
      }
      expect(
          (LevitMonitor.history
                  .lastWhere((e) => e.type == 'batch')
                  .data['entries'] as List)
              .single,
          isNot(contains('structuredValue')));
    });

    test(
        'enabling sensitivity within a batch keeps earlier writes scrubbed after it is disabled',
        () {
      final rx = LxVar<Object?>(null);
      addTearDown(rx.dispose);
      Levit.batch(() {
        rx.value = {'retained': 'private sample'};
        rx.isSensitive = true;
        rx.isSensitive = false;
        rx.value = {'public': 42};
      });
      final entries = LevitMonitor.history
          .lastWhere((e) => e.type == 'batch')
          .data['entries'] as List;
      expect(entries.first['isSensitive'], true);
      expect(entries.first.containsKey('structuredValue'), false);
      expect(entries.last['structuredValue'], {
        'value': {'public': 42}
      });
      expect(jsonEncode(LevitMonitor.history.map((e) => e.data).toList()),
          isNot(contains('private sample')));
    });

    test('custom redaction text shares the collection preview budget', () {
      LevitMonitor.setObfuscator((_) => '*' * 5000);
      addTearDown(() => LevitMonitor.setObfuscator(null));
      final secret = LxVar('private', isSensitive: true);
      final container = LxVar([secret]);
      addTearDown(secret.dispose);
      addTearDown(container.dispose);
      refresh();
      final preview = snapshot.variables[container.id]?.structuredValue;
      expect(preview, containsPair('truncated', true));
      expect(jsonEncode(preview).length, lessThan(1500));
    });

    test('status previews preserve successful and retained null fields', () {
      final source = LxVar<LxStatus<int?>>(LxIdle<int?>());
      addTearDown(source.dispose);
      Map? preview() {
        refresh();
        return snapshot.variables[source.id]?.structuredValue?['value'] as Map?;
      }

      expect(preview(), {'state': 'idle', 'hasLastValue': false});
      source.value = const LxSuccess<int?>(null);
      expect(preview(), {
        'state': 'success',
        'hasLastValue': true,
        'lastValue': null,
        'value': null,
      });
      source.value = LxWaiting<int?>.fromPrevious(source.value);
      expect(preview(),
          {'state': 'waiting', 'hasLastValue': true, 'lastValue': null});
      source.value = LxError<int?>.fromPrevious('offline', null, source.value);
      expect(preview(), {
        'state': 'error',
        'hasLastValue': true,
        'lastValue': null,
        'error': 'offline',
      });
    });

    test(
        'previews bound cyclic and oversized values and distinguish retained null',
        () async {
      final rx = LxVar<Object?>(null);
      addTearDown(rx.dispose);
      Map? preview() {
        refresh();
        return snapshot.variables[rx.id]?.structuredValue;
      }

      expect(preview(), {'value': null});
      final cycle = <Object?>[];
      cycle.add(cycle);
      rx.value = cycle;
      expect(preview(), containsPair('truncated', true));
      rx.value = List.generate(200, (i) => 'x' * 10000);
      expect(jsonEncode(preview()).length, lessThan(2000));
      expect(preview(), containsPair('truncated', true));
      rx.value = LxWaiting<int?>();
      expect(preview()?['value'], {'state': 'waiting', 'hasLastValue': false});
      rx.value = LxWaiting<int?>.fromPrevious(LxSuccess<int?>(null));
      expect(preview()?['value'],
          {'state': 'waiting', 'hasLastValue': true, 'lastValue': null});
      rx.value = {for (var i = 0; i < 100; i++) i: i};
      expect(preview(), containsPair('truncated', true));
      rx.value = {1: 'numeric key', '1': 'string key'};
      expect(preview(), containsPair('truncated', true));
      final nested = 7.lx;
      addTearDown(nested.dispose);
      rx.value = [nested];
      expect(preview()?['value'], ['<reactive #${nested.id}>']);
      rx.value = LxError<int>(StateError('failed'));
      expect(preview()?['value'], containsPair('state', 'error'));
      rx.value = [_Unprintable()];
      expect(preview()?['value'], '<unprintable>');
      rx.value = Object();
      expect(preview(), isNull);
    });
  });

  group('watch list restart', () {
    test('restarting ends watches, keeps their hits and accepts new sequences',
        () {
      final snapshot = LevitStateSnapshot();
      final watches = LevitWatchList('s');
      void change(int seq, int value) {
        final event = LevitEventEnvelope({
          'sessionId': 's',
          'seq': seq,
          'type': 'state_change',
          'reactiveId': '1',
          'name': 'count',
          'newValue': '$value',
          'typedValue': value,
        });
        snapshot.applyEnvelope(event);
        watches.observe(event);
      }

      change(100, 0);
      final before = watches.create(snapshot, 1, '==', 7);
      change(101, 7);

      watches.restart();
      snapshot.lastSeq = 0;
      final after = watches.create(snapshot, 1, '==', 7);
      change(1, 7);

      expect(before.toJson(), containsPair('ended', true));
      expect(before.toJson(), containsPair('hitCount', 1));
      final hit =
          (after.toJson(includeHits: true)['hits'] as List).single as Map;
      expect(hit['change']['seq'], 1);
      expect(hit['context'], isEmpty);
    });
  });
}
