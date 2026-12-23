import 'dart:async';
import 'package:levit_dart/levit_dart.dart';
import 'package:levit_dart/tasks.dart';
import 'package:test/test.dart';

class _Cache implements LevitTaskCacheProvider {
  final writing = Completer<void>();
  final release = Completer<void>();
  final values = <String, Map<String, dynamic>>{};
  @override
  Future<Map<String, dynamic>?> read(String key) async => values[key];
  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }

  @override
  Future<void> write(String key, Map<String, dynamic> data) async {
    if (!writing.isCompleted) {
      writing.complete();
      await release.future;
    }
    values[key] = data;
  }
}

void main() {
  test('queued and coalesced tasks use the submitting scope across awaits',
      () async {
    final root = Levit.createScope('app');
    addTearDown(root.dispose);
    final a = root.createScope('a')..put(() => 'a');
    final b = root.createScope('b')..put(() => 'b');
    final engine = LevitTaskEngine(maxConcurrent: 1);
    addTearDown(engine.dispose);
    final gate = Completer<void>();
    final first = a.run(() => engine.schedule((_) => gate.future, id: 'read'));
    final tail = a.run(() => engine.schedule((_) => 'stale',
        id: 'read', conflictPolicy: LevitTaskConflictPolicy.coalesceLatest));
    final latest = b.run(() => engine.schedule((_) async {
          await Future<void>.value();
          return Levit.find<String>();
        }, id: 'read', conflictPolicy: LevitTaskConflictPolicy.coalesceLatest));
    final attempts = <String>[];
    final queued = b.run(() => engine.schedule((_) {
          attempts.add(Levit.find<String>());
          if (attempts.length == 1) throw StateError('retry');
          return Levit.find<String>();
        },
            retryPolicy: LevitRetryPolicy(
              shouldRetry: (_, __) => true,
              initialDelay: Duration.zero,
              maxRetries: 1,
            )));
    await a.dispose();
    gate.complete();
    await first;
    expect(await Future.wait([tail, latest, queued]), ['b', 'b', 'b']);
    expect(attempts, ['b', 'b']);
  });

  test('queued cancellation observers run in the submitting scope', () async {
    final owner = Levit.createScope('owner')..put(() => 'owner');
    addTearDown(owner.dispose);
    final engine = LevitTaskEngine(maxConcurrent: 1);
    addTearDown(engine.dispose);
    final gate = Completer<void>();
    final first = engine.schedule((_) => gate.future);
    final seen = <String>[];
    final queued = owner.run(() => engine.submit(
          (_) => 42,
          onCancel: () => seen.add(Levit.find<String>()),
          onEvent: (event) {
            if (event.phase == LevitTaskPhase.completed) {
              seen.add(Levit.find<String>());
            }
          },
        ));
    queued.cancel();
    gate.complete();
    await expectLater(
        queued.result, throwsA(isA<LevitTaskCancelledException>()));
    await first;
    expect(seen, ['owner', 'owner']);
  });

  test('tree listeners cannot strand slots during admission or completion',
      () async {
    final engine = LevitTaskEngine(maxConcurrent: 1);
    engine.taskTree.addListener(() => throw StateError('observer'));
    expect(await engine.schedule((_) => 1), 1);
    expect(await engine.schedule((_) => 2), 2);
    expect(engine.runningCount, 0);
    expect(engine.pendingCount, 0);
    await engine.dispose();
  });

  test(
      'same engine leaf submission fails promptly without occupying another slot',
      () async {
    final engine = LevitTaskEngine(maxConcurrent: 1);
    addTearDown(engine.dispose);
    await engine.schedule((_) async {
      await Future<void>.value();
      expect(() => engine.schedule((_) => 42), throwsStateError);
    });
    expect(engine.pendingCount, 0);
    expect(
        await engine.rootGroup.runGroup((group) => group.schedule((_) => 42)),
        42);
  });

  for (final slots in [1, 2]) {
    test('superseded writes leave the newest cached value with $slots workers',
        () async {
      final cache = _Cache();
      final engine =
          LevitTaskEngine(maxConcurrent: slots, cacheProvider: cache);
      addTearDown(engine.dispose);
      final policy = LevitTaskCachePolicy<String>(
          ttl: const Duration(minutes: 1),
          toJson: (v) => {'v': v},
          fromJson: (m) => m['v'] as String);
      final old =
          engine.submit((_) => 'old', id: 'profile', cachePolicy: policy);
      await cache.writing.future;
      final superseded =
          expectLater(old.result, throwsA(isA<LevitTaskSupersededException>()));
      final replacement = engine.schedule((_) => 'new',
          id: 'profile',
          conflictPolicy: LevitTaskConflictPolicy.restart,
          cachePolicy: policy);
      try {
        if (slots == 2) expect(await replacement, 'new');
      } finally {
        cache.release.complete();
      }
      await superseded;
      expect(await replacement, 'new');
      expect(
          await engine.schedule((_) => fail('cache miss'),
              id: 'profile', cachePolicy: policy),
          'new');
    });
  }
}
