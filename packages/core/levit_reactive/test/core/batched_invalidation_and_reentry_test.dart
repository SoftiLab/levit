import 'dart:async';

import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

final class _RecordingMiddleware extends LevitReactiveMiddleware {
  _RecordingMiddleware({
    this.onSetHook,
    this.onInitHook,
  });

  final LevitReactiveOnSet? onSetHook;
  final void Function(LxReactive)? onInitHook;
  int setCount = 0;

  @override
  LevitReactiveOnSet? get onSet =>
      onSetHook ??
      (next, reactive, change) => (value) {
            setCount++;
            next(value);
          };

  @override
  void Function(LxReactive reactive)? get onInit => onInitHook;
}

void main() {
  tearDown(Lx.clearMiddlewares);

  test('listener changes during dispatch apply on the next write', () async {
    final source = 0.lx;
    addTearDown(source.close);
    final events = <String>[];
    void removed() => events.add('removed');
    void added() => events.add('added');
    source.addListener(() {
      events.add('first');
      source.removeListener(removed);
      source.addListener(added);
    });
    source.addListener(removed);
    source.addListener(() => events.add('last'));
    source.value = 1;
    expect(events, ['first', 'removed', 'last']);
    events.clear();
    source.value = 2;
    expect(events, ['first', 'last', 'added']);
  });

  test(
    'LxComputed recomputes after same-turn collection mutation before activation',
    () async {
      final list = [1, 2].lx;
      final first = LxComputed(() => list[0]);
      expect(first.value, 1);

      list[0] = 99;
      void listener() {}
      first.addListener(listener);
      expect(first.value, 99);

      first.removeListener(listener);
      await first.close();
      await list.close();
    },
  );

  test(
    'disposed LxVar ignores value writes, mutate, updateValue, and restore',
    () async {
      final value = 1.lx;
      void Function(int)? savedRestore;
      final mw = _RecordingMiddleware(
        onSetHook: (next, reactive, change) => (v) {
          savedRestore = (int prev) => change.restore?.call(prev);
          next(v);
        },
      );
      Lx.addMiddleware(mw);
      value.value = 2;
      final stream = value.stream;
      final sub = stream.listen((_) {});
      await value.close();

      value.value = 3;
      value.mutate((_) => fail('mutate should not execute after close'));
      value.updateValue(
          (_) => fail('updateValue should not execute after close'));
      savedRestore?.call(0);

      expect(value.value, 2);
      await sub.cancel();
    },
  );

  test(
    'single-listener re-entrant updates switch to iterative propagation without stack overflow',
    () async {
      final counter = 0.lx;
      counter.addListener(() {
        if (counter.value < 500) {
          counter.value++;
        }
      });

      counter.value = 1;
      expect(counter.value, 500);
      await counter.close();
    },
  );

  test(
    'closing a reactive collects synchronous checkActive errors into LxCleanupException',
    () async {
      final upstream = LxVar<int>(
        0,
        onCancel: () => throw StateError('upstream onCancel failure'),
      );
      final computed = LxComputed(() => upstream.value + 1);
      void listener() {}
      computed.addListener(listener);

      await expectLater(
        computed.close(),
        throwsA(
          isA<LxCleanupException>().having(
            (e) => e.failures.single.error,
            'error',
            isA<StateError>(),
          ),
        ),
      );
      await expectLater(computed.close(), throwsA(isA<LxCleanupException>()));
      await upstream.close();
    },
  );

  test(
    'closing a reactive wraps async binding failure with synchronous checkActive errors',
    () async {
      final controller = StreamController<int>(
        onCancel: () => Future<void>.error(StateError('async cancel error')),
      );
      final value = LxVar<int>(
        0,
        onListen: () {},
      );
      value.bind(controller.stream);
      void listener() {}
      value.addListener(listener);
      await expectLater(
        value.close(),
        throwsA(isA<LxCleanupException>()),
      );
      await controller.close();
    },
  );

  test(
    'replacing a tokenized middleware does not duplicate execution and removeByToken clears sibling tokens',
    () async {
      final mw1 = _RecordingMiddleware();
      final mw2 = _RecordingMiddleware();

      Lx.addMiddleware(mw1, token: 't1');
      Lx.addMiddleware(mw1, token: 't1_alias');
      Lx.addMiddleware(mw2, token: 't2');

      // Replace t1 with already-registered mw2 while mw1 still has t1_alias.
      Lx.addMiddleware(mw2, token: 't1');
      final counter = 0.lx;
      counter.value = 1;
      expect(mw1.setCount, 1);
      expect(mw2.setCount, 1);

      // Replace t1_alias with mw2 when mw1 has no remaining tokens.
      Lx.addMiddleware(mw2, token: 't1_alias');
      counter.value = 2;
      expect(mw1.setCount, 1);
      expect(mw2.setCount, 2);

      // removeByToken clears all tokens bound to mw2 so re-adding works.
      expect(Lx.removeMiddlewareByToken('t1'), isTrue);
      expect(Lx.containsMiddlewareToken('t2'), isFalse);
      expect(Lx.containsMiddlewareToken('t1_alias'), isFalse);

      Lx.addMiddleware(mw2, token: 't2');
      counter.value = 3;
      expect(mw2.setCount, 3);
      await counter.close();
    },
  );

  test(
    're-entrant middleware mutation during onInit iterates safely over snapshot',
    () async {
      late _RecordingMiddleware removable;
      final events = <String>[];
      removable = _RecordingMiddleware(
        onInitHook: (_) {
          events.add('first');
          Lx.removeMiddleware(removable);
        },
      );
      final second = _RecordingMiddleware(
        onInitHook: (_) => events.add('second'),
      );
      Lx.addMiddleware(removable);
      Lx.addMiddleware(second);

      final x = 0.lx;
      expect(events, ['first', 'second']);
      await x.close();
    },
  );

  test(
    'borrowed entry exists throws StateError when underlying collection is closed',
    () async {
      final map = {'a': 1}.lx;
      final entry = map.entry('a');
      expect(entry.exists, isTrue);
      await map.close();
      expect(() => entry.exists, throwsStateError);
    },
  );

  test(
    'replacing one shared middleware token appends the new middleware while preserving the other token',
    () async {
      final mw1 = _RecordingMiddleware();
      final mw2 = _RecordingMiddleware();
      final tokA = Object();
      final tokB = Object();
      Lx.addMiddleware(mw1, token: tokA);
      Lx.addMiddleware(mw1, token: tokB);
      Lx.addMiddleware(mw2, token: tokA);
      expect(Lx.containsMiddleware(mw1), isTrue);
      expect(Lx.containsMiddleware(mw2), isTrue);
      Lx.removeMiddlewareByToken(tokA);
      Lx.removeMiddlewareByToken(tokB);
    },
  );

  test(
    'LxStream onDone close failure is routed to the active zone handler',
    () async {
      final mw = _ThrowingDisposeMiddleware();
      Lx.addMiddleware(mw);
      addTearDown(() => Lx.removeMiddleware(mw));
      final zoneErrors = <Object>[];
      await runZonedGuarded(
        () async {
          final controller = StreamController<int>();
          final stream = LxStream<int>(
            controller.stream,
            completionPolicy: LxStreamCompletionPolicy.close,
          );
          void listener() {}
          stream.addListener(listener);
          await controller.close();
          await Future<void>.delayed(const Duration(milliseconds: 20));
        },
        (error, _) => zoneErrors.add(error),
      );
      expect(zoneErrors, isNotEmpty);
    },
  );
}

final class _ThrowingDisposeMiddleware extends LevitReactiveMiddleware {
  @override
  LevitReactiveOnDispose? get onDispose => (next, reactive) => () {
        next();
        throw StateError('dispose failed');
      };
}
