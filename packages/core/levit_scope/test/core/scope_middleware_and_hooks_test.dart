import 'package:levit_scope/levit_scope.dart';
import 'package:levit_scope/spi.dart';
import 'package:test/test.dart';

class _TestCreateObserver extends LevitScopeMiddleware {
  final S Function() Function<S>(
    S Function() builder,
    LevitScope scope,
    String key,
    LevitDependency info,
  ) hook;

  const _TestCreateObserver(this.hook);

  @override
  S Function() onDependencyCreate<S>(
    S Function() builder,
    LevitScope scope,
    String key,
    LevitDependency info,
  ) {
    return hook<S>(builder, scope, key, info);
  }
}

class _OutcomeObserver extends LevitScopeMiddleware
    implements LevitDependencyInitObserver {
  final outcomes = <(LevitScopeDisposable?, int)>[];

  @override
  void onDependencyInitResult(LevitScope scope, String key,
      LevitDependency info, LevitScopeDisposable? initialized,
      {required int ownedFactoryInstances}) {
    outcomes.add((initialized, ownedFactoryInstances));
    throw StateError('inspection failed');
  }
}

class _Service extends LevitScopeDisposable {
  Object? failure;
  @override
  void didAttachToScope(LevitScope scope, {String? key}) {
    if (failure != null) throw failure!;
  }
}

class _TestInitObserver extends LevitScopeMiddleware {
  final void Function() Function<S>(
    void Function() onInit,
    S instance,
    LevitScope scope,
    String key,
    LevitDependency info,
  ) hook;

  const _TestInitObserver(this.hook);

  @override
  void Function() onDependencyInit<S>(
    void Function() onInit,
    S instance,
    LevitScope scope,
    String key,
    LevitDependency info,
  ) {
    return hook<S>(onInit, instance, scope, key, info);
  }
}

class MyService implements LevitScopeDisposable {
  @override
  void onInit() {}

  @override
  void onClose() {}

  @override
  void didAttachToScope(LevitScope scope, {String? key}) {}
}

class LifecycleService implements LevitScopeDisposable {
  bool inited = false;
  bool closed = false;
  LevitScope? attachedScope;

  @override
  void onInit() {
    inited = true;
  }

  @override
  void didAttachToScope(LevitScope scope, {String? key}) {
    attachedScope = scope;
  }

  @override
  void onClose() {
    closed = true;
  }
}

class AsyncLifecycleService extends LifecycleService {}

class OrderedLifecycleService implements LevitScopeDisposable {
  final List<String> events = [];

  @override
  void onInit() {
    events.add('init');
  }

  @override
  void didAttachToScope(LevitScope scope, {String? key}) {
    events.add('attach');
  }

  @override
  void onClose() {}
}

class TestService extends LevitScopeDisposable {}

class TestMiddleware extends LevitScopeMiddleware {
  Function? onCreateCallback;
  Function? onDependencyInitCallback;

  @override
  S Function() onDependencyCreate<S>(
    S Function() builder,
    LevitScope scope,
    String key,
    LevitDependency info,
  ) {
    if (onCreateCallback != null) {
      return onCreateCallback!(builder, scope, key, info);
    }
    return builder;
  }

  @override
  void Function() onDependencyInit<S>(
    void Function() onInit,
    S instance,
    LevitScope scope,
    String key,
    LevitDependency info,
  ) {
    if (onDependencyInitCallback != null) {
      return onDependencyInitCallback!(onInit, instance, scope, key, info);
    }
    return onInit;
  }
}

class _TrackedService implements LevitScopeDisposable {
  bool initialized = false;
  bool disposed = false;

  @override
  void didAttachToScope(LevitScope scope, {String? key}) {}

  @override
  void onInit() => initialized = true;

  @override
  void onClose() => disposed = true;
}

class _FailingScopeMiddleware extends LevitScopeMiddleware {
  bool failRegister = false;
  bool failResolve = false;
  bool failReplaceDelete = false;

