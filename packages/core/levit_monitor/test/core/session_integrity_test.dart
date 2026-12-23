import 'dart:async';

import 'package:levit/levit.dart';
import 'package:levit/tasks.dart';
import 'package:levit_monitor/levit_monitor.dart';
import 'package:levit_monitor/spi.dart';
import 'package:test/test.dart';

import '../../example/stream_registry.dart';
import '../../example/task_adapter.dart';

class _Sink implements LevitTransport {
  final rows = <Map<String, dynamic>>[];
  final connect = StreamController<void>.broadcast(sync: true);
  @override
  int get droppedEvents => 0;
  @override
  Stream<void> get onConnect => connect.stream;
  @override
  void send(LevitMonitorEvent event) => rows.add(event.toJson());
  @override
  Future<void> flush() async {}
  @override
  Future<void> close() => connect.close();

  Future<Map<String, dynamic>> reconnect() async {
    connect.add(null);
    await Future<void>.delayed(Duration.zero);
    await LevitMonitor.flush();
    return Map<String, dynamic>.from(rows.lastWhere((row) =>
        row['type'] == 'snapshot' &&
        row['state']['snapshotKind'] == 'reconnect')['state'] as Map);
  }
}

class _Owner extends LevitController {}

class _PrivateJobs extends LevitController with LevitReactiveTasksMixin {}

class _Captured extends LevitController {
  late final field = lxComputed(() => 1);
  _Captured() {
    own(0.lx);
  }
  @override
  void onInit() {
    super.onInit();
    expect(field.value, 1);
  }
}

abstract class _Port {}

class _Service implements _Port, LevitDisposable {
  int closed = 0;
  @override
  void dispose() => closed++;
}

