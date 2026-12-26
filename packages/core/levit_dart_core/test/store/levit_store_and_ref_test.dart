import 'dart:async';

import 'package:levit_dart_core/testing.dart';
import 'package:levit_dart_core/spi.dart';
import 'package:test/test.dart';

class LevitDisposableCallback implements LevitDisposable {
  final VoidCallback callback;
  LevitDisposableCallback(this.callback);

  @override
  void dispose() => callback();
}

typedef VoidCallback = void Function();

class _TestController extends LevitController {
  final VoidCallback _onClose;
  _TestController(this._onClose);

  @override
  Future<void> onClose() async {
    _onClose();
    await super.onClose();
  }
}

class InstanceCaptureMiddleware implements LevitScopeMiddleware {
  dynamic lastInstance;

  @override
  void Function() onDependencyInit<S>(
    void Function() onInit,
    S instance,
    LevitScope scope,
    String key,
    LevitDependency info,
  ) {
    if (key.contains('ls_value_')) {
      lastInstance = instance;
    }
    return onInit;
  }

  @override
  void onDependencyDelete(
    int scopeId,
    String scopeName,
    String key,
    LevitDependency info, {
    required String source,
    int? parentScopeId,
  }) {}
  @override
  void onDependencyRegister(
    int scopeId,
    String scopeName,
    String key,
    LevitDependency info, {
    required String source,
    int? parentScopeId,
  }) {}
  @override
  void onDependencyResolve(
    int scopeId,
    String scopeName,
    String key,
    LevitDependency info, {
    required String source,
    int? parentScopeId,
  }) {}
  @override
  S Function() onDependencyCreate<S>(
    S Function() builder,
    LevitScope scope,
    String key,
    LevitDependency info,
  ) =>
      builder;
  @override
  void onScopeCreate(int scopeId, String scopeName, int? parentScopeId) {}
  @override
  void onScopeDispose(int scopeId, String scopeName) {}
}

abstract interface class _Port {}

final class _Implementation implements _Port {}

class _MockScopeDisposable implements LevitScopeDisposable {
  bool closed = false;
  @override
  void didAttachToScope(LevitScope scope, {String? key}) {}
  @override
  void onClose() => closed = true;
  @override
  void onInit() {}
}