  @override
  void onDependencyRegister(
    int scopeId,
    String scopeName,
    String key,
    LevitDependency info, {
    required String source,
    int? parentScopeId,
  }) {
    if (failRegister) throw StateError('register-middleware-failed');
  }

  @override
  void onDependencyResolve(
    int scopeId,
    String scopeName,
    String key,
    LevitDependency info, {
    required String source,
    int? parentScopeId,
  }) {
    if (failResolve) throw StateError('resolve-middleware-failed');
  }

  @override
  void onDependencyDelete(
    int scopeId,
    String scopeName,
    String key,
    LevitDependency info, {
    required String source,
    int? parentScopeId,
  }) {
    if (failReplaceDelete && source == 'replace') {
      throw StateError('replace-delete-middleware-failed');
    }
  }
}

class _NoopMiddleware extends LevitScopeMiddleware {}

class _RegisterOrderMiddleware extends LevitScopeMiddleware {
  final String id;
  final List<String> calls;

  const _RegisterOrderMiddleware(this.id, this.calls);

  @override
  void onDependencyRegister(
    int scopeId,
    String scopeName,
    String key,
    LevitDependency info, {
    required String source,
    int? parentScopeId,
  }) {
    calls.add('$id:$scopeName:$source');
  }
}

class _ScopeRecordingMiddleware extends LevitScopeMiddleware {
  final String id;
  final List<String> calls;

  const _ScopeRecordingMiddleware(this.id, this.calls);

  @override
  void onScopeCreate(int scopeId, String scopeName, int? parentScopeId) {
    calls.add(id);
  }
}

class MockDIMiddleware extends LevitScopeMiddleware {
  bool registerCalled = false;
  bool resolveCalled = false;
  @override
  void onDependencyRegister(
    int id,
    String n,
    String k,
    LevitDependency i, {
    required String source,
    int? parentScopeId,
  }) =>
      registerCalled = true;
  @override
  void onDependencyResolve(
    int id,
    String n,
    String k,
    LevitDependency i, {
    required String source,
    int? parentScopeId,
  }) =>
      resolveCalled = true;
}

class TestScopeMiddleware extends LevitScopeMiddleware {
  final void Function()? onDispose;
  TestScopeMiddleware({this.onDispose});
  @override
  void onScopeDispose(int scopeId, String scopeName) {
    onDispose?.call();
    super.onScopeDispose(scopeId, scopeName);
  }
}

