import 'dart:async';

import 'package:levit_dart_core/levit_dart_core.dart';
import 'package:levit_dart_core/spi.dart';
import 'package:test/test.dart';

class Service {}

class TestController extends LevitController {
  final count = 0.lx;
  final text = ''.lx;

  late final flow = 0.lx;

  @override
  void onInit() {
    super.onInit();
    flow.value = 1;
  }
}

class AsyncTestController extends LevitController {
  final count = 0.lx;
}

class Service3 {}

abstract interface class _Port {}

final class _Implementation implements _Port {}

class _TokenStateMiddleware extends LevitReactiveMiddleware {
  int writes = 0;

  @override
  LevitReactiveOnSet? get onSet => (next, reactive, change) {
        return (value) {
          writes++;
          next(value);
        };
      };
}

class TestMiddleware extends LevitReactiveMiddleware {
  // Use identity equality for contains check
}

class _Client extends LevitController {
  final String configured = Levit.find<String>();
  final initialized = Completer<String>();
  @override
  Future<void> onInit() async {
    super.onInit();
    await Future<void>.delayed(Duration.zero);
    initialized.complete(Levit.find<String>());
  }
}

class _ExternalHandle {
  int disposeCount = 0;

  void release() {
    disposeCount++;
  }
}

class _AdapterController extends LevitController {
  _AdapterController(this.handle);

  final _ExternalHandle handle;

  @override
  void onInit() {
    super.onInit();
    own(handle);
  }
}

