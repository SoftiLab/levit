import 'dart:async';
import 'dart:convert';
import 'package:levit/levit.dart';
import 'package:levit_monitor/levit_monitor.dart';
import 'package:levit_monitor/spi.dart';
import 'package:test/test.dart';

void main() {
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
        await v.close();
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
        snapshot.inspectDependencies(anchor: 'reactive:${worker.id}')['nodes'],
        contains(containsPair('id', 'reactive:${count.id}')));
    await worker.close();
    refresh();
    expect(
        snapshot.inspectDependencies(anchor: 'reactive:${count.id}')['nodes'],
        isNot(contains(containsPair('id', 'reactive:${worker.id}'))));
    snapshot.applyEvent(
        LevitSnapshotEvent(sessionId: 'old', state: {'inspectionVersion': 1}));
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
    addTearDown(input.close);
    addTearDown(worker.close);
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
    addTearDown(rx.close);
    addTearDown(secret.close);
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
    addTearDown(rx.close);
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
    addTearDown(secret.close);
    addTearDown(container.close);
    refresh();
    final preview = snapshot.variables[container.id]?.structuredValue;
    expect(preview, containsPair('truncated', true));
    expect(jsonEncode(preview).length, lessThan(1500));
  });

  test('status previews preserve successful and retained null fields', () {
    final source = LxVar<LxStatus<int?>>(LxIdle<int?>());
    addTearDown(source.close);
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
    addTearDown(rx.close);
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
    addTearDown(nested.close);
    rx.value = [nested];
    expect(preview()?['value'], ['<reactive #${nested.id}>']);
    rx.value = LxError<int>(StateError('failed'));
    expect(preview()?['value'], containsPair('state', 'error'));
    rx.value = [_Unprintable()];
    expect(preview()?['value'], '<unprintable>');
    rx.value = Object();
    expect(preview(), isNull);
  });
}

class _Unprintable {
  @override
  String toString() => throw StateError('cannot display');
}
