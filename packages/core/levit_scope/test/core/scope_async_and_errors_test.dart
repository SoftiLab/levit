import 'dart:async';

import 'package:levit_scope/levit_scope.dart';
import 'package:test/test.dart';

class AsyncService implements LevitScopeDisposable {
  final String name;
  static int initCount = 0;
  static int closeCount = 0;

  AsyncService(this.name);

  @override
  void onInit() => initCount++;

  @override
  void onClose() => closeCount++;

  @override
  void didAttachToScope(LevitScope scope, {String? key}) {}

  static void resetCounts() {
    initCount = 0;
    closeCount = 0;
  }
}

class FactoryService implements LevitScopeDisposable {
  static int instanceCount = 0;
  final int id;

  FactoryService() : id = ++instanceCount;

  @override
  void onInit() {}

  @override
  void onClose() {}

  @override
  void didAttachToScope(LevitScope scope, {String? key}) {}

  static void reset() => instanceCount = 0;
}

class TestService implements LevitScopeDisposable {
  bool closed = false;
  bool inited = false;
  @override
  void onInit() => inited = true;
  @override
  void onClose() => closed = true;
  @override
  void didAttachToScope(LevitScope scope, {String? key}) {}
}

class _Disposable extends LevitScopeDisposable {
  final void Function() _onClose;
  _Disposable(this._onClose);
  @override
  void onClose() => _onClose();
}

class _AsyncInitService implements LevitScopeDisposable {
  _AsyncInitService(this.scope);
  final LevitScope scope;
  Object? caughtError;

  @override
  Future<void> onInit() async {
    try {
      await scope.waitForInitialization().timeout(const Duration(seconds: 1));
    } catch (error) {
      caughtError = error;
    }
  }

  @override
  void didAttachToScope(LevitScope scope, {String? key}) {}

  @override
  void onClose() {}
}

