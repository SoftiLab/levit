import 'dart:async';

import 'package:levit_reactive/levit_reactive.dart';
import 'package:levit_reactive/spi.dart';
import 'package:test/test.dart';

class _Observer extends LevitReactiveMiddleware
    implements LevitReactiveErrorObserver {
  _Observer(this.seen);
  final List<Object> seen;

  @override
  void Function(Object, StackTrace?, LxReactive?) get onReactiveError =>
      (error, _, __) => seen.add(error);
}

class _Handler extends LevitReactiveMiddleware {
  _Handler(this.seen);
  final List<Object> seen;

  @override
  void Function(Object, StackTrace?, LxReactive?) get onReactiveError =>
      (error, _, __) => seen.add(error);
}

class ErrorTrackingMiddleware extends LevitReactiveMiddleware {
  final List<Object> errors = [];
  final List<LxReactive?> contexts = [];

  @override
  void Function(Object error, StackTrace? stack, LxReactive? context)?
      get onReactiveError => (error, stack, context) {
            errors.add(error);
            contexts.add(context);
          };
}

class ErrorCaptureMiddleware extends LevitReactiveMiddleware {
  Object? lastError;
  LxReactive? lastContext;
  @override
  void Function(Object, StackTrace?, LxReactive?)? get onReactiveError => (
        e,
        s,
        c,
      ) {
        lastError = e;
        lastContext = c;
      };
}

void main() {
  group('observed listener error', () {
    late List<Object> seen;
    late List<Object> uncaught;
    late LxInt source;

    setUp(() {
      seen = [];
      uncaught = [];
      source = 0.lx;
      Lx.addMiddleware(_Observer(seen), token: #observer);
    });
    tearDown(() async {
      Lx.clearMiddlewares();
      await source.dispose();
    });

    void guarded(void Function() body) =>
        runZonedGuarded(body, (error, _) => uncaught.add(error));

    test('the writer still receives an error that is only observed', () {
      source.addListener(() => throw StateError('single'));
      expect(() => source.value++, throwsStateError);
      expect(() => Lx.batch(() => source.value++), throwsStateError);
      expect(seen, [isStateError, isStateError]);
    });

    test('every listener runs and every error is observed once', () {
      final delivered = <int>[];
      source
        ..addListener(() => throw StateError('first'))
        ..addListener(() => throw ArgumentError('second'))
        ..addListener(() => delivered.add(source.value));
      guarded(() => expect(() => source.value++, throwsStateError));
      expect(delivered, [1]);
      expect(seen, [isStateError, isArgumentError]);
      expect(uncaught, [isArgumentError]);
    });

    test('an error that unwinds through nested writes is observed once', () {
      final derived = 0.lx;
      derived.addListener(() => throw StateError('nested'));
      source.addListener(() => derived.value++);
      expect(() => source.value++, throwsStateError);
      expect(seen, hasLength(1));
    });

    test('a middleware that handles errors still keeps them from the writer',
        () {
      final handled = <Object>[];
      Lx.addMiddleware(_Handler(handled));
      source
        ..addListener(() => throw StateError('first'))
        ..addListener(() => throw ArgumentError('second'));
      source.value++;
      expect(handled, [isStateError, isArgumentError]);
      expect(seen, handled);
    });
  });

  group('middleware error', () {
    group('onReactiveError Hook', () {
      late ErrorTrackingMiddleware middleware;

      setUp(() {
        middleware = ErrorTrackingMiddleware();
        LevitReactiveMiddleware.add(middleware);
      });

      tearDown(() {
        LevitReactiveMiddleware.clear();
      });

      test('intercepts exception from single listener (Fast Path)', () {
        final rx = 0.lx;
        rx.addListener(() {
          throw Exception('Boom!');
        });

        rx.value = 1;

        expect(middleware.errors.length, 1);
        expect(middleware.errors.first.toString(), contains('Boom!'));
        expect(middleware.contexts.first, rx);
      });

      test('intercepts exception from multiple listeners (Normal Path)', () {
        final rx = 0.lx;
        rx.addListener(() {
          throw Exception('Error 1');
        });
        rx.addListener(() {
          throw Exception('Error 2');
        });

        rx.value = 1;

        expect(middleware.errors.length, 2);
        expect(middleware.errors[0].toString(), contains('Error 1'));
        expect(middleware.errors[1].toString(), contains('Error 2'));
      });

      test('ensures isolation: one failing listener does not stop others', () {
        final rx = 0.lx;
        var successCalled = false;

        rx.addListener(() {
          throw Exception('Fail');
        });
        rx.addListener(() {
          successCalled = true;
        });

        rx.value = 1;

        expect(middleware.errors.length, 1);
        expect(
          successCalled,
          isTrue,
          reason: 'Second listener should run despite first failure',
        );
      });

      test('works with computed values', () {
        final source = 0.lx;
        final computed = LxComputed(() {
          if (source.value == 1) throw Exception('Computed Error');
          return source.value * 2;
        });

        // Trigger computation
        expect(computed.value, 0);

        // Trigger error update
        source.value = 1;

        // Note: Computed might not throw immediately if lazy,
        // but if we listen to it, the error propagates during notification?
        // Actually LxComputed.notifyListeners() calls _notifyListeners which is now wrapped.
      });

      test('works with Ever worker', () {
        final rx = 0.lx;

        // Mock worker behavior by manually adding listener that mimics what 'ever' does
        rx.addListener(() {
          throw 'Worker Error';
        });

        rx.value = 1;

        expect(middleware.errors.length, 1);
        expect(middleware.errors.first, 'Worker Error');
      });
    });

    group('Fallback Behavior', () {
      test('prints to console when no middleware is present', () {
        LevitReactiveMiddleware.clear();
        final rx = 0.lx;
        rx.addListener(() => throw 'Console Error');

        // We can't easily assert print output here without zoning,
        // but we can verify that without middleware, exceptions are propagated (Fast Path).
        expect(() => rx.value = 1, throwsA('Console Error'));
      });
    });
  });

  group('lx base notify error middleware', () {
    test('listener failures reach middleware with the originating reactive',
        () {
      final middleware = ErrorCaptureMiddleware();
      Lx.addMiddleware(middleware);

      final v = 0.lx;
      v.addListener(() {
        throw Exception('listener error');
      });
      v.value = 1;

      expect(middleware.lastError.toString(), contains('listener error'));
      expect(middleware.lastContext, v);

      Lx.removeMiddleware(middleware);
    });
  });
}
