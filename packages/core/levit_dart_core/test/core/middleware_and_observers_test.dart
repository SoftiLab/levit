import 'package:levit_dart_core/levit_dart_core.dart';
import 'package:test/test.dart';

class _ScopeRecordingMiddleware extends LevitScopeMiddleware {
  final String id;
  final List<String> calls;

  const _ScopeRecordingMiddleware(this.id, this.calls);

  @override
  void onDependencyRegister(
    int scopeId,
    String scopeName,
    String key,
    LevitDependency info, {
    required String source,
    int? parentScopeId,
  }) {
    calls.add(id);
  }
}

class _ReactiveRecordingMiddleware implements LevitReactiveMiddleware {
  final String id;
  final List<String> calls;

  _ReactiveRecordingMiddleware(this.id, this.calls);

  @override
  LevitReactiveOnSet? get onSet => (next, reactive, change) {
        calls.add(id);
        return next;
      };

  @override
  LevitReactiveOnBatch? get onBatch => null;

  @override
  LevitReactiveOnDispose? get onDispose => null;

  @override
  void Function(LxReactive)? get onInit => null;

  @override
  void Function(LxReactive, List<LxReactive>)? get onGraphChange => null;

  @override
  void Function(LxReactive, LxListenerContext?)? get startedListening => null;

  @override
  void Function(LxReactive, LxListenerContext?)? get stoppedListening => null;

  @override
  void Function(Object, StackTrace?, LxReactive?)? get onReactiveError => null;
}

class TestObserver extends LevitScopeMiddleware {
  int registerCount = 0;

  @override
  void onDependencyRegister(
    int scopeId,
    String scopeName,
    String key,
    dynamic info, {
    required String source,
    int? parentScopeId,
  }) {
    registerCount++;
  }

  @override
  void onDependencyDelete(
    int scopeId,
    String scopeName,
    String key,
    dynamic info, {
    required String source,
    int? parentScopeId,
  }) {}
}

class Service {}

class _TestMiddleware implements LevitReactiveMiddleware {
  final LevitReactiveOnSet? onSetCallback;

  _TestMiddleware({this.onSetCallback});

  @override
  LevitReactiveOnSet? get onSet => onSetCallback;

  @override
  LevitReactiveOnBatch? get onBatch => null;

  @override
  LevitReactiveOnDispose? get onDispose => null;

  @override
  void Function(LxReactive)? get onInit => null;

  @override
  void Function(LxReactive, List<LxReactive>)? get onGraphChange => null;
  @override
  void Function(LxReactive, LxListenerContext?)? get startedListening => null;
  @override
  void Function(LxReactive, LxListenerContext?)? get stoppedListening => null;

  @override
  void Function(Object, StackTrace?, LxReactive?)? get onReactiveError => null;
}

void main() {
  group('middleware entry points contract', () {
    group('Levit middleware entry-point contracts', () {
      tearDown(() async {
        Levit.removeDependencyMiddlewareByToken('dep_token');
        Levit.removeStateMiddlewareByToken('state_token');
        Lx.clearMiddlewares();
        await Levit.reset(force: true);
      });

      test('addDependencyMiddleware is idempotent by instance identity', () {
        final calls = <String>[];
        final middleware = _ScopeRecordingMiddleware('single', calls);

        Levit.addDependencyMiddleware(middleware);
        Levit.addDependencyMiddleware(middleware);

        Levit.put(() => 1);

        expect(calls, ['single']);
        Levit.removeDependencyMiddleware(middleware);
      });

      test('addDependencyMiddleware token replacement is deterministic', () {
        final calls = <String>[];
        final first = _ScopeRecordingMiddleware('first', calls);
        final second = _ScopeRecordingMiddleware('second', calls);

        Levit.addDependencyMiddleware(first, token: 'dep_token');
        Levit.addDependencyMiddleware(second, token: 'dep_token');

        Levit.put(() => 1);

        expect(calls, ['second']);
        expect(Levit.removeDependencyMiddlewareByToken('dep_token'), isTrue);
        expect(Levit.removeDependencyMiddlewareByToken('dep_token'), isFalse);
      });

      test('addStateMiddleware is idempotent by instance identity', () {
        final calls = <String>[];
        final middleware = _ReactiveRecordingMiddleware('single', calls);

        Levit.addStateMiddleware(middleware);
        Levit.addStateMiddleware(middleware);

        final value = 0.lx;
        value.value = 1;

        expect(calls, ['single']);
        Levit.removeStateMiddleware(middleware);
      });

      test('addStateMiddleware token replacement is deterministic', () {
        final calls = <String>[];
        final first = _ReactiveRecordingMiddleware('first', calls);
        final second = _ReactiveRecordingMiddleware('second', calls);

        Levit.addStateMiddleware(first, token: 'state_token');
        Levit.addStateMiddleware(second, token: 'state_token');

        final value = 0.lx;
        value.value = 1;

        expect(calls, ['second']);
        expect(Levit.removeStateMiddlewareByToken('state_token'), isTrue);
        expect(Levit.removeStateMiddlewareByToken('state_token'), isFalse);
      });
    });
  });

  group('observer registration', () {
    group('Levit Observer Registration', () {
      setUp(() async {
        await Levit.reset(force: true);
      });

      test('addDependencyMiddleware registers middleware', () {
        final observer = TestObserver();
        Levit.addDependencyMiddleware(observer);

        Levit.put(() => Service());
        expect(observer.registerCount, 1);
      });

      test('removeDependencyMiddleware un-registers middleware', () {
        final observer = TestObserver();
        Levit.addDependencyMiddleware(observer);
        Levit.removeDependencyMiddleware(observer);

        Levit.put(() => Service());
        expect(observer.registerCount, 0);
      });
    });
  });

  group('state middleware', () {
    group('State middleware registration and removal', () {
      tearDown(() {
        Lx.clearMiddlewares();
      });

      test('addStateMiddleware registers middleware with Lx', () {
        final middleware = _TestMiddleware();

        Levit.addStateMiddleware(middleware);

        expect(Lx.containsMiddleware(middleware), isTrue);
      });

      test('removeStateMiddleware un-registers middleware from Lx', () {
        final middleware = _TestMiddleware();

        Levit.addStateMiddleware(middleware);
        expect(Lx.containsMiddleware(middleware), isTrue);

        Levit.removeStateMiddleware(middleware);
        expect(Lx.containsMiddleware(middleware), isFalse);
      });

      test('state middleware receives state changes', () {
        var setCalled = false;
        final middleware = _TestMiddleware(
          onSetCallback: (next, reactive, change) {
            setCalled = true;
            return next;
          },
        );

        Levit.addStateMiddleware(middleware);

        final counter = 0.lx;
        counter.value = 1;

        expect(setCalled, isTrue);

        Levit.removeStateMiddleware(middleware);
      });

      test('token-based state middleware registration is unique per token', () {
        final calls = <String>[];
        final first = _TestMiddleware(
          onSetCallback: (next, reactive, change) {
            calls.add('first');
            return next;
          },
        );
        final second = _TestMiddleware(
          onSetCallback: (next, reactive, change) {
            calls.add('second');
            return next;
          },
        );

        Levit.addStateMiddleware(first, token: 'state_mw');
        Levit.addStateMiddleware(second, token: 'state_mw');

        final counter = 0.lx;
        counter.value = 1;

        expect(calls, ['second']);
        expect(Lx.containsMiddleware(first), isFalse);
        expect(Lx.containsMiddleware(second), isTrue);
        expect(Levit.removeStateMiddlewareByToken('state_mw'), isTrue);
      });
    });
  });
}
