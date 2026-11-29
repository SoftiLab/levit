import 'dart:async';

import 'package:levit_dart/tasks.dart';
import 'package:test/test.dart';

void main() {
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
    await second.schedule((_) => 42, id: 'same');
    expect(events.map((e) => e['executionId']).toSet().length, 2);
    expect(events.map((e) => e['transition']), [
      'queued',
      'started',
      'retryScheduled',
      'started',
      'finished',
      'queued',
      'started',
      'finished'
    ]);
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