void main() {
  tearDown(() async {
    LevitMonitor.setFilter(null);
    LevitTaskTelemetry.detach();
    await LevitMonitor.detach();
    await Levit.reset(force: true);
  });

  test(
      'constructor metadata protects the first synchronous event and reconnect',
      () async {
    final sink = _Sink();
    await LevitMonitor.attach(transport: sink, historyCapacity: 64);
    final initial = <Map<String, dynamic>>[];
    LevitMonitor.setFilter((event) {
      final row = event.toJson();
      if (row['type'] == 'reactive_init') initial.add(row);
      return true;
    });
    const seed = 'private-seed';
    final owner = Levit.put(_Owner.new);
    final token = seed.lxVarNullable(name: 'token', isSensitive: true);
    final values = <LxReactive>[
      token,
      seed.lxVar(name: 'scalar', isSensitive: true),
      LxList.from([seed], name: 'list', isSensitive: true),
      LxMap.from({seed: 1}, name: 'map', isSensitive: true),
      LxSet.from({seed}, name: 'set', isSensitive: true),
      Levit.currentScope.findStore(LevitStore((ref) => ref.lxStream(
          () => const Stream<String>.empty(),
          initial: seed,
          name: 'store',
          isSensitive: true))),
      LxStream(const Stream<String>.empty(),
          initial: seed, name: 'stream', isSensitive: true),
      LxStream.idle(initial: seed, name: 'idle', isSensitive: true),
      owner.lxStream(() => const Stream<String>.empty(),
          initial: seed, name: 'defer', isSensitive: true),
      LxFuture.idle(initial: seed, name: 'idleFuture', isSensitive: true),
      LxFuture.from(() => Future.value(seed),
          initial: seed, name: 'from', isSensitive: true),
      owner.lxFuture(Future.value('private-update'),
          initial: seed, name: 'future', isSensitive: true),
      owner.lxComputed(() => seed, name: 'sync', isSensitive: true),
      owner.lxAsyncComputed(() async => seed,
          initial: seed, name: 'async', isSensitive: true),
      LxComputed.async(() async => seed,
          initial: seed, name: 'factory', isSensitive: true),
      LxComputed.deferred(() => seed,
          initial: seed, name: 'deferred', isSensitive: true),
    ];
    expect(token.value, seed);
    token.value = null;
    expect(token.value, isNull);
    token.value = 'private-replacement';
    final control = LxStream.idle(initial: 'readable', name: 'control');
    final source = {'public-entry': 1};
    final publicMap = source.lx;
    source.clear();
    expect(publicMap['public-entry'], 1);
    final mapEvent = initial
        .singleWhere((row) => row['reactiveId'] == publicMap.id.toString());
    expect(mapEvent['name'], isNull);
    expect(mapEvent['isSensitive'], isFalse);
    expect(mapEvent.toString(), contains('public-entry'));
    for (final value in values) {
      final row = initial
          .singleWhere((row) => row['reactiveId'] == value.id.toString());
      expect(row['name'], isNotNull);
      expect(row['name'], value.name);
      expect(row['isSensitive'], isTrue);
    }
    await Future<void>.delayed(Duration.zero);
    await LevitMonitor.flush();
    expect(initial.toString(), contains('readable'));
    for (final data in [
      initial,
      sink.rows,
      LevitMonitor.history.map((e) => e.data).toList(),
      await sink.reconnect()
    ]) {
      expect(data.toString(), isNot(contains('private-')));
    }
    await Levit.delete<_Owner>();
    for (final value in values) {
      await value.close();
    }
    await control.close();
    await publicMap.close();
  });

  test(
      'registry eviction releases children independently of assigned owner IDs',
      () async {
    final sink = _Sink();
    await LevitMonitor.attach(transport: sink);
    final owner = Levit.put(SelectionController.new);
    final registry = owner.streams;
    final children = List.generate(
        4, (i) => registry.open(i, () => const Stream<int>.empty()));
    final direct = owner.own(0.lx);
    final orphan = 1.lx;
    final shadow = LevitStateSnapshot();
    shadow.applyEnvelope(LevitEventEnvelope({
      'type': 'snapshot',
      'sessionId': 'test',
      'seq': 0,
      'state': await sink.reconnect(),
    }));
    expect(shadow.variables[direct.id]!.cleanupOwnerId, owner.ownerPath);
    expect(shadow.variables[children.first.id]!.ownerId, owner.ownerPath);
    expect(shadow.variables[children.first.id]!.cleanupOwnerId, isNull);
    final finding = LevitSnapshotDiagnostics.analyze(shadow)
        .singleWhere((f) => f.code == 'unowned_reactives');
    expect(finding.details['count'], 1);
    await registry.evict(0);
    await registry.evict(1);
    expect(registry.length, 2);
    expect((LevitMonitor.snapshot!['variables'] as List).map((v) => v['id']),
        isNot(contains(children.first.id)));
    await Levit.delete<SelectionController>();
    await orphan.close();
    await LevitMonitor.flush();
    expect(registry.length, 0);
    for (final child in children) {
      expect(
          sink.rows.where((row) =>
              row['type'] == 'reactive_dispose' &&
              row['reactiveId'] == child.id.toString()),
          hasLength(1));
    }
  });

  test('comparison tracks a borrowed listener through real controller teardown',
      () async {
    final sink = _Sink();
    await LevitMonitor.attach(transport: sink);
    final owner = Levit.put(_Owner.new);
    final borrowed = owner.own('private-data'.lx, dispose: (_) {});
    borrowed.ownerId = 'external-registry';
    borrowed.addListener(() {});
    final id = LevitMonitor.snapshot?['sessionId'] as String;
    LevitStateSnapshot read() => LevitStateSnapshot()
      ..applyEnvelope(LevitEventEnvelope(
          {'type': 'snapshot', 'state': LevitMonitor.snapshot}));
    final baseline = LevitSnapshotBaseline.capture(id, read());
    await Levit.delete<_Owner>();
    final report = baseline.compare(id, read());
    expect(report.findings.single.code, 'cleanup_registration_lost');
    expect(report.toJson().toString(), isNot(contains('private-data')));
    await borrowed.close();
    final settled = baseline.compare(id, read());
    expect(settled.findings, isEmpty);
    expect(settled.totals['listeners']?['delta'], -1);
  });

  test('assigned ownership cannot move or extend cleanup registration',
      () async {
    final sink = _Sink();
    await LevitMonitor.attach(transport: sink);
    final owner = Levit.put(_Owner.new);
    final path = owner.ownerPath;
    final value = owner.own(0.lx, dispose: (_) {});
    value.ownerId = 'external-registry';
    Map row() => (LevitMonitor.snapshot!['variables'] as List)
        .singleWhere((row) => row['id'] == value.id) as Map;
    expect(row()['ownerId'], 'external-registry');
    expect(row()['cleanupOwnerId'], path);
    await Levit.delete<_Owner>();
    expect(row()['cleanupOwnerId'], isNull);
    await value.close();
  });

  test('debug ownership warnings skip capture and custom cleanup', () async {
    final sites = <StackTrace>[];
    LevitController.onRedundantOwnership = sites.add;
    addTearDown(() => LevitController.onRedundantOwnership = null);
    final owner = Levit.put(_Owner.new);
    Levit.put(_Captured.new);
    expect(sites, isEmpty);
    final value = owner.own(owner.lxComputed(() => 1));
    owner.own(value, dispose: (v) => v.close());
    expect(sites, hasLength(1));
    await Levit.delete<_Owner>();
  });

  test('private task IDs rotate on reattachment and tree labels stay local',
      () async {
    final sink = _Sink();
    await LevitMonitor.attach(transport: sink, historyCapacity: 64);
    final engine =
        LevitTaskEngine(maxConcurrent: 1, ownerPath: 'private-owner');
    final adapter = TaskMonitorAdapter(engine, ownerPath: 'private-owner');
    for (var i = 0; i < 2; i++) {
      LevitTaskTelemetry.attach(emit: LevitMonitor.emitCustomEvent);
      await engine.schedule((_) => 1,
          id: 'private-key',
          metadata: const LevitTaskMetadata(sensitive: true));
    }
    LevitMonitor.emitCustomEvent(
        namespace: 'levit.tasks',
        name: 'transition',
        attributes: {'taskSensitive': true, 'taskId': 'private-key'},
        sensitive: true);
    await LevitMonitor.flush();
    final tasks = sink.rows
        .where((r) => r['name'] == 'transition' && r['attributes'] is Map);
    expect(tasks.map((r) => r['attributes']['taskId']).toSet(), hasLength(2));
    expect(sink.rows.toString(), isNot(contains('private-')));
    expect(LevitMonitor.snapshot.toString(), isNot(contains('private-')));
    await adapter.dispose();
    await engine.dispose();
  });

  test('private task maps and filtered stream values stay out of all telemetry',
      () async {
    final sink = _Sink();
    await LevitMonitor.attach(transport: sink, historyCapacity: 128);
    LevitTaskTelemetry.attach(emit: LevitMonitor.emitCustomEvent);
    final scope = Levit.createScope('jobs');
    addTearDown(scope.dispose);
    final jobs = scope.put(_PrivateJobs.new);
    await jobs.runTask((_) => 'private-result',
        id: 'private-id', metadata: const LevitTaskMetadata(sensitive: true));
    await jobs.runTask((_) => 1, id: 'ordinary');
    final input = StreamController<String>.broadcast();
    final source = LxStream(input.stream, isSensitive: true);
    final output = source.where((_) => true);
    addTearDown(input.close);
    addTearDown(source.close);
    addTearDown(output.close);
    output.addListener(() {});
    input.add('private-stream');
    await Future<void>.delayed(Duration.zero);
    expect(output.status.valueOrNull, 'private-stream');
    await LevitMonitor.flush();
    expect(sink.rows.toString(), contains('ordinary'));
    for (final data in [
      sink.rows,
      LevitMonitor.history.map((e) => e.data).toList(),
      LevitMonitor.snapshot,
      await sink.reconnect()
    ]) {
      expect(data.toString(), isNot(contains('private-')));
    }
  });

  for (final capacity in [0, 32]) {
    test('private task keys stay opaque with history capacity $capacity',
        () async {
      final first = _Sink();
      final second = _Sink();
      await LevitMonitor.attach(
          transports: [first, second], historyCapacity: capacity);
      final emitted = <Map<String, Object?>>[];
      LevitTaskTelemetry.attach(
          emit: ({required namespace, required name, required attributes}) {
        emitted.add(attributes);
        LevitMonitor.emitCustomEvent(
            namespace: namespace, name: name, attributes: attributes);
      });
      final engine = LevitTaskEngine(maxConcurrent: 1);
      addTearDown(engine.dispose);
      const private = LevitTaskMetadata(sensitive: true);
      var attempts = 0;
      await engine.schedule((_) {
        if (++attempts == 1) throw StateError('retry');
        return 1;
      },
          id: 'private-alpha',
          metadata: private,
          retryPolicy: LevitRetryPolicy(
              initialDelay: Duration.zero, shouldRetry: (_, __) => true));
      await engine.schedule((_) => 2, id: 'private-beta', metadata: private);
      await engine.schedule((_) => 3, id: 'ordinary');
      await LevitMonitor.flush();
      expect(emitted.toString(), isNot(contains('private-')));
      for (final sink in [first, second]) {
        final rows =
            sink.rows.where((e) => e['namespace'] == 'levit.tasks').toList();
        final sensitive = rows
            .where((e) => e['isSensitive'] == true)
            .map((e) => e['attributes'] as Map)
            .toList();
        expect(sensitive, hasLength(8));
        expect(sensitive.map((a) => a['taskId']).toSet(), hasLength(2));
        expect(sensitive.take(5).map((a) => a['executionId']).toSet(),
            hasLength(1));
        expect(sensitive.take(5).map((a) => a['taskId']).toSet(), hasLength(1));
        expect(rows.last['attributes']['taskId'], 'ordinary');
        expect(sink.rows.toString(), isNot(contains('private-')));
      }
      expect(LevitMonitor.history.map((e) => e.data).toList().toString(),
          isNot(contains('private-')));
      expect(LevitMonitor.snapshot.toString(), isNot(contains('private-')));
      final snapshot = await first.reconnect();
      expect(snapshot.toString(), isNot(contains('private-')));
      if (capacity > 0) expect(snapshot.toString(), contains('retryScheduled'));
    });
  }

  test('canonical deletion and reset retire aliases in only their own scope',
      () async {
    final sink = _Sink();
    await LevitMonitor.attach(transport: sink);
    final scope = Levit.createScope('primary');
    final sibling = Levit.createScope('sibling');
    final service = scope.put(_Service.new);
    sibling.put(_Service.new);
    sibling.bindExisting<_Port, _Service>();
    scope.bindExisting<_Port, _Service>();
    await scope.delete<_Port>();
    expect(service.closed, 0);
    scope.bindExisting<_Port, _Service>();
    scope.bindExisting<_Port, _Service>(tag: 'secondary');
    await scope.delete<_Service>();
    expect(service.closed, 1);
    expect(scope.registeredKeys, isEmpty);
    await LevitMonitor.flush();
    expect(LevitMonitor.snapshot!['dependencies'], hasLength(2));
    final next = scope.put(_Service.new);
    scope.bindExisting<_Port, _Service>();
    await scope.reset();
    expect(next.closed, 1);
    expect((await sink.reconnect())['dependencies'], hasLength(2));
    expect(sibling.find<_Port>(), same(sibling.find<_Service>()));
    await scope.dispose();
    await sibling.dispose();
  });
}
