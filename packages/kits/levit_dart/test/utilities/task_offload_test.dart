import 'dart:async';
import 'dart:isolate';

import 'package:levit_dart/tasks.dart';
import 'package:test/test.dart';

(String, String, int) _identity(int value, LevitIsolateTaskContext ctx) {
  ctx.reportProgress(.5);
  return (ctx.taskId, ctx.executionId, ctx.attempt);
}

void _ignoreInput(Object input, LevitIsolateTaskContext ctx) {}

int _resize(int input, LevitIsolateTaskContext ctx) => input * 2;

Future<void> _waitForRelease(SendPort host, LevitIsolateTaskContext ctx) async {
  final commands = ReceivePort();
  host.send(commands.sendPort);
  try {
    await commands.first;
  } finally {
    commands.close();
  }
}

Future<void> _waitForCancellation(
    SendPort host, LevitIsolateTaskContext ctx) async {
  ctx.reportProgress(.25);
  await ctx.cancelled;
  host.send(ctx.cancellationReason!.kind);
  await _waitForRelease(host, ctx);
  ctx.throwIfCancelled();
}

void main() {
  test('offloads keep one execution and map progress across sequential steps',
      () async {
    final events = <LevitTaskEvent>[];
    final engine = LevitTaskEngine(maxConcurrent: 1, onTaskEvent: events.add);
    addTearDown(engine.dispose);
    final task = engine.submit((ctx) async {
      for (final bounds in [
        (double.nan, 1.0),
        (0.0, 1.1),
        (-.1, .5),
        (.5, .1)
      ]) {
        await expectLater(
            ctx.offload(_identity, 1,
                progressStart: bounds.$1, progressEnd: bounds.$2),
            throwsArgumentError);
      }
      final first = await ctx.offload(_identity, 1, progressEnd: .4);
      final second = await ctx.offload(_identity, 2, progressStart: .4);
      return [first, second];
    }, id: 'photo');
    expect(await task.result, List.filled(2, ('photo', task.executionId, 1)));
    expect(
        events
            .where((e) => e.type == LevitTaskEventType.progress)
            .map((e) => e.progress),
        [.2, .7]);
    expect(events.map((e) => e.executionId).toSet(), {task.executionId});
    final steps = events.where((e) => e.isolateStep != null);
    expect(steps.map((e) => e.isolateStep), [1, 1, 2, 2]);
    expect(steps.map((e) => e.isolateOutcome), [
      null,
      LevitTaskOutcome.succeeded,
      null,
      LevitTaskOutcome.succeeded,
    ]);
    expect(steps.where((e) => e.isolateDuration != null).length, 2);
    expect(
        steps.every(
            (e) => e.phase == LevitTaskPhase.running && e.outcome == null),
        isTrue);
    expect(
        events.where((e) => e.type == LevitTaskEventType.queued), hasLength(1));
  });

  test('a receive port fails the step without reporting a live isolate',
      () async {
    final events = <LevitTaskEvent>[];
    final engine = LevitTaskEngine(maxConcurrent: 1, onTaskEvent: events.add);
    final port = ReceivePort();
    addTearDown(port.close);
    addTearDown(engine.dispose);
    await expectLater(
        engine.scheduleIsolate(_ignoreInput, port), throwsArgumentError);
    final step = events.where((e) => e.isolateStep != null).single;
    expect(step.type, LevitTaskEventType.isolateFinished);
    expect(step.isolateDuration, isNull);
    expect(step.isolateOutcome, LevitTaskOutcome.failed);
    expect(events.last.outcome, LevitTaskOutcome.failed);
  });

  test('a cached isolate submission returns before spawning its worker',
      () async {
    final events = <LevitTaskEvent>[];
    final engine = LevitTaskEngine(maxConcurrent: 1, onTaskEvent: events.add);
    addTearDown(engine.dispose);
    final cache = LevitTaskCachePolicy<int>(
      ttl: const Duration(minutes: 1),
      toJson: (value) => {'value': value},
      fromJson: (json) => json['value'] as int,
    );
    expect(
        await engine.scheduleIsolate(_resize, 3,
            id: 'photo', cachePolicy: cache),
        6);
    final cached =
        engine.submitIsolate(_resize, 4, id: 'photo', cachePolicy: cache);
    expect(await cached.result, 6);
    final replay = events.where((e) => e.executionId == cached.executionId);
    expect(replay.last.outcome, LevitTaskOutcome.cacheHit);
    expect(replay.where((e) => e.isolateStep != null), isEmpty);
  });

  test(
      'group cancellation reaches the isolate and the next task waits for its cleanup',
      () async {
    final port = ReceivePort();
    addTearDown(port.close);
    final messages = StreamIterator<dynamic>(port);
    final events = <LevitTaskEvent>[];
    final engine = LevitTaskEngine(maxConcurrent: 1, onTaskEvent: events.add);
    addTearDown(engine.dispose);
    final group = LevitTaskGroup(engine: engine, name: 'Photos');
    final started = Completer<void>();
    final task = engine.submit(
        (ctx) => ctx.offload(_waitForCancellation, port.sendPort),
        group: group,
        onProgress: (_) => started.complete());
    final cancelled = expectLater(
        task.result,
        throwsA(isA<LevitTaskCancelledException>().having((e) => e.reason.kind,
            'reason', LevitTaskCancellationKind.parentCancelled)));
    var nextStarted = false;
    final next = engine.schedule((_) => nextStarted = true);
    await started.future;
    group.cancel(const LevitTaskCancellationReason(
        LevitTaskCancellationKind.parentCancelled));
    expect(await messages.moveNext(), isTrue);
    expect(messages.current, LevitTaskCancellationKind.parentCancelled);
    expect(await messages.moveNext(), isTrue);
    expect(nextStarted, isFalse);
    expect(events.where((e) => e.isolateStep != null).single.type,
        LevitTaskEventType.isolateStarted);
    (messages.current as SendPort).send(true);
    await cancelled;
    expect(await next, isTrue);
    expect(
        events
            .singleWhere((e) => e.type == LevitTaskEventType.isolateFinished)
            .isolateOutcome,
        LevitTaskOutcome.cancelled);
    await messages.cancel();
  });

  test('a returning callback joins its offload and releases its context',
      () async {
    final engine = LevitTaskEngine(maxConcurrent: 1);
    addTearDown(engine.dispose);
    final port = ReceivePort();
    addTearDown(port.close);
    late LevitTaskContext owner;
    final overlap = Completer<void>();
    final task = engine.schedule((ctx) async {
      owner = ctx;
      unawaited(ctx.offload(_waitForRelease, port.sendPort));
      await expectLater(ctx.offload(_identity, 0), throwsStateError);
      overlap.complete();
      return 42;
    });
    var nextStarted = false;
    final next = engine.schedule((_) => nextStarted = true);
    final release = await port.first as SendPort;
    await overlap.future;
    expect(nextStarted, isFalse);
    release.send(true);
    expect(await task, 42);
    expect(await next, isTrue);
    await expectLater(owner.offload(_identity, 1), throwsStateError);
  });

  test(
      'a failed callback drains its offload before retrying the original execution',
      () async {
    final events = <LevitTaskEvent>[];
    final engine = LevitTaskEngine(maxConcurrent: 1, onTaskEvent: events.add);
    addTearDown(engine.dispose);
    final port = ReceivePort();
    addTearDown(port.close);
    final messages = StreamIterator<dynamic>(port);
    late LevitTaskContext first;
    final problem = StateError('retry this attempt');
    final retryErrors = <Object>[];
    final task = engine.submit((ctx) {
      if (ctx.attempt == 1) {
        first = ctx;
        unawaited(ctx.offload(_waitForCancellation, port.sendPort));
        throw problem;
      }
      return ctx.offload(_identity, 1);
    },
        id: 'photo',
        retryPolicy: LevitRetryPolicy(
            maxRetries: 1,
            initialDelay: Duration.zero,
            shouldRetry: (e, _) {
              retryErrors.add(e);
              return identical(e, problem);
            }));
    expect(await messages.moveNext(), isTrue);
    expect(messages.current, LevitTaskCancellationKind.parentCancelled);
    expect(await messages.moveNext(), isTrue);
    expect(retryErrors, isEmpty);
    (messages.current as SendPort).send(true);
    expect(await task.result, ('photo', task.executionId, 2));
    expect(retryErrors, [same(problem)]);
    final steps = events.where((e) => e.isolateStep != null);
    expect(steps.map((e) => (e.attempt, e.isolateStep, e.isolateOutcome)), [
      (1, 1, null),
      (1, 1, LevitTaskOutcome.cancelled),
      (2, 1, null),
      (2, 1, LevitTaskOutcome.succeeded),
    ]);
    expect(steps.map((e) => e.executionId).toSet(), {task.executionId});
    await expectLater(first.offload(_identity, 1), throwsStateError);
    await messages.cancel();
  });
}