void main() {
  group('levit store', () {
    setUp(() async {
      Levit.enableAutoLinking();
      await Levit.reset(force: true);
    });

    tearDown(() async {
      Levit.disableAutoLinking();
      await Levit.reset(force: true);
    });

    group('LevitStore', () {
      test(
          'inspection recognizes the holder provided to sync and async builders',
          () async {
        final store = LevitStore((ref) => ref);
        final asyncStore = LevitStore.async((ref) async => ref);
        expect(LevitAutoLinkSpi.isStoreInstance(store.find()), true);
        expect(LevitAutoLinkSpi.isStoreInstance(await asyncStore.find()), true);
        expect(LevitAutoLinkSpi.isStoreInstance(store), false);
      });

      test('builder runs exactly once (Init-Once)', () {
        int buildCount = 0;
        final store = LevitStore((ref) {
          buildCount++;
          return 42;
        });

        expect(buildCount, 0);
        expect(store.find(), 42);
        expect(buildCount, 1);

        // Subsequent access should not rebuild
        expect(store.find(), 42);
        expect(buildCount, 1);
      });

      test('ignores dependency changes (Static)', () {
        final dep = 0.lx;

        final store = LevitStore((ref) {
          // Read dependency
          final value = dep.value;
          return value * 10;
        });

        expect(store.find(), 0); // initial: 0 * 10

        // Change dependency
        dep.value = 5;

        // Store should remain static (0), unlike LevitStore which would become 50
        expect(store.find(), 0);
      });

      test('captures and disposes implicit orphans (New Behavior)', () async {
        late LxReactive orphan;

        final store = LevitStore((ref) {
          orphan = 0.lx; // Implicit orphan (not returned, not used)
          return 'done';
        });

        store.find();

        expect((orphan as LevitReactiveNotifier).isDisposed, false);
        expect(
          orphan.ownerId,
          isNotNull,
          reason: "Orphan should be captured/tagged",
        );

        // Close store
        await store.delete(force: true);

        expect(
          (orphan as LevitReactiveNotifier).isDisposed,
          true,
          reason:
              "Orphan should be disposed on store close due to restored Zone capture",
        );
      });

      test('AutoDispose works manually', () async {
        bool disposed = false;
        final disposable = LevitDisposableCallback(() {
          disposed = true;
        });

        final store = LevitStore((ref) {
          ref.own(disposable);
          return 0;
        });

        store.find();
        await store.delete(force: true);
        expect(disposed, true);
      });

      test('ref.find and findAsync with LevitStore keys', () async {
        final otherStore = LevitStore((ref) => 'other');
        final otherAsyncStore = LevitStore.async((ref) async => 'otherAsync');

        final mainStore = LevitStore((ref) {
          final val = ref.findStore(otherStore);
          return val;
        });

        final mainAsyncStore = LevitStore.async((ref) async {
          final val = await ref.findStoreAsync(otherAsyncStore);
          return val;
        });

        expect(mainStore.find(), 'other');
        expect(await mainAsyncStore.find(), 'otherAsync');
      });

      test(
          'store factories create fresh values in the test scope for each lookup',
          () async {
        final harness = LevitTestScope();
        addTearDown(harness.dispose);
        final store = LevitStore((ref) {
          ref.putFactory(Object.new, tag: 'sync');
          ref.putFactoryAsync(() async => Object(), tag: 'async');
          return ref.find<Object>(tag: 'sync');
        });
        final first = harness.findStore(store);
        expect(harness.find<Object>(tag: 'sync'), isNot(same(first)));
        final second = await harness.findAsync<Object>(tag: 'async');
        expect(
            await harness.findAsync<Object>(tag: 'async'), isNot(same(second)));
      });

      test(
          'a test scope factory resolver builds a new tagged instance on each call',
          () async {
        final harness = LevitTestScope();
        addTearDown(harness.dispose);
        final resolve =
            harness.putFactoryAsync(() async => Object(), tag: 'item');
        final first = await resolve();
        expect(
            await harness.findAsync<Object>(tag: 'item'), isNot(same(first)));
      });

      test('ref.put, lazyPut, lazyPutAsync work as expected', () async {
        final store = LevitStore((ref) {
          ref.put<String>(() => 'putVal', tag: 't1');
          ref.lazyPut<String>(() => 'lazyVal', tag: 't2');
          ref.lazyPutAsync<String>(() async => 'asyncVal', tag: 't3');

          return (
            v1: ref.find<String>(tag: 't1'),
            v2: ref.find<String>(tag: 't2'),
            v3: ref.findAsync<String>(tag: 't3'),
          );
        });

        final result = store.find();
        expect(result.v1, 'putVal');
        expect(result.v2, 'lazyVal');
        expect(await result.v3, 'asyncVal');
      });

      test('repeated findIn returns same instance without disposal', () {
        final scope = LevitScope.root('race_store');
        int closed = 0;
        final store = LevitStore((ref) => _TestController(() => closed++));

        final first = store.findIn(scope);
        final second = store.findIn(scope);

        expect(identical(first, second), isTrue);
        expect(closed, 0);
      });

      test('builder error disposes captured reactives', () {
        late LxVar<int> orphan;
        final store = LevitStore((ref) {
          orphan = LxVar(0);
          throw StateError('boom');
        });

        expect(() => store.find(), throwsStateError);
        expect(orphan.isDisposed, isTrue);
      });
    });

    group('LevitAsyncStore', () {
      test('resolves future correctly', () async {
        final store = LevitStore.async((ref) async {
          await Future.delayed(Duration(milliseconds: 1));
          return 100;
        });

        expect(await store.find(), 100);
        expect(store.toString(), contains('LevitAsyncStore'));
      });

      test('findIn resolves with single await', () async {
        final scope = LevitScope.root('async_store_scope');
        final store = LevitStore.async((ref) async => 'ok');

        expect(await store.findIn(scope), 'ok');
      });

      test('async builder error disposes captured reactives', () async {
        late LxVar<int> orphan;
        final store = LevitStore.async((ref) async {
          orphan = LxVar(0);
          await Future.delayed(Duration.zero);
          throw StateError('boom');
        });

        await expectLater(store.find(), throwsStateError);
        expect(orphan.isDisposed, isTrue);
      });
    });
  });

  group('levit ref', () {
    final middleware = InstanceCaptureMiddleware();

    setUp(() {
      Levit.addDependencyMiddleware(middleware);
    });

    tearDown(() async {
      Levit.removeDependencyMiddleware(middleware);
      await Levit.reset(force: true);
    });

    group('Store reference lookup and disposal', () {
      test('scope accessor', () {
        final state = LevitStore((ref) {
          expect(ref.scope, isNotNull);
          return 'ok';
        });
        state.find();
      });

      test('find and findAsync fallbacks', () async {
        final state = LevitStore((ref) async {
          Levit.put(() => 'dep', tag: 't');
          expect(ref.find<String>(tag: 't'), 'dep');

          Levit.lazyPutAsync(() async => 'async_dep', tag: 'at');
          final val = await ref.findAsync<String>(tag: 'at');
          expect(val, 'async_dep');

          return 'ok';
        });
        await state.find();
      });

      test('findStore delegates to store lookup in same scope', () {
        final base = LevitStore((_) => 123);

        final outer = LevitStore<int>((ref) {
          return ref.findStore<int>(base);
        });

        expect(outer.find(), 123);
      });

      test('bindExisting delegates to the owning store scope', () {
        final implementation = _Implementation();
        final state = LevitStore<_Port>((ref) {
          ref.put<_Implementation>(() => implementation);
          ref.alias<_Port, _Implementation>();
          return ref.find<_Port>();
        });

        expect(state.find(), same(implementation));
      });

      test('onDispose failures are aggregated', () async {
        final state = LevitStore((ref) {
          ref.onDispose(() => throw Exception('dispose error'));
          return 'ok';
        });
        state.find();
        await expectLater(
          Levit.reset(force: true),
          throwsA(isA<LevitDisposalException>()),
        );
      });

      test('LxReactive fluent API: named, ownedBy, sensitive constructor flag',
          () {
        final r = LxVar(0, isSensitive: true).named('my_lx').ownedBy('owner_1');
        expect(r.name, 'my_lx');
        expect(r.ownerId, 'owner_1');
        expect(r.isSensitive, true);
      });

      test('_levitDisposeItem handles LevitScopeDisposable', () async {
        final mock = _MockScopeDisposable();
        // Test via Levit.delete
        Levit.put(() => mock);
        expect(mock.closed, false);
        await Levit.delete<_MockScopeDisposable>(force: true);
        expect(mock.closed, true);

        // Directly test via own to hit L280 specifically via _levitDisposeItem
        final mock2 = _MockScopeDisposable();
        final store = LevitStore((ref) {
          ref.own(mock2);
          return 'ok';
        });
        store.find();
        expect(mock2.closed, false);
        await store.delete(force: true);
        expect(mock2.closed, true);
      });
    });
  });

  group('levit state', () {
    group('LevitStore', () {
      test('standard functional state resolution', () {
        final counter = LevitStore((ref) {
          final count = ref.own(0.lx);
          return count;
        });

        final result = counter.find();
        expect(result.value, 0);

        result.value++;
        expect(counter.find().value, 1);
      });

      test('scoped safety (isolation)', () {
        final counter = LevitStore((ref) {
          return 0.lx;
        });

        final root = LevitScope.root();
        final scopeA = root.createScope('A');
        final scopeB = root.createScope('B');

        final valA = counter.findIn(scopeA);
        final valB = counter.findIn(scopeB);

        expect(
          valA,
          isNot(same(valB)),
          reason: 'State instances must be isolated per scope',
        );

        valA.value = 10;
        valB.value = 20;

        expect(counter.findIn(scopeA).value, 10);
        expect(counter.findIn(scopeB).value, 20);
      });

      test('own in functional state', () async {
        var disposed = false;
        final state = LevitStore((ref) {
          ref.onDispose(() => disposed = true);
          return 'test';
        });

        final root = LevitScope.root();
        state.findIn(root);
        expect(disposed, false);

        await root.dispose();
        expect(disposed, true);
      });

      test('async state resolution', () async {
        final asyncState = LevitStore.async((ref) async {
          await Future.delayed(Duration(milliseconds: 10));
          return 'resolved';
        });

        expect(await asyncState.find(), 'resolved');
      });

      test('find state by key in Levit.find', () {
        final state = LevitStore((ref) => 'hello');

        expect(state.find(), 'hello');
      });
    });
  });

  group('local store contract', () {
    test('inherit by default and explicitly create local state', () async {
      final parent = LevitScope.root();
      final child = parent.createScope('child');
      final store = LevitStore((ref) => ref.own(0.lx));
      final shared = store.findIn(parent);
      expect(store.findIn(child), same(shared));
      final local = store.findIn(child, localOnly: true);
      expect(local, isNot(same(shared)));
      await child.run(() async {
        expect(store.find(localOnly: true), same(local));
      });
      await child.dispose();
      expect(local.isDisposed, isTrue);
      expect(shared.isDisposed, isFalse);
      await parent.dispose();
    });

    test('concurrent local async store reads share initialization', () async {
      final parent = LevitScope.root();
      final child = parent.createScope('child');
      var creations = 0;
      final gate = Completer<void>();
      final store = LevitStore.async((ref) async {
        creations++;
        await gate.future;
        return Object();
      });
      final shared = store.findIn(parent);
      final first = store.findIn(child, localOnly: true);
      final second = store.findIn(child, localOnly: true);
      gate.complete();
      expect(await first, same(await second));
      expect(await first, isNot(same(await shared)));
      expect(creations, 2);
      await child.run(() async {
        expect(await store.find(localOnly: true), same(await first));
      });
      await child.dispose();
      await parent.dispose();
    });

    test('store refs forward local lookup options', () async {
      final parent = LevitScope.root();
      final child = parent.createScope('child');
      final value = LevitStore((ref) => Object());
      final asyncValue = LevitStore.async((ref) async => Object());
      final shared = value.findIn(parent);
      final sharedAsync = await asyncValue.findIn(parent);
      final recipe = LevitStore.async((ref) async {
        final local = ref.findStore(value, localOnly: true);
        expect(ref.findStore(value, localOnly: true), same(local));
        expect(local, isNot(same(shared)));
        expect(
          await ref.findStoreAsync(asyncValue, localOnly: true),
          isNot(same(sharedAsync)),
        );
        return local;
      });
      await recipe.findIn(child);
      await child.dispose();
      await parent.dispose();
    });
  });

  group('named store and scope lookup', () {
    group('Named LevitStore and scope lookup ergonomics', () {
      test(
        'named stores format toString and scope keys while keeping variant tags opaque',
        () async {
          final testScope = LevitTestScope(name: 'named_stores');
          addTearDown(testScope.dispose);

          final unnamed = LevitStore<int>((_) => 1);
          final named = LevitStore<int>((_) => 2, name: 'counter');
          final unnamedAsync = LevitStore.async<String>((_) async => 'a');
          final namedAsync = LevitStore.async<String>(
            (_) async => 'b',
            name: 'profile',
          );

          expect(unnamed.name, isNull);
          expect(unnamed.toString(), startsWith('LevitStore<int>(id: '));
          expect(named.name, 'counter');
          expect(named.toString(), 'LevitStore<int>(counter)');

          expect(unnamedAsync.name, isNull);
          expect(
            unnamedAsync.toString(),
            startsWith('LevitAsyncStore<String>(id: '),
          );
          expect(namedAsync.name, 'profile');
          expect(namedAsync.toString(), 'LevitAsyncStore<String>(profile)');

          expect(testScope.scope.findStore(named), 2);
          expect(testScope.scope.findStore(named, tag: 'secret-variant'), 2);
          expect(await testScope.scope.findStoreAsync(namedAsync), 'b');

          final keys = testScope.scope.registeredKeys.join(',');
          expect(keys, contains('store:counter#'));
          expect(keys, contains('store:profile#'));
          expect(keys, isNot(contains('secret-variant')));
        },
      );

      test(
        'LevitTestScope forwards DI registration, resolution, and store lookup shortcuts',
        () async {
          final testScope = LevitTestScope(name: 'test_scope_shortcuts');
          addTearDown(testScope.dispose);

          final counterStore = LevitStore<LxInt>(
            (_) => 5.lx,
            name: 'counterStore',
          );
          final greetingStore = LevitStore.async<String>(
            (_) async => 'hi',
            name: 'greetingStore',
          );

          expect(testScope.findOrNull<int>(), isNull);
          expect(await testScope.findOrNullAsync<double>(), isNull);

          expect(testScope.put<int>(() => 42), 42);
          expect(testScope.find<int>(), 42);
          expect(testScope.findOrNull<int>(), 42);

          var lazyBuilds = 0;
          testScope.lazyPut<String>(() {
            lazyBuilds++;
            return 'lazy-$lazyBuilds';
          });
          expect(lazyBuilds, 0);
          expect(testScope.find<String>(), 'lazy-1');
          expect(lazyBuilds, 1);

          testScope.lazyPutAsync<double>(() async => 3.5);
          expect(await testScope.findAsync<double>(), 3.5);
          expect(await testScope.findOrNullAsync<double>(), 3.5);

          expect(testScope.findStore(counterStore)(), 5);
          expect(await testScope.findStoreAsync(greetingStore), 'hi');
        },
      );
    });
  });

  group('state comprehensive lookup', () {
    group('Store resolution, ownership, and disposal', () {
      setUp(() {
        Levit.enableAutoLinking();
      });

      tearDown(() async {
        Levit.disableAutoLinking();
        await Levit.reset(force: true);
      });

      test(
        'store builders resolve synchronous and asynchronous dependencies',
        () async {
          final state = LevitStore<String>((ref) {
            // ref.scope coverage
            expect(ref.scope, isNotNull);

            // ref.find and findAsync coverage
            Levit.put(() => 'dep', tag: 'd');
            expect(ref.find<String>(tag: 'd'), 'dep');

            return 'ok';
          });

          expect(state.find(), 'ok');
          expect(state.toString(), contains('LevitStore'));

          final asyncState = LevitStore.async((ref) async {
            await Future.delayed(Duration(milliseconds: 5));
            Levit.lazyPutAsync(() async => 'async_dep', tag: 'ad');
            return await ref.findAsync<String>(tag: 'ad');
          });

          expect(await asyncState.find(), 'async_dep');
          expect(asyncState.toString(), contains('LevitAsyncStore'));
        },
      );

      test(
        'lookups distinguish missing dependencies and instantiated stores',
        () async {
          // findOrNull
          Levit.put(() => 'val', tag: 'val_tag');
          expect(Levit.findOrNull<String>(tag: 'val_tag'), 'val');
          expect(Levit.findOrNull<String>(tag: 'missing'), isNull);

          // findAsync
          Levit.lazyPutAsync(() async => 'a_val', tag: 'a_val_tag');
          expect(await Levit.findAsync<String>(tag: 'a_val_tag'), 'a_val');

          // findOrNullAsync
          expect(
              await Levit.findOrNullAsync<String>(tag: 'a_val_tag'), 'a_val');
          expect(
            await Levit.findOrNullAsync<String>(tag: 'missing_async'),
            isNull,
          );

          // isRegistered and isInstantiated for LevitStore
          // Hit lines 172 and 181
          final state = LevitStore<String>((ref) => 'val');
          state.find();
          state.find(tag: 'provider_test');
          expect(
            state.isRegisteredIn(Ls.currentScope, tag: 'provider_test'),
            true,
          );
          expect(
            state.isInstantiatedIn(Ls.currentScope, tag: 'provider_test'),
            true,
          );

          // delete
          expect(await state.delete(), true);
          expect(await state.delete(), false); // Already deleted
        },
      );

      test('store reactives receive an owner ID independent of the tag', () {
        final state = LevitStore<LxVar<int>>((ref) {
          final v = 0.lx;
          return v;
        });

        final v = state.find(tag: 'tag1');
        expect(v.ownerId, startsWith('${Ls.currentScope.id}:'));
        expect(v.ownerId, isNot(contains('tag1')));
      });

      test('reset reports failures from store disposal callbacks', () async {
        final state = LevitStore((ref) {
          ref.onDispose(() => throw Exception('onDispose error'));
          return 'test';
        });
        state.find();
        await expectLater(
          Levit.reset(force: true),
          throwsA(isA<LevitDisposalException>()),
        );
      });

      test(
        'store lookups share an instance and deletion is idempotent',
        () async {
          final state = LevitStore((ref) => 'test');
          expect(state.find(), 'test');

          // delete extension
          expect(await state.delete(), true);
          expect(await state.delete(), false);
        },
      );

      test('nested registrations assign owners to their reactives', () {
        Levit.put(() {
          final _ = 0.lx;

          Levit.put(() {
            final innerVar = 1.lx;
            expect(innerVar.ownerId, isNotNull);
            return 'inner';
          }, tag: 'inner');

          return 'outer';
        }, tag: 'outer');
      });
    });
  });
}