void main() {
  group('async di', () {
    late LevitScope levit;

    setUp(() {
      levit = LevitScope.root();
      AsyncService.resetCounts();
      FactoryService.reset();
    });

    tearDown(() async {
      await levit.reset(force: true);
    });

    group('put (simulated async)', () {
      test('registers async service manually', () async {
        final instance = await Future.delayed(
          Duration(milliseconds: 10),
          () => AsyncService('async'),
        );
        final service = levit.put(() => instance);

        expect(service.name, 'async');
        expect(levit.find<AsyncService>().name, 'async');
        expect(AsyncService.initCount, 1);
      });

      test('put with tag (simulated async)', () async {
        final s1 = await Future.value(AsyncService('v1'));
        levit.put(() => s1, tag: 'v1');

        final s2 = await Future.value(AsyncService('v2'));
        levit.put(() => s2, tag: 'v2');

        expect(levit.find<AsyncService>(tag: 'v1').name, 'v1');
        expect(levit.find<AsyncService>(tag: 'v2').name, 'v2');
      });
    });

    group('lazyPutAsync', () {
      test('does not instantiate until findAsync', () async {
        levit.lazyPutAsync(() async {
          return AsyncService('lazy-async');
        });

        expect(levit.isInstantiated<AsyncService>(), false);

        final service = await levit.findAsync<AsyncService>();
        expect(service.name, 'lazy-async');
        expect(levit.isInstantiated<AsyncService>(), true);
        expect(AsyncService.initCount, 1);
      });

      test('lazyPutAsync with tag', () async {
        levit.lazyPutAsync(() async => AsyncService('tagged'), tag: 'test');

        final service = await levit.findAsync<AsyncService>(tag: 'test');
        expect(service.name, 'tagged');
      });

      test('lazyPutAsync with isFactory', () async {
        int factoryCount = 0;
        levit.lazyPutAsync<FactoryService>(() async {
          factoryCount++;
          return FactoryService();
        }, isFactory: true);

        final s1 = await levit.findAsync<FactoryService>();
        final s2 = await levit.findAsync<FactoryService>();

        expect(s1.id, isNot(equals(s2.id)));
        expect(factoryCount, 2);
      });
      test('lazyPutAsync returns a finder function', () async {
        final finder = levit.lazyPutAsync(() async {
          return AsyncService('finder-async');
        });

        expect(finder, isA<Future<AsyncService> Function()>());
        expect(levit.isInstantiated<AsyncService>(), false);

        final service = await finder();
        expect(service.name, 'finder-async');
        expect(levit.isInstantiated<AsyncService>(), true);
      });
    });

    group('findAsync', () {
      test('findAsync works with sync registrations', () async {
        levit.put(() => AsyncService('sync'));

        final service = await levit.findAsync<AsyncService>();
        expect(service.name, 'sync');
      });

      test('findAsync with lazy sync', () async {
        levit.lazyPut(() => AsyncService('lazy-sync'));

        final service = await levit.findAsync<AsyncService>();
        expect(service.name, 'lazy-sync');
      });

      test('findAsync throws if not found', () async {
        expect(
          () async => await levit.findAsync<AsyncService>(),
          throwsA(isA<Exception>()),
        );
      });
    });

    group('putFactory (factory pattern)', () {
      test('putFactory returns new instance each time', () {
        levit.lazyPut(() => FactoryService(), isFactory: true);

        final a = levit.find<FactoryService>();
        final b = levit.find<FactoryService>();
        final c = levit.find<FactoryService>();

        expect(a.id, 1);
        expect(b.id, 2);
        expect(c.id, 3);
        expect(identical(a, b), false);
      });

      test('create with tag', () {
        levit.lazyPut(() => FactoryService(), tag: 'factory', isFactory: true);

        final a = levit.find<FactoryService>(tag: 'factory');
        final b = levit.find<FactoryService>(tag: 'factory');

        expect(a.id != b.id, true);
      });
    });

    group('putFactoryAsync', () {
      test(
        'putFactoryAsync returns new instance each time via findAsync',
        () async {
          levit.lazyPutAsync(() async {
            await Future.delayed(Duration(milliseconds: 5));
            return FactoryService();
          }, isFactory: true);

          final a = await levit.findAsync<FactoryService>();
          final b = await levit.findAsync<FactoryService>();

          expect(a.id, 1);
          expect(b.id, 2);
        },
      );

      test('putFactoryAsync factory works with sync find for sync builders',
          () {
        levit.lazyPutAsync(() async => FactoryService(), isFactory: true);

        // Using findAsync since it's async factory
        expect(
          () async => await levit.findAsync<FactoryService>(),
          returnsNormally,
        );
      });
    });

    group('findOrNull', () {
      test('returns null if not registered', () {
        expect(levit.findOrNull<AsyncService>(), isNull);
      });

      test('returns instance if registered', () {
        levit.lazyPut(() => AsyncService('test'), isFactory: true);
        expect(levit.findOrNull<AsyncService>()?.name, 'test');
      });

      test('lazy instantiates if needed', () {
        levit.lazyPut(() => AsyncService('lazy'));
        expect(levit.isInstantiated<AsyncService>(), false);

        final service = levit.findOrNull<AsyncService>();
        expect(service?.name, 'lazy');
        expect(levit.isInstantiated<AsyncService>(), true);
      });

      test('findOrNull with tag', () {
        levit.put(() => AsyncService('tagged'), tag: 'special');

        expect(levit.findOrNull<AsyncService>(), isNull);
        expect(levit.findOrNull<AsyncService>(tag: 'special')?.name, 'tagged');
      });
    });

    group('LevitScope async methods', () {
      test('scope findOrNull with parent fallback', () {
        levit.put(() => AsyncService('parent'));
        final scope = levit.createScope('test');

        expect(scope.findOrNull<AsyncService>()?.name, 'parent');
      });
    });
    group('findOrNullAsync', () {
      test('returns null if not registered', () async {
        expect(await levit.findOrNullAsync<AsyncService>(), isNull);
      });

      test('returns instance if registered', () async {
        levit.put<String>(() => 'async value');
        expect(await levit.findOrNullAsync<String>(), 'async value');
      });

      test('lazy instantiates if needed', () async {
        levit.lazyPutAsync(() async => AsyncService('lazy'));
        expect(levit.isInstantiated<AsyncService>(), false);

        final service = await levit.findOrNullAsync<AsyncService>();
        expect(service?.name, 'lazy');
        expect(levit.isInstantiated<AsyncService>(), true);
      });
    });
  });

  group('di error handling', () {
    late LevitScope levit;
    setUp(() => levit = LevitScope.root());
    tearDown(() => levit.reset(force: true));

    group('DI Error Handling & Scope Edge Cases', () {
      test('LevitScope.put requires explicit awaited replacement', () async {
        final scope = levit.createScope('test');
        final s1 = TestService();
        scope.put(() => s1, tag: 't1');

        final s2 = TestService();
        await scope.delete<TestService>(tag: 't1');
        scope.put(() => s2, tag: 't1');

        expect(s1.closed, true);
        expect(scope.find<TestService>(tag: 't1'), s2);
      });

      test('LevitScope.find throws if not found anywhere', () {
        final scope = levit.createScope('test');
        expect(() => scope.find<TestService>(), throwsA(isA<Exception>()));
      });

      test('LevitScope.findOrNull recursion fallbacks', () {
        final parent = levit.createScope('parent');
        final child = parent.createScope('child');

        // Should return null if nowhere
        expect(child.findOrNull<TestService>(), isNull);

        // Should find in parent DI if nowhere else
        levit.put(() => TestService());
        expect(child.findOrNull<TestService>(), isNotNull);
      });

      test('SimpleDI.findAsync throws proper error message', () async {
        expect(
          () async => await levit.findAsync<TestService>(tag: 'missing'),
          throwsA(isA<Exception>()),
        );
      });

      test('levit.findAsync works with sync factory', () async {
        levit.lazyPut(() => TestService(), isFactory: true);
        final s1 = await levit.findAsync<TestService>();
        expect(s1.inited, true);
      });

      test('LevitScope.find handles sync factory', () {
        final scope = levit.createScope('test');
        scope.lazyPut(() => TestService(), isFactory: true);
        final s1 = scope.find<TestService>();
        expect(s1.inited, true);
      });
    });
  });

  group('lazy put async already instantiated', () {
    test(
      'lazyPutAsync reuses the instance already registered for its tag',
      () async {
        final scope = LevitScope.root();

        // 1. Register and instantiate
        scope.lazyPutAsync(() async => 'v1', tag: 't');
        await scope.findAsync<String>(tag: 't');

        // 2. lazyPutAsync again for same type/tag hits early return
        final builder = scope.lazyPutAsync(() async => 'v2', tag: 't');

        final result = await builder();
        expect(result, 'v1');
      },
    );
  });

  group('race condition', () {
    group('Concurrent asynchronous dependency resolution', () {
      test('Simultaneous async lookups hit _pendingInit cache', () async {
        final scope = LevitScope.root('race_test');
        int buildCount = 0;

        scope.lazyPutAsync<String>(() async {
          buildCount++;
          await Future.delayed(const Duration(milliseconds: 50));
          return 'Ready';
        });

        // Launch two lookups effectively simultaneously
        final future1 = scope.findAsync<String>();
        final future2 = scope.findAsync<String>();

        final results = await Future.wait([future1, future2]);

        expect(results[0], 'Ready');
        expect(results[1], 'Ready');
        expect(buildCount, 1, reason: 'Builder should execute exactly once');

        // The second future should have been served from _pendingInit
        // This implicitly covers the line: return await _pendingInit[key] as S;
      });
    });
  });

  group('scope lazy put async disposed', () {
    test(
      'lazyPutAsync disposed during init throws and closes instance',
      () async {
        final scope = LevitScope.root('root3');
        int closed = 0;
        final completer = Completer<void>();

        scope.lazyPutAsync<_Disposable>(() async {
          await completer.future;
          return _Disposable(() => closed++);
        });

        final future = scope.findAsync<_Disposable>();
        final rejected = expectLater(future, throwsA(isA<StateError>()));
        final deletion = scope.delete<_Disposable>();
        completer.complete();
        await rejected;
        expect(await deletion, isTrue);
        expect(closed, 1);
      },
    );
  });

  group('scope resolution error', () {
    test('find and findAsync error paths', () {
      final scope = LevitScope.root('error_test');
      expect(() => scope.find<String>(), throwsException);
      expect(() => scope.findAsync<String>(), throwsA(isA<Exception>()));
    });
  });

  group('sync async', () {
    test('sync find() throws clear error on uninitialized async dependency',
        () {
      final scope = LevitScope.root();

      // Register async dependency
      scope.lazyPutAsync(() async => 'AsyncValue', tag: 'test');

      // Verify it is registered
      expect(scope.isRegisteredLocally<String>(tag: 'test'), isTrue);
      expect(scope.isInstantiated<String>(tag: 'test'), isFalse);

      // Try sync find immediately - should fail with our new error
      try {
        scope.find<String>(tag: 'test');
        fail('Should have thrown StateError');
      } catch (e) {
        expect(e, isA<StateError>());
        // The error message we added: '... Use findAsync() to initialize it.'
        expect(e.toString(), contains('Use findAsync()'));
      }
    });
  });

  group('wait for initialization reentrancy', () {
    const limit = Duration(seconds: 1);

    test('waitForInitialization rejects calls from inside runInitialization',
        () async {
      final scope = LevitScope.root();

      await expectLater(
        Future<void>.sync(
          () => scope.runInitialization(() => scope.waitForInitialization()),
        ).timeout(limit),
        throwsStateError,
      );

      await scope.dispose();
    });

    test('waitForInitialization rejects calls from inside lazyPutAsync builder',
        () async {
      final scope = LevitScope.root();
      scope.lazyPutAsync<int>(() async {
        await scope.waitForInitialization();
        return 1;
      });

      await expectLater(
        scope.findAsync<int>().timeout(limit),
        throwsStateError,
      );

      await scope.dispose();
    });

    test('waitForInitialization rejects calls from inside async onInit',
        () async {
      final scope = LevitScope.root();
      final service = scope.put(() => _AsyncInitService(scope));
      await Future<void>.delayed(Duration.zero);

      expect(service.caughtError, isA<StateError>());
      await scope.dispose();
    });
  });
}
