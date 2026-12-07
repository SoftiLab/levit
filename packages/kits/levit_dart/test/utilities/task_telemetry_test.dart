import 'dart:async';

import 'package:levit_dart/tasks.dart';
import 'package:test/test.dart';

String _process(String input, LevitIsolateTaskContext ctx) => 'private result';

void main() {
  test('sensitive nested tasks keep correlation until the bridge rotates',
      () async {
    final events = <Map<String, Object?>>[];
    void emit(
        {required String namespace,
        required String name,
        required Map<String, Object?> attributes}) {
      events.add(attributes);
    }

    final engine =
        LevitTaskEngine(maxConcurrent: 1, ownerPath: 'private-owner');
    final parent = LevitTaskGroup(engine: engine);
    final child = LevitTaskGroup(engine: engine, parent: parent);
    addTearDown(engine.dispose);
    addTearDown(parent.dispose);
    addTearDown(LevitTaskTelemetry.detach);

    // A generated group ID can coincide with the caller's sensitive key.
    Future<int> run() => engine.schedule((_) => 1,
        id: child.id,
        group: child,
        metadata: LevitTaskMetadata(sensitive: true));
    LevitTaskTelemetry.attach(emit: emit);
    await run();
    expect(
        events.map((e) => e['transition']), ['queued', 'started', 'finished']);
    final first = events.first;
    for (final event in events) {
      expect(event['taskSensitive'], isTrue);
      expect(event.values, isNot(contains('private-owner')));
      expect(event.values, isNot(contains(child.id)));
      expect(event['parentGroupId'], parent.id);
      expect(event['groupId'], isNot(event['taskId']));
      for (final key in ['taskId', 'ownerPath', 'groupId', 'executionId']) {
        expect(event[key], isA<String>());
        expect(event[key], first[key]);
      }
    }

    LevitTaskTelemetry.attach(emit: emit);
    await run();
    for (final key in ['taskId', 'ownerPath', 'groupId']) {
      expect(events.last[key], isNot(first[key]));
    }
  });

  test('one bridge captures distinct executions across engines until detached',
      () async {
    final events = <Map<String, Object?>>[];
    void emit(
        {required String namespace,
        required String name,
        required Map<String, Object?> attributes}) {
      expect(namespace, 'levit.tasks');
      expect(name, 'transition');
      events.add(attributes);
    }

    final first = LevitTaskEngine(maxConcurrent: 1);
    LevitTaskTelemetry.attach(emit: emit);
    LevitTaskTelemetry.attach(emit: emit);
    final second = LevitTaskEngine(maxConcurrent: 1);
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    addTearDown(LevitTaskTelemetry.detach);
    var attempt = 0;
    await first.schedule((_) {
      if (++attempt == 1) throw StateError('private failure');
      return 'private result';
    },
        id: 'same',
        retryPolicy: LevitRetryPolicy(
            shouldRetry: (_, __) => true, initialDelay: Duration.zero));
    await second.scheduleIsolate(_process, 'private input', id: 'same');
    expect(events.map((e) => e['executionId']).toSet().length, 2);
    expect(events.map((e) => e['transition']), [
      'queued',
      'started',
      'retryScheduled',
      'started',
      'finished',
      'queued',
      'started',
      'isolateStarted',
      'isolateFinished',
      'finished'
    ]);
    final exit =
        events.singleWhere((e) => e['transition'] == 'isolateFinished');
    expect(exit['isolateActivityVersion'], 1);
    expect(exit['isolateStep'], 1);
    expect(exit['isolateOutcome'], 'succeeded');
    expect(exit['isolateDurationUs'], isNonNegative);
    expect(exit.containsKey('outcome'), isFalse);
    expect(events.map((e) => e['attempt']).toList().sublist(0, 5),
        [0, 1, 2, 2, 2]);
    expect(events.toString(), isNot(contains('private')));
    final blocker = Completer<void>();
    final active = first.schedule((_) => blocker.future);
    final queued = first.schedule((_) => 42, id: 'cancel-me');
    await Future<void>.delayed(Duration.zero);
    first.cancel('cancel-me');
    await expectLater(queued, throwsA(isA<LevitTaskCancelledException>()));
    final terminal = events.lastWhere((e) => e['taskId'] == 'cancel-me');
    expect(terminal['outcome'], 'cancelled');
    expect(terminal['cancellationReason'], isA<String>());
    blocker.complete();
    await active;
    final eventCount = events.length;
    LevitTaskTelemetry.detach();
    LevitTaskTelemetry.detach();
    await first.schedule((_) => 42);
    expect(events.length, eventCount);
  });
}
