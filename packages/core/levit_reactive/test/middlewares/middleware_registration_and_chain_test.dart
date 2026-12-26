import 'package:levit_reactive/levit_reactive.dart';
import 'package:levit_reactive/spi.dart';
import 'package:test/test.dart';

import '../helpers.dart';

class BaseMiddleware extends LevitReactiveMiddleware {
  // Uses default implementations
}

class _RecordingMiddleware extends LevitReactiveMiddleware {
  final String id;
  final List<String> calls;

  const _RecordingMiddleware(this.id, this.calls);

  @override
  LevitReactiveOnSet? get onSet => (next, reactive, change) {
        calls.add(id);
        return next;
      };
}

class SetOnlyMiddleware extends LevitReactiveMiddleware {
  int setCallCount = 0;

  @override
  LevitReactiveOnSet? get onSet => (next, reactive, change) {
        return (value) {
          setCallCount++;
          next(value);
        };
      };
}

class InitOnlyMiddleware extends LevitReactiveMiddleware {
  int initCallCount = 0;

  @override
  void Function(LxReactive reactive)? get onInit => (reactive) {
        initCallCount++;
      };
}

class TestTrackingMiddleware extends LevitReactiveMiddleware {
  int beforeCount = 0;
  int afterCount = 0;

  @override
  LevitReactiveOnSet? get onSet => (next, reactive, change) {
        return (value) {
          beforeCount++;
          try {
            next(value);
          } finally {
            afterCount++;
          }
        };
      };

  // Pass-through batch
  @override
  LevitReactiveOnBatch? get onBatch => (next, change) => next;

  void reset() {
    beforeCount = 0;
    afterCount = 0;
  }
}

class TestRejectMiddleware extends LevitReactiveMiddleware {
  @override
  LevitReactiveOnSet? get onSet => (next, reactive, change) => (value) {};
  @override
  LevitReactiveOnBatch? get onBatch =>
      (next, change) => () => throw StateError('Batch rejected');
}

class TestSimpleMiddleware extends LevitReactiveMiddleware {
  final List<LevitReactiveChange> changes = [];
  @override
  LevitReactiveOnSet? get onSet => (next, reactive, change) => (value) {
        next(value);
        changes.add(change);
      };
}

class _TestMiddleware extends LevitReactiveMiddleware {
  @override
  LevitReactiveOnSet? get onSet => (next, r, c) => (v) => next(v);
}

class _ErrorMiddleware extends LevitReactiveMiddleware {
  final void Function(Object e, StackTrace? s, LxReactive? r) onError;
  _ErrorMiddleware(this.onError);
  @override
  void Function(Object e, StackTrace? s, LxReactive? r)? get onReactiveError =>
      onError;
}

class TestHistoryMiddleware extends LevitReactiveMiddleware {
  int disposeCount = 0;
  @override
  LevitReactiveOnDispose? get onDispose => (next, reactive) => () {
        disposeCount++;
        next();
      };
}

class TestObserver extends LevitReactiveMiddleware {
  int initCount = 0;
  @override
  void Function(LxReactive reactive)? get onInit => (reactive) => initCount++;
}