void main() {
  group('hooks', () {
    group('Levit Hooks', () {
      late LevitScope levit;

      setUp(() {
        levit = LevitScope.root();
      });

      test('LevitScopeMiddleware.onCreate works', () {
        bool hookCalled = false;

        S Function() myHook<S>(
          S Function() builder,
          LevitScope scope,
          String key,
          LevitDependency info,
        ) {
          return () {
            hookCalled = true;
            return builder();
          };
        }

        final observer = _TestCreateObserver(myHook);

        LevitScope.addMiddleware(observer);
        levit.putFactory(() => 'test');
        levit.find<String>();

        expect(hookCalled, isTrue);
        LevitScope.removeMiddleware(observer);
      });

      test('Multiple observers run in order', () {
        final order = <String>[];

        // Observer 1
        S Function() hook1<S>(
          S Function() builder,
          LevitScope scope,
          String key,
          LevitDependency info,
        ) {
          return () {
            order.add('Hook1 Start');
            final result = builder();
            order.add('Hook1 End');
            return result;
          };
        }

        final obs1 = _TestCreateObserver(hook1);

        // Observer 2
        S Function() hook2<S>(
          S Function() builder,
          LevitScope scope,
          String key,
          LevitDependency info,
        ) {
          return () {
            order.add('Hook2 Start');
            final result = builder();
            order.add('Hook2 End');
            return result;
          };
        }

        final obs2 = _TestCreateObserver(hook2);

        LevitScope.addMiddleware(obs1);
        LevitScope.addMiddleware(obs2);

        levit.putFactory(() => 'test');
        levit.find<String>();

        // Since obs2 is added AFTER obs1...
        // Original Builder
        // Wrapped 1 = Hook1(Original)
        // Wrapped 2 = Hook2(Wrapped 1)
        expect(order, ['Hook2 Start', 'Hook1 Start', 'Hook1 End', 'Hook2 End']);

        LevitScope.removeMiddleware(obs1);
        LevitScope.removeMiddleware(obs2);
      });

      test('removeMiddleware works', () {
        bool hookCalled = false;

        S Function() myHook<S>(
          S Function() builder,
          LevitScope scope,
          String key,
          LevitDependency info,
        ) {
          return () {
            hookCalled = true;
            return builder();
          };
        }

        final observer = _TestCreateObserver(myHook);

        LevitScope.addMiddleware(observer);
        LevitScope.removeMiddleware(observer);

        levit.putFactory(() => 'test');
        levit.find<String>();

        expect(hookCalled, isFalse);
      });
    });
  });

  group('init hook', () {
    group('Levit Init Hooks', () {
      test(
          'outcome observers cannot change lookup results or mask a rejected attachment',
          () async {
        final scope = LevitScope.root();
        addTearDown(scope.dispose);
        final observer = _OutcomeObserver();
        LevitScope.addMiddleware(observer);
        addTearDown(() => LevitScope.removeMiddleware(observer));
        final service = _Service();
        scope.putFactory(() => service);
        expect(scope.find<_Service>(), same(service));
        service.failure = ArgumentError('attachment failed');
        expect(() => scope.find<_Service>(), throwsA(same(service.failure)));
        expect(observer.outcomes, [(service, 1), (null, 1)]);
        await scope.delete<_Service>();
        scope.lazyPutAsync(() async => service);
        await expectLater(
            scope.findAsync<_Service>(), throwsA(same(service.failure)));
        expect(observer.outcomes.last, (null, 0));
      });

      test('LevitScopeMiddleware.onDependencyInit works', () async {
        var hookCalled = 0;

        void Function() myHook<S>(
          void Function() onInit,
          S instance,
          LevitScope scope,
          String key,
          LevitDependency info,
        ) {
          return () {
            hookCalled++;
            onInit();
          };
        }

        final levit = LevitScope.root();

        final observer = _TestInitObserver(myHook);

        LevitScope.addMiddleware(observer);

        levit.put(() => MyService());
        expect(hookCalled, equals(1));

        LevitScope.removeMiddleware(observer);
        await levit.delete<MyService>();

        levit.put(() => MyService());
        expect(
          hookCalled,
          equals(1),
        ); // Still 1 because we test removal logic is correct?
        // Wait, passing 1 means it was NOT called the second time (1+0=1)
        // If hook was called it would be 2.
      });
    });
  });

  group('lifecycle hook', () {
    late LevitScope levit;

    setUp(() => levit = LevitScope.root());
    tearDown(() => levit.reset(force: true));

    group('LevitScopeDisposable.didAttachToScope', () {
      test('calls onInit before didAttachToScope', () {
        final scope = levit.createScope('test');
        final service = OrderedLifecycleService();

        scope.put(() => service);

        expect(service.events, equals(['init', 'attach']));
      });

      test('called on synchronous put', () {
        final scope = levit.createScope('test');
        final service = LifecycleService();

        scope.put(() => service);

        expect(service.inited, isTrue);
        expect(service.attachedScope, equals(scope));
      });

      test('called on lazyPut instantiation', () {
        final scope = levit.createScope('test');
        scope.lazyPut(() => LifecycleService());

        final service = scope.find<LifecycleService>();

        expect(service.inited, isTrue);
        expect(service.attachedScope, equals(scope));
      });

      test('called on putFactory instantiation', () {
        final scope = levit.createScope('test');
        scope.putFactory(() => LifecycleService());

        final service = scope.find<LifecycleService>();

        expect(service.inited, isTrue);
        expect(service.attachedScope, equals(scope));
      });

      test('called on put (simulated async)', () async {
        final scope = levit.createScope('test');
        final instance = await Future.value(AsyncLifecycleService());
        scope.put(() => instance);

        final service = await scope.findAsync<AsyncLifecycleService>();

        expect(service.inited, isTrue);
        expect(service.attachedScope, equals(scope));
      });

      test('called on lazyPutAsync instantiation', () async {
        final scope = levit.createScope('test');
        scope.lazyPutAsync(() async => AsyncLifecycleService());

        final service = await scope.findAsync<AsyncLifecycleService>();

        expect(service.inited, isTrue);
        expect(service.attachedScope, equals(scope));
      });

      test('called on putFactoryAsync instantiation', () async {
        final scope = levit.createScope('test');
        scope.putFactoryAsync(() async => AsyncLifecycleService());

        final service = await scope.findAsync<AsyncLifecycleService>();

        expect(service.inited, isTrue);
        expect(service.attachedScope, equals(scope));
      });

      test('called on _findLocal lazy instantiation (sync)', () {
        // White-box test for _findLocal logic
        final scope = levit.createScope('test');
        scope.lazyPut(() => LifecycleService());

        // Accessing via internal logic implies typical use
        final service = scope.find<LifecycleService>();
        expect(service.attachedScope, equals(scope));
      });
    });
  });

  group('middleware chain', () {
    group('LevitScopeMiddlewareChain', () {
      test('cannot be instantiated (private constructor)', () {
        // The class has a private constructor, so we can't instantiate it
        // We verify this by ensuring the static methods work correctly

        final scope = LevitScope.root();
        final middleware = TestMiddleware();
        LevitScope.addMiddleware(middleware);

        var createCalled = false;
        var initCalled = false;

        middleware.onCreateCallback = (builder, scope, key, info) {
          createCalled = true;
          return builder;
        };

        middleware.onDependencyInitCallback = (
          onInit,
          instance,
          scope,
          key,
          info,
        ) {
          initCalled = true;
          return onInit;
        };

        // Trigger middleware chain
        scope.put(() => TestService());

        expect(createCalled, true);
        expect(initCalled, true);

        LevitScope.removeMiddleware(middleware);
      });

      test('multiple middleware layers trigger chain construction', () {
        final scope = LevitScope.root();
        final middleware1 = TestMiddleware();
        final middleware2 = TestMiddleware();
        final middleware3 = TestMiddleware();

        var callOrder = <String>[];

        middleware1.onCreateCallback = (builder, scope, key, info) {
          callOrder.add('middleware1');
          return builder;
        };

        middleware2.onCreateCallback = (builder, scope, key, info) {
          callOrder.add('middleware2');
          return builder;
        };

        middleware3.onCreateCallback = (builder, scope, key, info) {
          callOrder.add('middleware3');
          return builder;
        };

        LevitScope.addMiddleware(middleware1);
        LevitScope.addMiddleware(middleware2);
        LevitScope.addMiddleware(middleware3);

        scope.put(() => TestService());

        // All middleware should be called (chain was constructed)
        expect(callOrder.length, 3);
        expect(callOrder.contains('middleware1'), true);
        expect(callOrder.contains('middleware2'), true);
        expect(callOrder.contains('middleware3'), true);

        LevitScope.removeMiddleware(middleware1);
        LevitScope.removeMiddleware(middleware2);
        LevitScope.removeMiddleware(middleware3);
      });
    });
  });

  group('middleware exception isolation', () {
    late _FailingScopeMiddleware middleware;

    setUp(() {
      middleware = _FailingScopeMiddleware();
      LevitScope.addMiddleware(middleware);
    });

    tearDown(() {
      LevitScope.removeMiddleware(middleware);
    });

    test(
        'throwing onDependencyRegister rolls back put instead of caching uninitialized instance',
        () async {
      final scope = LevitScope.root();
      late _TrackedService created;
      middleware.failRegister = true;

      expect(
        () => scope.put(() {
          created = _TrackedService();
          return created;
        }),
        throwsStateError,
      );

      middleware.failRegister = false;
      expect(scope.isRegistered<_TrackedService>(), isFalse);
      expect(scope.findOrNull<_TrackedService>(), isNull);
      expect(created.initialized, isFalse);

      await scope.dispose();
    });

    for (final lookup in ['find', 'findAsync', 'async factory']) {
      test(
          'a failed $lookup observer releases only newly admitted factory results',
          () async {
        final scope = LevitScope.root();
        addTearDown(scope.dispose);
        var result = _TrackedService();
        if (lookup == 'async factory') {
          scope.putFactoryAsync(() async => result);
        } else {
          scope.putFactory(() => result);
        }
        Future<_TrackedService> resolve() async => lookup == 'find'
            ? scope.find<_TrackedService>()
            : await scope.findAsync<_TrackedService>();
        final original = await resolve();
        middleware.failResolve = true;
        await expectLater(resolve(), throwsStateError);
        await scope.waitForInitialization();
        expect(original.disposed, isFalse);
        result = _TrackedService();
        await expectLater(resolve(), throwsStateError);
        await scope.waitForInitialization();
        expect(result.disposed, isTrue);
        expect(await scope.releaseFactoryInstance(original), isTrue);
        expect(original.disposed, isTrue);
      });
    }

    test(
        'throwing onDependencyResolve rolls back newly created factory instance',
        () async {
      final scope = LevitScope.root();
      late _TrackedService created;
      scope.putFactory(() {
        created = _TrackedService();
        return created;
      });

      middleware.failResolve = true;
      expect(() => scope.find<_TrackedService>(), throwsStateError);
      middleware.failResolve = false;

      await scope.waitForInitialization();
      expect(created.disposed, isTrue);

      await scope.dispose();
    });

    test(
        'throwing onDependencyDelete during replace surfaces error instead of dropping it',
        () async {
      final scope = LevitScope.root();
      scope.lazyPut(() => _TrackedService());

      middleware.failReplaceDelete = true;
      expect(
        () => scope.lazyPut(() => _TrackedService()),
        throwsA(isA<LevitDisposalException>()),
      );
      middleware.failReplaceDelete = false;

      scope.lazyPutAsync(() async => _TrackedService(), tag: 'async');
      middleware.failReplaceDelete = true;
      expect(
        () => scope.lazyPutAsync(() async => _TrackedService(), tag: 'async'),
        throwsA(isA<LevitDisposalException>()),
      );
      middleware.failReplaceDelete = false;

      await scope.dispose();
    });
  });

  group('middleware inconsistent state', () {
    group('LevitScope middleware token helpers', () {
      test(
        'registry helpers report false when middleware and token are absent',
        () {
          final middleware = _NoopMiddleware();
          expect(LevitScope.containsMiddleware(middleware), isFalse);
          expect(LevitScope.containsMiddlewareToken('missing'), isFalse);
          expect(LevitScope.removeMiddlewareByToken('missing'), isFalse);
        },
      );

      test('token registration attaches existing and fresh tokens', () {
        final attached = _NoopMiddleware();
        final fresh = _NoopMiddleware();

        LevitScope.addMiddleware(attached);
        LevitScope.addMiddleware(attached, token: 'attached');
        LevitScope.addMiddleware(fresh, token: 'fresh');

        expect(LevitScope.containsMiddleware(attached), isTrue);
        expect(LevitScope.containsMiddlewareToken('attached'), isTrue);
        expect(LevitScope.containsMiddleware(fresh), isTrue);
        expect(LevitScope.containsMiddlewareToken('fresh'), isTrue);
        expect(LevitScope.removeMiddlewareByToken('attached'), isTrue);
        expect(LevitScope.removeMiddlewareByToken('fresh'), isTrue);
      });
    });
  });

  group('middleware ordering contract', () {
    group('LevitScope middleware ordering contract', () {
      tearDown(() {
        LevitScope.removeMiddlewareByToken('order_first');
        LevitScope.removeMiddlewareByToken('order_second');
        LevitScope.removeMiddlewareByToken('slot_first');
        LevitScope.removeMiddlewareByToken('slot_replace');
        LevitScope.removeMiddlewareByToken('slot_last');
      });

      test('register hooks run in deterministic registration order', () {
        final calls = <String>[];
        LevitScope.addMiddleware(
          _RegisterOrderMiddleware('first', calls),
          token: 'order_first',
        );
        LevitScope.addMiddleware(
          _RegisterOrderMiddleware('second', calls),
          token: 'order_second',
        );

        final root = LevitScope.root('root_order');
        root.put(() => 1);

        final child = root.createScope('child_order');
        child.put(() => 2);

        expect(calls, [
          'first:root_order:put',
          'second:root_order:put',
          'first:child_order:put',
          'second:child_order:put',
        ]);
      });

      test('token replacement preserves middleware slot ordering', () {
        final calls = <String>[];
        LevitScope.addMiddleware(
          _RegisterOrderMiddleware('first', calls),
          token: 'slot_first',
        );
        LevitScope.addMiddleware(
          _RegisterOrderMiddleware('replace_old', calls),
          token: 'slot_replace',
        );
        LevitScope.addMiddleware(
          _RegisterOrderMiddleware('last', calls),
          token: 'slot_last',
        );

        LevitScope.addMiddleware(
          _RegisterOrderMiddleware('replace_new', calls),
          token: 'slot_replace',
        );

        final root = LevitScope.root('slot_root');
        root.put(() => 1);

        expect(calls, [
          'first:slot_root:put',
          'replace_new:slot_root:put',
          'last:slot_root:put',
        ]);
      });
    });
  });

  group('middleware registration idempotency', () {
    group('LevitScope middleware registration idempotency', () {
      tearDown(() {
        LevitScope.removeMiddlewareByToken('scope_token');
        LevitScope.removeMiddlewareByToken('ls_scope_token');
      });

      test('adding same middleware instance twice is idempotent', () {
        final calls = <String>[];
        final middleware = _ScopeRecordingMiddleware('single', calls);

        LevitScope.addMiddleware(middleware);
        LevitScope.addMiddleware(middleware);

        LevitScope.root('idempotent_scope');

        expect(calls.where((entry) => entry == 'single').length, 1);
        LevitScope.removeMiddleware(middleware);
      });

      test('token-based registration replaces previous middleware', () {
        final calls = <String>[];
        final first = _ScopeRecordingMiddleware('first', calls);
        final second = _ScopeRecordingMiddleware('second', calls);

        LevitScope.addMiddleware(first, token: 'scope_token');
        LevitScope.addMiddleware(second, token: 'scope_token');

        LevitScope.root('token_scope');

        expect(calls, contains('second'));
        expect(calls, isNot(contains('first')));
        expect(LevitScope.containsMiddleware(first), isFalse);
        expect(LevitScope.containsMiddleware(second), isTrue);
        expect(LevitScope.containsMiddlewareToken('scope_token'), isTrue);
        expect(LevitScope.removeMiddlewareByToken('scope_token'), isTrue);
        expect(LevitScope.containsMiddlewareToken('scope_token'), isFalse);
      });

      test('Ls wrapper supports token-based middleware registration', () {
        final middleware = _ScopeRecordingMiddleware('ls', []);

        Ls.addMiddleware(middleware, token: 'ls_scope_token');
        expect(LevitScope.containsMiddlewareToken('ls_scope_token'), isTrue);
        expect(Ls.removeMiddlewareByToken('ls_scope_token'), isTrue);
        expect(LevitScope.containsMiddlewareToken('ls_scope_token'), isFalse);
      });

      test(
        'removing an instance clears its tokens and preserves others',
        () async {
          final calls = <String>[];
          final removed = _ScopeRecordingMiddleware('removed', calls);
          final retained = _ScopeRecordingMiddleware('retained', calls);
          final token = Object();
          final alias = Object();
          final retainedToken = Object();
          addTearDown(() {
            LevitScope.removeMiddleware(removed);
            LevitScope.removeMiddleware(retained);
            LevitScope.removeMiddlewareByToken(token);
            LevitScope.removeMiddlewareByToken(alias);
            LevitScope.removeMiddlewareByToken(retainedToken);
          });

          LevitScope.addMiddleware(removed, token: token);
          LevitScope.addMiddleware(removed, token: alias);
          LevitScope.addMiddleware(retained, token: retainedToken);
          LevitScope.removeMiddleware(removed);

          expect(LevitScope.containsMiddleware(removed), isFalse);
          expect(LevitScope.containsMiddlewareToken(token), isFalse);
          expect(LevitScope.containsMiddlewareToken(alias), isFalse);
          expect(LevitScope.containsMiddlewareToken(retainedToken), isTrue);
          final scope = LevitScope.root('after_instance_removal');
          addTearDown(scope.dispose);
          expect(calls, ['retained']);

          // Old tokens must not remove a later registration of the same instance.
          LevitScope.addMiddleware(removed);
          expect(LevitScope.removeMiddlewareByToken(token), isFalse);
          expect(LevitScope.removeMiddlewareByToken(alias), isFalse);
          expect(LevitScope.containsMiddleware(removed), isTrue);
          expect(LevitScope.removeMiddlewareByToken(retainedToken), isTrue);
          expect(LevitScope.containsMiddleware(retained), isFalse);
        },
      );

      test(
        'token can be attached to an existing middleware without duplicates',
        () {
          final calls = <String>[];
          final middleware = _ScopeRecordingMiddleware('attach', calls);

          LevitScope.addMiddleware(middleware);
          LevitScope.addMiddleware(middleware, token: 'attach_token');
          LevitScope.addMiddleware(middleware, token: 'attach_token');

          LevitScope.root('attach_token_scope');

          expect(calls.where((id) => id == 'attach').length, 1);
          expect(LevitScope.containsMiddlewareToken('attach_token'), isTrue);
          expect(LevitScope.removeMiddlewareByToken('attach_token'), isTrue);
          LevitScope.removeMiddleware(middleware);
        },
      );
    });
  });

  group('scope has middlewares', () {
    test('hasMiddlewares is false before middleware registration', () {
      expect(LevitScope.hasMiddlewares, isFalse);
    });
  });

  group('lx scope middleware chain', () {
    test('triggers LevitScopeMiddlewareChain internal logic', () {
      final middleware = MockDIMiddleware();
      LevitScope.addMiddleware(middleware);
      final scope = LevitScope.root();
      scope.lazyPut(() => 'test');
      scope.find<String>();
      expect(middleware.registerCalled, isTrue);
      expect(middleware.resolveCalled, isTrue);
      LevitScope.removeMiddleware(middleware);
    });
  });

  group('scope dispose middleware', () {
    test('scope.dispose and middleware callback', () async {
      int disposeCount = 0;
      final mw = TestScopeMiddleware(onDispose: () => disposeCount++);
      Ls.addMiddleware(mw);

      final scope = Ls.createScope('dispose_test');
      await scope.dispose();

      expect(disposeCount, 1);
      Ls.removeMiddleware(mw);
    });
  });
}
