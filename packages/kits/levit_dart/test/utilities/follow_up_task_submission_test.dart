import 'dart:async';

import 'package:levit_dart/levit_dart.dart';
import 'package:levit_dart/tasks.dart';
import 'package:test/test.dart';

void main() {
  const limit = Duration(seconds: 3);
  late LevitTaskEngine engine;
  setUp(() => engine = LevitTaskEngine(maxConcurrent: 1));
  tearDown(() => engine.dispose());

  test('every lifecycle callback of a leaf can submit follow-up work',
      () async {
    final ran = <String>[];
    final followUps = <Future<void>>[];
    void followUp(String name) => followUps
        .add(engine.schedule<void>((_) => ran.add(name), id: 'after $name'));

    await engine.schedule<void>(
      (context) => context.reportProgress(0.5),
      onStart: () => followUp('start'),
      onProgress: (_) => followUp('progress'),
      onSuccess: (_) => followUp('success'),
      onEvent: (event) {
        if (event.type == LevitTaskEventType.finished) followUp('event');
      },
    );
    await expectLater(
      engine.schedule<void>((_) => throw StateError('offline'),
          onError: (_, __) => followUp('error')),
      throwsA(isA<StateError>()
          .having((error) => error.message, 'message', 'offline')),
    );
    await Future.wait(followUps).timeout(limit);

    expect(ran, ['start', 'progress', 'success', 'event', 'error']);
  });

  test('a write inside a leaf can start tasks through its observers', () async {
    final query = ''.lx;
    final ran = <String>[];
    final started = <Future<void>>[];
    void start(String name) => started.add(engine.schedule<void>((_) {
          ran.add(name);
        }));
    query.addListener(() => start('listener'));
    final worker = LxWorker(query, (_) async {
      await Future<void>.delayed(Duration.zero);
      start('worker');
    });
    final results = LxAsyncComputed(() {
      final current = query.value;
      return engine.schedule((_) {
        ran.add('computed');
        return current;
      });
    });
    results.addListener(() {});
    await results.wait;
    ran.clear();

    await engine.schedule<void>((_) async {
      query.value = 'a';
      Levit.batch(() => query.value = 'b');
      await Future<void>.delayed(const Duration(milliseconds: 5));
    });
    await Future.wait(started).timeout(limit);
    await results.wait.timeout(limit);

    expect(ran.toSet(), {'listener', 'worker', 'computed'});
    expect(ran.where((name) => name == 'listener'), hasLength(2));
    await worker.close();
    await results.close();
  });

  test('the body of a leaf still cannot wait on its own slot', () async {
    final value = 0.lx;
    value.addListener(() {});
    await engine.schedule<void>((_) async {
      value.value++;
      expect(() => engine.schedule((_) => 1), throwsStateError);
      await Future<void>.delayed(Duration.zero);
      expect(() => engine.submit((_) => 1), throwsStateError);
      Levit.batch(
          () => expect(() => engine.submit((_) => 1), throwsStateError));
    });
  });

  test('callbacks and listeners can submit follow-up work after an await',
      () async {
    final ran = <String>[];
    final followUps = <Future<void>>[];
    Future<void> later(String name) async {
      await Future<void>.delayed(Duration.zero);
      followUps.add(engine.schedule<void>((_) => ran.add(name)));
    }

    final value = 0.lx;
    value.addListener(() => later('listener'));
    await engine.schedule<void>(
      (_) async {
        value.value++;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      },
      onStart: () => later('start'),
      onSuccess: (_) => later('success'),
    );
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await Future.wait(followUps).timeout(limit);

    expect(ran.toSet(), {'listener', 'start', 'success'});
  });

  test('a follow-up task still cannot wait on its own slot', () async {
    late Future<void> followUp;
    await engine.schedule<void>(
      (_) {},
      onStart: () => followUp = engine.schedule<void>((_) async {
        await Future<void>.delayed(Duration.zero);
        expect(() => engine.submit((_) => 1), throwsStateError);
      }),
    );
    await followUp.timeout(limit);
  });
}