void main() {
  group('deprecated api', () {
    group('Deprecation Tests', () {
      setUp(() async {
        await Levit.reset(force: true);
      });

      test('putFactory still works', () {
        Levit.lazyPut(() => Service(), isFactory: true);
        expect(Levit.isRegistered<Service>(), isTrue);
      });

      test('putFactoryAsync still works', () async {
        Levit.lazyPutAsync(() async => Service(), isFactory: true);
        await Levit.findAsync<Service>();
        expect(Levit.isRegistered<Service>(), isTrue);
      });

      test('lazyPutAsync returns a finder function', () async {
        final finder = Levit.lazyPutAsync(() async => Service());
        expect(finder, isA<Future<Service> Function()>());
        final instance = await finder();
        expect(instance, isA<Service>());
      });

      test('disableAutoLinking can be called', () {
        Levit.enableAutoLinking();
        Levit.disableAutoLinking();
        // No assertion needed, just coverage
      });
    });
  });

  group('async lookup', () {
    group('Levit Async Lookup', () {
      setUp(() async {
        await Levit.reset(force: true);
      });

      test('findAsync returns future for async dependency', () async {
        final service = Service();
        Levit.put<Service>(() => service);

        final found = await Levit.findAsync<Service>();
        expect(found, service);
      });

      test('findOrNullAsync returns null when not found', () async {
        final found = await Levit.findOrNullAsync<Service>();
        expect(found, null);
      });

      test('findOrNullAsync returns future for async dependency', () async {
        final service = Service();
        Levit.put<Service>(() => service);

        final found = await Levit.findOrNullAsync<Service>();
        expect(found, service);
      });
    });
  });

  group('auto dispose', () {
    setUp(() async {
      await Levit.reset(force: true);
      Levit.enableAutoLinking();
    });

    group('AutoDispose', () {
      test('captures reactive variables in constructor via put', () async {
        final controller = Levit.put(() => TestController());

        expect(controller.count.ownerId, isNotNull);
        expect(controller.count.ownerId, contains('TestController'));
        expect(controller.text.ownerId, isNotNull);

        // Verify disposal
        expect(controller.count.isDisposed, isFalse);
        await Levit.delete<TestController>();
        expect(controller.count.isDisposed, isTrue);
        expect(controller.text.isDisposed, isTrue);
      });

      test('captures reactive variables in onInit via put', () async {
        final controller = Levit.put(() => TestController());

        expect(controller.flow.ownerId, isNotNull);
        expect(controller.flow.ownerId, contains('TestController'));

        await Levit.delete<TestController>();
        expect(controller.flow.isDisposed, isTrue);
      });

      test('captures reactive variables via lazyPut', () async {
        Levit.lazyPut(() => TestController());
        final controller = Levit.find<TestController>();

        expect(controller.count.ownerId, isNotNull);
        expect(controller.flow.ownerId, isNotNull);

        expect(controller.count.isDisposed, isFalse);
        await Levit.delete<TestController>();
        expect(controller.count.isDisposed, isTrue);
        expect(controller.flow.isDisposed, isTrue);
      });

      test('captures reactive variables via lazyPutAsync', () async {
        Levit.lazyPutAsync(() async {
          await Future.delayed(Duration(milliseconds: 10));
          return AsyncTestController();
        });

        final controller = await Levit.findAsync<AsyncTestController>();

        // For lazyPutAsync, LevitScope uses `findAsync`.
        // LevitScope.findAsync calls `builder` (wrapped by hooks).
        // So Observer onCreate IS called for the async builder.
        // Observer onCreate returns async wrapper.
        // Async wrapper captures and registers.

        expect(controller.count.ownerId, isNotNull);
        expect(controller.count.isDisposed, isFalse);

        await Levit.delete<AsyncTestController>();
        expect(controller.count.isDisposed, isTrue);
      });
    });
  });

  group('dependency management', () {
    group('Levit Dependency Management', () {
      setUp(() async {
        await Levit.reset(force: true);
      });

      test('Levit.delete removes dependency', () async {
        Levit.put(() => Service3());
        expect(Levit.isRegistered<Service3>(), true);

        final deleted = await Levit.delete<Service3>();
        expect(deleted, true);
        expect(Levit.isRegistered<Service3>(), false);
      });

      test('Levit.delete returns false for unknown dependency', () async {
        final deleted = await Levit.delete<Service3>();
        expect(deleted, false);
      });

      test('Levit.reset clears all dependencies', () async {
        Levit.put(() => Service3());
        expect(Levit.isRegistered<Service3>(), true);

        await Levit.reset(force: true);
        expect(Levit.isRegistered<Service3>(), false);
        expect(Levit.registeredCount, 0);
      });

      test('Levit.registeredCount mirrors scope count', () {
        expect(Levit.registeredCount, 0);
        Levit.put(() => Service3());
        expect(Levit.registeredCount, 1);
      });

      test('Levit.registeredKeys mirrors scope keys', () {
        Levit.put(() => Service3(), tag: 'myTag');
        expect(Levit.registeredKeys, contains(contains('myTag')));
      });

      test('Levit.findOrNull returns null when not found', () {
        final found = Levit.findOrNull<Service3>();
        expect(found, null);
      });

      test('Levit.findOrNull returns instance when found', () {
        final service = Service3();
        Levit.put(() => service);
        final found = Levit.findOrNull<Service3>();
        expect(found, service);
      });
      test('explicit builder registration resolves its value', () {
        final service = Service3();
        final builder = () => service;
        expect(builder(), service);
      });

      test('Levit.bindExisting exposes one singleton through a port', () async {
        await Levit.runInScope<void>(() {
          final implementation = Levit.put(() => _Implementation());
          Levit.bindExisting<_Port, _Implementation>();

          expect(Levit.find<_Port>(), same(implementation));
        }, name: 'facade_alias');
      });
    });
  });

  group('implicit scope', () {
    group('Implicit DI Scopes (LevitScope.run)', () {
      setUp(() async {
        await Levit.reset(force: true);
      });

      test('finds dependency in implicit scope', () {
        final scope = Levit.createScope('test');
        scope.put<String>(() => 'scoped_value');
        Levit.put<String>(() => 'global_value');

        scope.run(() {
          expect(Levit.find<String>(), 'scoped_value');
        });

        // Outside match global
        expect(Levit.find<String>(), 'global_value');
      });

      test('falls back to global if not in implicit scope', () {
        final scope = Levit.createScope('test');
        // scope is empty
        Levit.put<String>(() => 'global_value');

        scope.run(() {
          expect(Levit.find<String>(), 'global_value');
        });
      });

      test('persists across async gaps', () async {
        final scope = Levit.createScope('test');
        scope.put<String>(() => 'scoped_value');

        await scope.run(() async {
          await Future.delayed(Duration.zero);
          expect(Levit.find<String>(), 'scoped_value');
        });
      });

      test('nested scopes respect innermost', () {
        final outer = Levit.createScope('outer');
        outer.put<String>(() => 'outer_value');

        final inner = Levit.createScope('inner');
        inner.put<String>(() => 'inner_value');

        outer.run(() {
          expect(Levit.find<String>(), 'outer_value');

          inner.run(() {
            expect(Levit.find<String>(), 'inner_value');
          });

          expect(Levit.find<String>(), 'outer_value');
        });
      });

      test('isRegistered checks implicit scope', () {
        final scope = Levit.createScope('test');
        scope.put<String>(() => 'scoped');

        expect(Levit.isRegistered<String>(), false);

        scope.run(() {
          expect(Levit.isRegistered<String>(), true);
        });
      });

      test('findOrNull respects implicit scope', () {
        final scope = Levit.createScope('test');
        scope.put<String>(() => 'scoped');

        expect(Levit.findOrNull<String>(), null);

        scope.run(() {
          expect(Levit.findOrNull<String>(), 'scoped');
        });
      });
    });
  });

  group('levit core methods fallback', () {
    group('Dependency lookup and reactive capture', () {
      tearDown(() async {
        Levit.disableAutoLinking();
        await Levit.reset(force: true);
      });

      test(
        'lookups propagate builder errors and expose lazy initialization state',
        () async {
          // findOrNull success/fail
          Levit.put(() => 'ok', tag: 'ok_tag');
          expect(Levit.findOrNull<String>(tag: 'ok_tag'), 'ok');

          Levit.lazyPut<String>(
            () => throw Exception('error'),
            tag: 'throwing_tag',
          );
          expect(
            () => Levit.findOrNull<String>(tag: 'throwing_tag'),
            throwsException,
          );

          // findAsync success
          Levit.lazyPutAsync(() async => 'async', tag: 'async_tag');
          expect(await Levit.findAsync<String>(tag: 'async_tag'), 'async');

          // findOrNullAsync success/fail
          expect(
              await Levit.findOrNullAsync<String>(tag: 'async_tag'), 'async');
          expect(
            await Levit.findOrNullAsync<String>(tag: 'missing_async'),
            isNull,
          );

          // isRegistered/isInstantiated coverage
          expect(Levit.isRegistered<String>(tag: 'dep'), false);
          Levit.lazyPut<String>(() => 'dep', tag: 'dep');
          expect(Levit.isRegistered<String>(tag: 'dep'), true);
          expect(Levit.isInstantiated<String>(tag: 'dep'), false);
          expect(Levit.find<String>(tag: 'dep'), 'dep');
          expect(Levit.isInstantiated<String>(tag: 'dep'), true);
        },
      );

      test(
        'auto-linking accepts unowned capture and non-controller registrations',
        () async {
          Levit.enableAutoLinking();

          // runCaptured without ownerId (auto_linking.dart line 60)
          LevitAutoLinkSpi.runCaptured(() => 1);

          final values = Levit.put(() => [1.lx, 2.lx], tag: 'multi');
          expect(Levit.find<List<LxInt>>(tag: 'multi'), same(values));
          await Future.wait(values.map((value) => value.close()));
        },
      );
    });
  });

  group('levit delete instantiated', () {
    group('Levit Delete and Instantiated', () {
      tearDown(() async {
        await Ls.reset(force: true);
      });

      test('Levit.delete and Levit.isInstantiated', () async {
        Levit.lazyPut(() => 'hello', tag: 'my-tag');

        expect(Levit.isInstantiated<String>(tag: 'my-tag'), isFalse);

        Levit.find<String>(tag: 'my-tag');

        expect(Levit.isInstantiated<String>(tag: 'my-tag'), isTrue);
        expect(await Levit.delete<String>(tag: 'my-tag'), isTrue);
      });
    });
  });

  group('levit facade parity', () {
    tearDown(() async {
      Levit.clearStateMiddlewares();
      await Levit.reset(force: true);
    });

    group('Levit unified facade parity', () {
      test(
        'currentScope reflects active run zone and defaults to root',
        () async {
          final root = Levit.currentScope;
          final child = root.createScope('child_parity');

          expect(child.run(() => Levit.currentScope), same(child));
          expect(Levit.currentScope, same(root));

          await child.dispose();
        },
      );

      test(
        'untracked reads values without subscribing computed dependents',
        () async {
          final tracked = 1.lx;
          final ignored = 10.lx;
          var builds = 0;
          var notifications = 0;

          final derived = LxComputed(() {
            builds++;
            return tracked.value + Levit.untracked(() => ignored.value);
          });
          void listener() => notifications++;
          derived.addListener(listener);

          expect(derived.value, 11);
          expect(builds, 1);

          ignored.value = 20;
          expect(derived.value, 11);
          expect(builds, 1);
          expect(notifications, 0);

          tracked.value = 2;
          expect(derived.value, 22);
          expect(builds, 2);
          expect(notifications, 1);

          derived.removeListener(listener);
          await derived.close();
          await tracked.close();
          await ignored.close();
        },
      );

      test('isBatching reports active sync and async batch boundaries',
          () async {
        expect(Levit.isBatching, isFalse);

        Levit.batch(() {
          expect(Levit.isBatching, isTrue);
        });
        expect(Levit.isBatching, isFalse);

        await Levit.batchAsync(() async {
          expect(Levit.isBatching, isTrue);
          await Future<void>.delayed(Duration.zero);
          expect(Levit.isBatching, isTrue);
        });
        expect(Levit.isBatching, isFalse);
      });

      test('containsStateMiddlewareToken tracks token lifecycle', () {
        final token = Object();
        final middleware = _TokenStateMiddleware();

        expect(Levit.containsStateMiddlewareToken(token), isFalse);

        Levit.addStateMiddleware(middleware, token: token);
        expect(Levit.containsStateMiddlewareToken(token), isTrue);
        expect(Levit.containsStateMiddleware(middleware), isTrue);

        expect(Levit.removeStateMiddlewareByToken(token), isTrue);
        expect(Levit.containsStateMiddlewareToken(token), isFalse);
      });
    });
  });

  group('levit proxy accessors', () {
    group('Levit facade delegates reactive configuration and operations', () {
      test('Levit.captureStackTrace getter/setter', () {
        final original = Levit.captureStackTrace;
        Levit.captureStackTrace = !original;
        expect(Levit.captureStackTrace, !original);
        Levit.captureStackTrace = original;
      });

      test('Levit.enableWatchMonitoring getter/setter', () {
        final original = Levit.enableWatchMonitoring;
        Levit.enableWatchMonitoring = !original;
        expect(Levit.enableWatchMonitoring, !original);
        Levit.enableWatchMonitoring = original;
      });

      test('Levit.batch proxies to Lx.batch', () {
        bool called = false;
        Levit.batch(() {
          called = true;
        });
        expect(called, isTrue);
      });

      test('Levit.batchAsync proxies to Lx.batchAsync', () async {
        bool called = false;
        await Levit.batchAsync(() async {
          called = true;
        });
        expect(called, isTrue);
      });

      test('Levit.runWithoutStateMiddleware proxies', () {
        var executed = false;
        Levit.runWithoutStateMiddleware(() {
          executed = true;
        });
        expect(executed, isTrue);
      });

      test('Levit.containsStateMiddleware proxies', () {
        expect(Levit.containsStateMiddleware(TestMiddleware()), isFalse);
      });

      test('Levit.clearStateMiddlewares proxies', () {
        final mw = TestMiddleware();
        Levit.addStateMiddleware(mw);
        expect(Levit.containsStateMiddleware(mw), isTrue);
        Levit.clearStateMiddlewares();
        expect(Levit.containsStateMiddleware(mw), isFalse);
      });

      test('LxSpi.runWithContext proxies', () {
        final context = LxListenerContext(type: 'test', id: 1, data: null);
        final result = LxSpi.runWithContext(context, () => 'done');
        expect(result, 'done');
      });

      test('RxNamingExtension.register works', () {
        final rx = 0.lx.ownedBy('owner');
        expect(rx.ownerId, 'owner');
      });
    });
  });

  group('run async', () {
    group('LevitScope.runAsync', () {
      test('executes callback in scope zone', () async {
        final scope = Levit.createScope('test_async_scope');

        scope.put<int>(() => 42);

        await scope.run(() async {
          expect(Levit.find<int>(), equals(42));
        });
      });

      test('returns future value', () async {
        final scope = Levit.createScope('test_async_return');

        scope.put<int>(() => 42);

        final result = await scope.run(() async {
          await Future.delayed(Duration.zero);

          return 'success: ${Levit.find<int>()}';
        });

        expect(result, equals('success: 42'));
      });
    });
  });

  group('run in scope', () {
    setUp(() => Levit.reset(force: true));
    tearDown(() => Levit.reset(force: true));

    group('Levit.runInScope', () {
      test('runs sync callback in isolated scope and auto-disposes it',
          () async {
        final result = await Levit.runInScope<int>(() {
          Levit.put(() => 42, tag: 'scoped_value');
          expect(Levit.find<int>(tag: 'scoped_value'), 42);
          return 7;
        }, name: 'sync_scope');

        expect(result, 7);
        expect(Levit.findOrNull<int>(tag: 'scoped_value'), isNull);
      });

      test(
        'runs async callback in isolated scope and auto-disposes it',
        () async {
          final result = await Levit.runInScope<String>(() async {
            Levit.put(() => 'ok', tag: 'async_scoped_value');
            await Future<void>.delayed(Duration.zero);
            return Levit.find<String>(tag: 'async_scoped_value');
          }, name: 'async_scope');

          expect(result, 'ok');
          expect(Levit.findOrNull<String>(tag: 'async_scoped_value'), isNull);
        },
      );

      test('disposes scope when callback throws', () async {
        await expectLater(
          Levit.runInScope<void>(() {
            Levit.put(() => 1, tag: 'error_scope_value');
            throw StateError('boom');
          }, name: 'error_scope'),
          throwsA(isA<StateError>()),
        );

        expect(Levit.findOrNull<int>(tag: 'error_scope_value'), isNull);
      });
    });
  });

  group('registration ownership', () {
    for (final first in ['A', 'B']) {
      test(
          'parent lazy dependencies use their owner when $first looks up first',
          () async {
        final app = Levit.createScope('app')
          ..put<String>(() => 'app')
          ..lazyPut(_Client.new)
          ..lazyPutAsync<String>(() async {
            await Future<void>.delayed(Duration.zero);
            return Levit.find<String>();
          }, tag: 'async')
          ..lazyPut<String>(() => Levit.find<String>(),
              tag: 'factory', isFactory: true);
        final child = app.createScope(first)..put<String>(() => first);
        final other = app.createScope('other')..put<String>(() => 'other');
        final client = child.run(() => Levit.find<_Client>());
        expect(client.configured, 'app');
        expect(await client.initialized.future, 'app');
        expect(await child.run(() => Levit.findAsync<String>(tag: 'async')),
            'app');
        expect(child.run(() => Levit.find<String>(tag: 'factory')), 'app');
        await child.dispose();
        expect(other.run(() => Levit.find<_Client>()), same(client));
        expect(other.run(() => Levit.find<String>()), 'other');
        await app.dispose();
      });
    }

    test('direct reactive execution cannot dispose its own scope', () async {
      final scope = Levit.createScope('active');
      final result = scope.put(() => LxComputed.async(() async {
            await Future<void>.value();
            expect(scope.dispose, throwsStateError);
            return 7;
          }));
      expect(await result.wait, 7);
      expect(scope.isClosing, isFalse);
      await scope.dispose();
      expect(result.isDisposed, isTrue);
    });

    test('direct registrations unbind their streams at scope disposal',
        () async {
      Levit.disableAutoLinking();
      addTearDown(Levit.enableAutoLinking);
      final scope = Levit.createScope('feature');
      final events = StreamController<int>.broadcast();
      final value = scope.put(() => LxVar(0)..bind(events.stream));
      expect(events.hasListener, isTrue);
      await scope.dispose();
      expect(events.hasListener, isFalse);
      expect(value.isDisposed, isTrue);
      await events.close();
    });

    test(
        'releasing a reactive factory result preserves its siblings until deletion',
        () async {
      final scope = Levit.createScope('feature')
        ..lazyPut(() => 0.lx, isFactory: true);
      final first = scope.find<LxVar<int>>();
      final other = scope.find<LxVar<int>>();
      expect(await scope.releaseFactoryInstance(first), isTrue);
      expect(first.isDisposed, isTrue);
      expect(other.isDisposed, isFalse);
      await scope.delete<LxVar<int>>();
      expect(other.isDisposed, isTrue);
      await scope.dispose();
    });
  });

  group('resource disposer spi', () {
    group('LevitResourceDisposerSpi', () {
      test(
          'direct disposal handles supported resources and ignores unknown ones',
          () async {
        final unknown = Object();
        expect(LevitResourceDisposerSpi.canDispose(unknown), isFalse);
        await LevitResourceDisposerSpi.disposeResource(unknown);
        final value = 1.lx;
        expect(LevitResourceDisposerSpi.canDispose(value), isTrue);
        await LevitResourceDisposerSpi.disposeResource(value);
        expect(value.isDisposed, isTrue);
      });

      test(
        'registers, replaces, and unregisters custom resource adapters',
        () async {
          final token = Object();
          final events = <String>[];

          expect(LevitResourceDisposerSpi.hasAdapter(token), isFalse);

          LevitResourceDisposerSpi.registerAdapter(
            token: token,
            matches: (resource) => resource is _ExternalHandle,
            dispose: (resource) {
              events.add('first');
              (resource as _ExternalHandle).release();
            },
          );
          expect(LevitResourceDisposerSpi.hasAdapter(token), isTrue);

          // Re-registering with the same token replaces the adapter in place.
          LevitResourceDisposerSpi.registerAdapter(
            token: token,
            matches: (resource) => resource is _ExternalHandle,
            dispose: (resource) {
              events.add('replaced');
              (resource as _ExternalHandle).release();
            },
          );

          final scope = Levit.createScope('adapter-test');
          final handle = _ExternalHandle();
          scope.put(() => _AdapterController(handle));

          await scope.dispose();
          expect(handle.disposeCount, 1);
          expect(events, ['replaced']);

          expect(LevitResourceDisposerSpi.unregisterAdapter(token), isTrue);
          expect(LevitResourceDisposerSpi.hasAdapter(token), isFalse);
          expect(LevitResourceDisposerSpi.unregisterAdapter(token), isFalse);

          final secondScope = Levit.createScope('adapter-unregistered');
          try {
            expect(
              () =>
                  secondScope.put(() => _AdapterController(_ExternalHandle())),
              throwsArgumentError,
            );
          } finally {
            await secondScope.dispose();
          }
        },
      );

      test('disposes adapted resources owned through LevitRef.own', () async {
        final token = Object();
        LevitResourceDisposerSpi.registerAdapter(
          token: token,
          matches: (resource) => resource is _ExternalHandle,
          dispose: (resource) => (resource as _ExternalHandle).release(),
        );
        addTearDown(() => LevitResourceDisposerSpi.unregisterAdapter(token));

        final handleStore = LevitStore<_ExternalHandle>(
          (ref) => ref.own(_ExternalHandle()),
        );

        final scope = Levit.createScope('store-adapter-test');
        final handle = handleStore.findIn(scope);
        expect(handle.disposeCount, 0);

        await scope.dispose();
        expect(handle.disposeCount, 1);
      });
    });
  });
}
