import 'dart:async';

import 'package:levit_scope/levit_scope.dart';
import 'package:levit_scope/spi.dart';
import 'package:test/test.dart';

abstract class _Repo {}

class _HttpRepo implements _Repo, LevitDisposable {
  _HttpRepo(this.log);
  final List<String> log;

  @override
  void dispose() => log.add('repo');
}

class _Consumer implements LevitDisposable {
  _Consumer(this.repo, this.log);
  final _Repo repo;
  final List<String> log;

  @override
  void dispose() => log.add('consumer');
}

void main() {
  test('the runtime index preserves order and snapshots as bindings overlap',
      () {
    final index = LsIndex<String, int>();
    expect(index.snapshot(), isEmpty);
    index['a'] = 1;
    final first = index.snapshot();
    index['a'] = 2;
    index['b'] = 3;
    index['a'] = 4;
    expect(first, [1]);
    expect(index.entries.map((entry) => entry.key), ['a', 'b']);
    expect(index.length, 2);
    expect(index.values, [4, 3]);
    final both = index.snapshot();
    expect(index.remove('a'), 4);
    index['a'] = 5;
    expect(index.entries.map((entry) => entry.key), ['b', 'a']);
    expect(both, [4, 3]);
    index.clear();
    expect(index.isEmpty, isTrue);
    index['c'] = 6;
    expect(index.remove('missing'), isNull);
    expect(index.remove('c'), 6);
    expect(index.isEmpty, isTrue);
  });

  group('scope cache', () {
    group('Resolution caching across nested scopes', () {
      test('Correctly caches resolutions across deep nested scopes', () async {
        final root = LevitScope.root();
        final parent = root.createScope('parent');
        final child = parent.createScope('child');

        // 1. Register in Root
        root.put<String>(() => 'ROOT_VAL', tag: 'A');

        // 2. Resolve in Parent (Populates Parent's cache pointing to Root)
        expect(parent.find<String>(tag: 'A'), 'ROOT_VAL');

        // 3. Resolve in Child (Should access Parent's cache)
        // This hits the logic where Child looks up Parent, finds it in Parent's cache,
        // and then caches Parent locally.
        expect(child.find<String>(tag: 'A'), 'ROOT_VAL');

        // Clean up
        await root.reset(force: true);
      });
    });
  });

  group('scope cache concurrent', () {
    test('Cache Overwrite (Concurrent findAsync)', () async {
      final root = LevitScope.root();
      final child = root.createScope('child');
      root.lazyPutAsync<String>(() async {
        await Future.delayed(Duration(milliseconds: 10));
        return 'success';
      });
      final future1 = child.findAsync<String>();
      final future2 = child.findAsync<String>();
      final results = await Future.wait([future1, future2]);
      expect(results[0], 'success');
      expect(results[1], 'success');
    });
  });

  group('scope cache fallback', () {
    group('Ancestor resolution and implicit scope zones', () {
      test('empty borrowed scopes still enforce the ancestor lifetime',
          () async {
        final root = LevitScope.root();
        addTearDown(root.dispose);
        root.put(() => 'default');
        root.put(() => 'named', tag: 'name');
        root.alias<Object, String>(sourceTag: 'name', tag: 'alias');
        final middle = root.createScope('middle');
        final child = middle.createScope('child', ownedByParent: false);
        addTearDown(child.dispose);
        expect(child.find<String>(), 'default');
        expect(child.find<String>(tag: 'name'), 'named');
        expect(child.isRegistered<Object>(tag: 'alias'), isTrue);
        expect(await child.findAsync<Object>(tag: 'alias'), 'named');
        middle.put(() => 'local', tag: 'name');
        expect(child.find<String>(tag: 'name'), 'local');
        await middle.delete<String>(tag: 'name');
        expect(child.find<String>(tag: 'name'), 'named');
        await middle.dispose();
        expect(() => child.find<String>(), throwsStateError);
        expect(() => child.find<String>(tag: 'name'), throwsStateError);
        await expectLater(
            child.findAsync<Object>(tag: 'alias'), throwsStateError);
      });

      test(
        'find(type) throws after parent deletes previously resolved dependency',
        () async {
          final root = LevitScope.root('root_type_stale');
          root.put<String>(() => 'root');
          final child = root.createScope('child_type_stale');

          expect(child.find<String>(), 'root');
          await root.delete<String>();

          expect(() => child.find<String>(), throwsException);
        },
      );

      test(
        'find(tag) throws after parent deletes previously resolved dependency',
        () async {
          final root = LevitScope.root('root_tag_stale');
          root.put<String>(() => 'root', tag: 't');
          final child = root.createScope('child_tag_stale');

          expect(child.find<String>(tag: 't'), 'root');
          await root.delete<String>(tag: 't');

          expect(() => child.find<String>(tag: 't'), throwsException);
        },
      );

      test(
        'findOrNull(tag) returns parent value and returns null after parent deletion',
        () async {
          final root = LevitScope.root('root_or_null_stale');
          root.put<String>(() => 'root', tag: 't');
          final child = root.createScope('child_or_null_stale');

          expect(child.findOrNull<String>(tag: 't'), 'root');

          await root.delete<String>(tag: 't');

          expect(child.findOrNull<String>(tag: 't'), isNull);
        },
      );

      test(
        'findAsync(tag) propagates ancestor construction failure after replacement',
        () async {
          final root = LevitScope.root('root_async_stale');
          root.put<String>(() => 'root', tag: 't');
          final child = root.createScope('child_async_stale');

          expect(await child.findAsync<String>(tag: 't'), 'root');
          await root.delete<String>(tag: 't');
          root.lazyPutAsync<String>(
            () async => throw StateError('stale parent'),
            tag: 't',
          );

          await expectLater(
              child.findAsync<String>(tag: 't'), throwsStateError);
        },
      );

      test(
        'findOrNullAsync(tag) propagates ancestor failure after replacement',
        () async {
          final root = LevitScope.root('root_or_null_async_stale');
          root.put<String>(() => 'root', tag: 't');
          final child = root.createScope('child_or_null_async_stale');

          expect(await child.findOrNullAsync<String>(tag: 't'), 'root');
          await root.delete<String>(tag: 't');
          root.lazyPutAsync<String>(
            () async => throw StateError('stale parent'),
            tag: 't',
          );

          await expectLater(
            child.findOrNullAsync<String>(tag: 't'),
            throwsA(isA<StateError>()),
          );
        },
      );

      test(
        'Ls.currentScope resolves across run, runUnary, runBinary, and microtasks',
        () async {
          final scope = Ls.createScope('zone_handlers');
          try {
            final seen = <LevitScope>[];
            final microtaskDone = Completer<LevitScope>();
            scope.run(() {
              seen.add(Ls.currentScope);
              seen.add(Zone.current.runUnary((int _) => Ls.currentScope, 1));
              seen.add(
                Zone.current
                    .runBinary((int _, int __) => Ls.currentScope, 1, 2),
              );
              scheduleMicrotask(() => microtaskDone.complete(Ls.currentScope));
            });

            expect(seen, everyElement(same(scope)));
            expect(await microtaskDone.future, same(scope));
          } finally {
            await scope.dispose();
          }
        },
      );

      test(
        'Ls.currentScope resolves when LsSpi.zoneScopeKey is bound directly',
        () async {
          final scope = Ls.createScope('direct_zone_key');
          try {
            final resolved = runZoned(
              () => Ls.currentScope,
              zoneValues: {LsSpi.zoneScopeKey: scope},
            );
            expect(resolved, same(scope));
            expect(Ls.currentScope, isNot(same(scope)));
          } finally {
            await scope.dispose();
          }
        },
      );

      test(
        'LsSpi.runSyncWithScope nests cleanly with scope.run in both directions',
        () async {
          final scopeA = Ls.createScope('sync_scope_a');
          final scopeB = Ls.createScope('sync_scope_b');
          try {
            LsSpi.runSyncWithScope(scopeA, () {
              expect(Ls.currentScope, same(scopeA));
              scopeB.run(() {
                expect(Ls.currentScope, same(scopeB));
                LsSpi.runSyncWithScope(scopeA, () {
                  expect(Ls.currentScope, same(scopeA));
                });
                expect(Ls.currentScope, same(scopeB));
              });
              expect(Ls.currentScope, same(scopeA));
            });
          } finally {
            await scopeB.dispose();
            await scopeA.dispose();
          }
        },
      );

      test(
        'find resolves and caches an already-initialized lazyPutAsync singleton',
        () async {
          final scope = LevitScope.root('async_then_sync');
          scope.lazyPutAsync<String>(() async => 'ready');

          expect(await scope.findAsync<String>(), 'ready');
          expect(scope.find<String>(), 'ready');
          expect(scope.find<String>(), 'ready');
          await scope.dispose();
        },
      );
    });
  });

  group('scope cache flattening', () {
    test('Resolution cache flattening (4-level scope)', () {
      final root = LevitScope.root('root');
      final child1 = root.createScope('child1');
      final child2 = child1.createScope('child2');
      final child3 = child2.createScope('child3');

      root.put<int>(() => 42);

      expect(child1.find<int>(), 42);
      expect(child2.find<int>(), 42);
      expect(child3.find<int>(), 42);
    });
  });

  group('scope cache management', () {
    group('LevitScope Cache Management', () {
      test('clears resolution cache on delete and reset', () async {
        final root = LevitScope.root();
        final child = root.createScope('child');

        // Populate resolution cache by finding something in parent
        root.put(() => 42, tag: 'parent');
        child.find<int>(tag: 'parent');

        // Put something local so delete/reset has something to do and triggers the cache clearing logic
        child.put(() => 100, tag: 'local');
        expect(await child.delete<int>(tag: 'local'), true);

        // Repopulate resolution cache for reset test
        child.find<int>(tag: 'parent');

        // Put another local item for reset to process
        child.put(() => 200, tag: 'local2');
        await child.reset();

        expect(child.isRegisteredLocally<int>(tag: 'local2'), false);
      });
    });
  });

  group('scope cache overflow', () {
    test('Cache Overflow (Logic > 500 items)', () {
      final root = LevitScope.root();
      final child = root.createScope('child');
      for (var i = 0; i < 505; i++) {
        root.put(() => i, tag: '$i');
      }
      for (var i = 0; i < 505; i++) {
        expect(child.find<int>(tag: '$i'), i);
      }
    });
  });

  group('scope cache resolution', () {
    test('findOrNull and findAsync hit resolution cache', () async {
      final parent = LevitScope.root('parent');
      final child = parent.createScope('child');
      parent.put(() => 'parent_val');
      parent.lazyPutAsync(() async => 'parent_async_val');

      expect(child.findOrNull<String>(), 'parent_val');
      await child.findAsync<String>();

      expect(child.findOrNull<String>(), 'parent_val');
      expect(await child.findAsync<String>(), 'parent_val');
      expect(await child.findOrNullAsync<String>(), 'parent_val');
    });
  });

  group('cached alias teardown order', () {
    test(
        'cached tag-less alias lookup keeps dependency-aware LIFO teardown order',
        () async {
      final log = <String>[];
      final scope = LevitScope.root();

      // Consumer is registered before repo, but resolves repo through an alias.
      scope.lazyPut(() => _Consumer(scope.find<_Repo>(), log));
      scope.put(() => _HttpRepo(log));
      scope.alias<_Repo, _HttpRepo>();

      // Warm the tag-less alias cache before constructing consumer.
      expect(scope.find<_Repo>(), isA<_HttpRepo>());

      // Construct consumer while alias cache is warm.
      expect(scope.find<_Consumer>(), isA<_Consumer>());

      await scope.dispose();
      expect(log, ['consumer', 'repo']);
    });
  });
}