void main() {
  tearDown(Lx.clearMiddlewares);

  group('base middleware', () {
    group('LevitReactiveMiddleware Base', () {
      test('default onSet returns null', () {
        final mw = BaseMiddleware();
        expect(mw.onSet, isNull);
      });

      test('default onBatch returns null', () {
        final mw = BaseMiddleware();
        expect(mw.onBatch, isNull);
      });

      test('default onDispose returns null', () {
        final mw = BaseMiddleware();
        expect(mw.onDispose, isNull);
      });

      test('default onInit returns null', () {
        final mw = BaseMiddleware();
        expect(mw.onInit, isNull);
      });

      test('default onGraphChange returns null', () {
        final mw = BaseMiddleware();
        expect(mw.onGraphChange, isNull);
      });
    });
  });

  group('basic middleware', () {
    group('LevitReactiveMiddleware', () {
      setUp(() {
        Lx.clearMiddlewares();
        Lx.captureStackTrace = false;
      });

      tearDown(() {
        Lx.clearMiddlewares();
      });

      test('middleware receives state changes', () async {
        final changes = <LevitReactiveChange>[];
        Lx.addMiddleware(TestMiddleware(onAfter: changes.add));

        final count = LxInt(0);
        count.value = 1;
        count.value = 2;

        expect(changes, hasLength(2));
        expect(changes[0].oldValue, equals(0));
        expect(changes[0].newValue, equals(1));
        expect(changes[1].oldValue, equals(1));
        expect(changes[1].newValue, equals(2));
      });

      test('LevitReactiveChange toString includes type info', () {
        final change = LevitReactiveChange<int>(
          timestamp: DateTime(2024, 1, 1),
          valueType: int,
          oldValue: 0,
          newValue: 1,
        );

        final str = change.toString();
        expect(str, contains('int'));
        expect(str, contains('0'));
        expect(str, contains('1'));
      });

      test('onBeforeChange can prevent state change', () {
        Lx.addMiddleware(TestMiddleware(allowChange: false));

        final count = LxInt(0);
        count.value = 100;

        expect(count.value, equals(0)); // Change was prevented
      });

      test('captureStackTrace captures stack when enabled', () {
        final changes = <LevitReactiveChange>[];
        Lx.captureStackTrace = true;
        Lx.addMiddleware(TestMiddleware(onAfter: changes.add));

        final count = LxInt(0);
        count.value = 1;

        expect(changes.first.stackTrace, isNotNull);
      });

      test('default onBeforeChange allows changes', () {
        final minimal = MinimalMiddleware();
        Lx.addMiddleware(minimal);

        final count = LxInt(0);
        count.value = 5;

        expect(count.value, equals(5)); // Change was allowed
        expect(minimal.changes, hasLength(1));
      });

      test('LevitReactiveMiddleware default onSet returns null', () {
        final middleware = DefaultMiddleware();
        expect(middleware.onSet, isNull);
      });
    });
  });

  group('registration idempotency', () {
    group('Middleware registration idempotency', () {
      tearDown(() {
        Lx.clearMiddlewares();
      });

      test('adding the same middleware instance twice is idempotent', () {
        final calls = <String>[];
        final middleware = _RecordingMiddleware('single', calls);

        Lx.addMiddleware(middleware);
        Lx.addMiddleware(middleware);

        final state = 0.lx;
        state.value = 1;

        expect(calls, ['single']);
      });

      test('token-based registration replaces previous middleware for token',
          () {
        final calls = <String>[];
        final first = _RecordingMiddleware('first', calls);
        final second = _RecordingMiddleware('second', calls);

        Lx.addMiddleware(first, token: 'history');
        Lx.addMiddleware(second, token: 'history');

        final state = 0.lx;
        state.value = 1;

        expect(calls, ['second']);
        expect(Lx.containsMiddleware(first), isFalse);
        expect(Lx.containsMiddleware(second), isTrue);
        expect(Lx.containsMiddlewareToken('history'), isTrue);
        expect(Lx.removeMiddlewareByToken('history'), isTrue);
        expect(Lx.containsMiddlewareToken('history'), isFalse);
      });

      test(
        'token can be attached to an existing middleware without duplicates',
        () {
          final calls = <String>[];
          final middleware = _RecordingMiddleware('same', calls);

          Lx.addMiddleware(middleware);
          Lx.addMiddleware(middleware, token: 'shared');
          Lx.addMiddleware(middleware, token: 'shared');

          final state = 0.lx;
          state.value = 1;

          expect(calls, ['same']);
        },
      );

      test('re-adding the same tokenized middleware is a no-op', () {
        final calls = <String>[];
        final middleware = _RecordingMiddleware('same-token', calls);

        expect(
          identical(
            LevitReactiveMiddleware.add(middleware, token: 'history'),
            middleware,
          ),
          isTrue,
        );
        expect(
          identical(
            LevitReactiveMiddleware.add(middleware, token: 'history'),
            middleware,
          ),
          isTrue,
        );

        final state = 0.lx;
        state.value = 1;

        expect(calls, ['same-token']);
        expect(Lx.containsMiddleware(middleware), isTrue);
        expect(Lx.containsMiddlewareToken('history'), isTrue);
      });
    });
  });

  group('granular check', () {
    group('Granular Middleware Checks', () {
      setUp(() {
        Lx.clearMiddlewares();
      });

      tearDown(() {
        Lx.clearMiddlewares();
      });

      test('init hook stays inactive when only SetOnlyMiddleware is added', () {
        expect(LxSpi.hasInitMiddlewares, isFalse);

        final mw = SetOnlyMiddleware();
        Lx.addMiddleware(mw);

        expect(LxSpi.hasInitMiddlewares, isFalse);
        final value = 0.lx;
        value.value = 1;
        expect(mw.setCallCount, 1);
      });

      test('init hook activates only when InitOnlyMiddleware is added', () {
        expect(LxSpi.hasInitMiddlewares, isFalse);
        expect(LxSpi.hasListenerMiddlewares, isFalse);

        final mw = InitOnlyMiddleware();
        Lx.addMiddleware(mw);

        expect(LxSpi.hasInitMiddlewares, isTrue);
        expect(LxSpi.hasListenerMiddlewares, isFalse);
        final _ = 0.lx;
        expect(mw.initCallCount, 1);
      });
    });
  });

  group('middleware bypass', () {
    group('Middleware Bypass', () {
      late TestTrackingMiddleware tracker;

      setUp(() {
        tracker = TestTrackingMiddleware();
        Lx.clearMiddlewares();
        Lx.addMiddleware(tracker);
      });

      tearDown(() {
        Lx.clearMiddlewares();
      });

      test('runWithoutMiddleware prevents middleware execution', () {
        final count = 0.lx;

        // Normal update
        count.value = 1;
        expect(tracker.beforeCount, equals(1));
        expect(tracker.afterCount, equals(1));
        expect(count.value, equals(1));

        // Bypassed update
        Lx.runWithoutMiddleware(() {
          count.value = 2;
        });

        expect(
          tracker.beforeCount,
          equals(1),
          reason: 'Should not increment beforeCount',
        );
        expect(
          tracker.afterCount,
          equals(1),
          reason: 'Should not increment afterCount',
        );
        expect(count.value, equals(2), reason: 'Value should still update');
      });

      test('bypassed update correctly notifies listeners', () {
        final count = 0.lx;
        int listenerCount = 0;
        count.addListener(() => listenerCount++);

        Lx.runWithoutMiddleware(() {
          count.value = 5;
        });

        expect(count.value, equals(5));
        expect(listenerCount, equals(1));
      });
    });
  });

  group('middleware cancellation', () {
    test('Middleware cancellation prevents updates', () {
      Lx.addMiddleware(TestRejectMiddleware());

      final count = 0.lx;
      count.value = 1;
      expect(count.value, equals(0));

      final name = 'a'.lxNullable;
      name.value = 'b';
      expect(name.value, equals('a'));

      expect(() => Lx.batch(() {}), throwsStateError);
      expect(() => Lx.batchAsync(() async {}), throwsStateError);
    });
  });

  group('middleware chain', () {
    test('value assignment traverses multiple forwarding middleware', () {
      final m1 = _TestMiddleware();
      final m2 = _TestMiddleware();
      LevitReactiveMiddleware.add(m1);
      LevitReactiveMiddleware.add(m2);

      final reactive = 0.lx;
      reactive.value = 1;

      LevitReactiveMiddleware.remove(m1);
      LevitReactiveMiddleware.remove(m2);
    });
  });

  group('middleware defaults', () {
    test('LevitReactiveMiddleware default implementations', () {
      final simpleMiddleware = TestSimpleMiddleware();
      Lx.addMiddleware(simpleMiddleware);

      final count = 0.lx;
      count.value = 1;
      expect(count.value, equals(1));
      expect(simpleMiddleware.changes, hasLength(1));

      Lx.batch(() {
        count.value = 2;
      });
      expect(count.value, equals(2));
    });
  });

  group('middleware error hook', () {
    test('LevitReactiveMiddleware error hook', () {
      String? caught;
      final mw = _ErrorMiddleware((e, s, r) => caught = e.toString());
      Lx.addMiddleware(mw);
      final v1 = LxVar(1);
      v1.addListener(() {
        throw 'listener_error';
      });
      v1.value = 2;
      expect(caught, 'listener_error');
      Lx.removeMiddleware(mw);
    });
  });

  group('middleware flags', () {
    test('mutation interceptor observes sets only while registered', () {
      Lx.clearMiddlewares();
      final mw = TestSimpleMiddleware();
      final value = 0.lx;
      value.value = 1;
      expect(mw.changes, isEmpty);

      Lx.addMiddleware(mw);
      value.value = 2;
      expect(mw.changes, hasLength(1));

      Lx.removeMiddleware(mw);
      value.value = 3;
      expect(mw.changes, hasLength(1));
    });
  });

  group('lifecycle middleware hooks', () {
    group('Lifecycle Hooks', () {
      late TestHistoryMiddleware mw;
      late TestObserver obs;

      setUp(() {
        mw = TestHistoryMiddleware();
        obs = TestObserver();
        Lx.addMiddleware(mw);
        Lx.addMiddleware(obs);
      });
      tearDown(() {
        Lx.clearMiddlewares();
      });

      test('onInit/onDispose for Lx', () {
        final rx = 0.lx;
        expect(obs.initCount, 1);
        rx.dispose();
        expect(mw.disposeCount, 1);
      });

      test('onInit/onDispose for LxComputed', () {
        final rx = LxComputed(() => 1);
        expect(obs.initCount, 1);
        rx.dispose();
        expect(mw.disposeCount, 1);
      });

      test('onInit/onDispose for LxStream', () {
        final rx = LxStream.idle();
        expect(obs.initCount, 1);
        rx.dispose();
        expect(mw.disposeCount, 1);
      });

      test('onInit/onDispose for LxFuture', () {
        final rx = LxFuture.idle();
        expect(obs.initCount, 1);
        rx.dispose();
        expect(mw.disposeCount, 1);
      });
    });
  });
}
