import 'dart:async';

import 'package:levit_dart/levit_dart.dart';
import 'package:levit_dart/tasks.dart';
import 'package:levit_dart/utilities.dart';
import 'package:test/test.dart';

const _private = LevitTaskMetadata(sensitive: true);

class _Owner extends LevitController with LevitTasksMixin {}

void main() {
  late List<Map<String, Object?>> events;

  setUp(() {
    events = [];
    LevitTaskTelemetry.attach(
      emit: ({required namespace, required name, required attributes}) =>
          events.add(attributes),
    );
  });
  tearDown(LevitTaskTelemetry.detach);

  /// Transitions this test's map emitted, in order.
  List<String?> transitions() =>
      [for (final e in events) e['transition'] as String?];

  void expectAllSensitive() {
    expect(events, isNotEmpty);
    for (final event in events) {
      expect(event['taskSensitive'], isTrue, reason: '$event');
    }
  }

  group('LevitAsyncMap metadata', () {
    test('marks the initial fetch and a refresh as sensitive', () async {
      final map = LevitAsyncMap<String, int>(
        (key, _) => key.length,
        metadata: _private,
      );
      addTearDown(map.dispose);

      expect(await map.fetch('private-key'), 11);
      expectAllSensitive();
      events.clear();

      await map.refresh('private-key');
      expectAllSensitive();
    });

    test('marks every retry attempt as sensitive', () async {
      var tries = 0;
      final map = LevitAsyncMap<int, int>(
        (key, _) {
          if (++tries < 3) throw const FormatException('transient');
          return key;
        },
        metadata: _private,
        retryPolicy: LevitRetryPolicy(
          shouldRetry: (error, _) => error is FormatException,
          maxRetries: 2,
          initialDelay: Duration.zero,
          maxDelay: Duration.zero,
          jitter: 0,
        ),
      );
      addTearDown(map.dispose);

      expect(await map.fetch(4), 4);
      expect(tries, 3);
      expect(events.map((e) => e['attempt']).toSet(), containsAll([0, 1, 2]));
      expectAllSensitive();
    });

    test('marks a load cancelled by closing the map as sensitive', () async {
      final started = Completer<void>();
      final map = LevitAsyncMap<int, int>(
        (key, ctx) async {
          started.complete();
          await ctx.cancelled;
          ctx.throwIfCancelled();
          return key;
        },
        metadata: _private,
      );
      final load = map.fetch(1).then<Object?>((v) => v, onError: (Object e) {
        return e;
      });
      await started.future;
      await map.dispose();
      expect(await load, isA<LevitTaskCancelledException>());
      // The terminal event for the abandoned load is also marked.
      expect(transitions(), ['queued', 'started', 'skipped']);
      expectAllSensitive();
    });

    test('uses opaque identifiers and keeps raw keys out of telemetry',
        () async {
      final engine =
          LevitTaskEngine(maxConcurrent: 1, ownerPath: 'staff-owner');
      final map = LevitAsyncMap<String, int>(
        (key, _) => key.length,
        engine: engine,
        name: 'admissions',
        metadata: _private,
      );
      addTearDown(engine.dispose);
      addTearDown(map.dispose);

      await map.fetch('student-42');
      expectAllSensitive();
      for (final event in events) {
        expect(event['ownerPath'], isNot('staff-owner'));
        for (final value in event.values) {
          expect('$value', isNot(contains('student-42')));
        }
      }
    });

    test('leaves telemetry unchanged when metadata is omitted', () async {
      final map = LevitAsyncMap<int, int>((key, _) => key);
      addTearDown(map.dispose);

      await map.fetch(1);
      expect(events, isNotEmpty);
      expect(events.any((e) => e.containsKey('taskSensitive')), isFalse);
    });

    test('controller and ref helpers forward metadata', () async {
      final scope = LevitScope.root('metadata-test');
      addTearDown(scope.dispose);
      final owner = scope.put<_Owner>(_Owner.new);
      final viaController = owner.lxAsyncMap<int, int>(
        (key, _) => key,
        metadata: _private,
      );
      expect(viaController.metadata, same(_private));
      await viaController.fetch(1);
      expectAllSensitive();

      final store = LevitStore<LevitAsyncMap<int, int>>(
        (ref) => ref.lxAsyncMap<int, int>((key, _) => key, metadata: _private),
      );
      final viaRef = scope.run(() => store.find());
      expect(viaRef.metadata, same(_private));
    });
  });
}
