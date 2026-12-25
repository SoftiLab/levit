import 'dart:async';

import 'package:levit_dart_core/levit_testing.dart';
import 'package:test/test.dart';

class _Reader extends LevitController {
  _Reader(this.input);
  final LevitAsyncStore<int> input;
  late final Future<int> ready;

  @override
  void onInit() {
    super.onInit();
    ready = input.find();
  }
}

void main() {
  group('levit async store contract', () {
    group('LevitAsyncStore contract', () {
      tearDown(() async {
        await Levit.reset(force: true);
      });

      test('find APIs expose single-await Future<T> semantics', () async {
        final scope = LevitScope.root('single_await_scope');
        final store = LevitStore.async((_) async => 7);

        final Future<int> fromFind = store.find();
        final Future<int> fromFindIn = store.findIn(scope);

        expect(await fromFind, 7);
        expect(await fromFindIn, 7);
      });

      test('concurrent lookups in same scope run builder once', () async {
        final scope = LevitScope.root('concurrency_scope');
        int buildCount = 0;

        final store = LevitStore.async((_) async {
          buildCount++;
          await Future.delayed(const Duration(milliseconds: 5));
          return 'ok';
        });

        final results = await Future.wait([
          store.findIn(scope),
          store.findIn(scope),
          store.findIn(scope),
        ]);

        expect(results, ['ok', 'ok', 'ok']);
        expect(buildCount, 1);
      });

      test('concurrent lookups share a failure and the next lookup retries',
          () async {
        final scope = LevitScope.root('failure_scope');
        final released = <int>[];
        var buildCount = 0;
        final store = LevitStore.async((ref) async {
          final attempt = ++buildCount;
          ref.onDispose(() => released.add(attempt));
          await Future<void>.delayed(Duration.zero);
          if (attempt == 1) throw StateError('offline');
          return attempt;
        });

        final first = store.findIn(scope);
        final second = store.findIn(scope);
        await expectLater(first, throwsStateError);
        await expectLater(second, throwsStateError);
        expect(buildCount, 1);

        expect(await store.findIn(scope), 2);
        expect(await store.findIn(scope), 2);
        expect(buildCount, 2);
        expect(released, [1], reason: 'only the failed attempt is released');

        await scope.dispose();
        expect(released, [1, 2]);
      });

      test('a build that fails while its scope closes is not retried',
          () async {
        final scope = LevitScope.root('closing_scope');
        final gate = Completer<int>();
        var buildCount = 0;
        final store = LevitStore.async((_) {
          buildCount++;
          return gate.future;
        });
        final pending = expectLater(store.findIn(scope), throwsStateError);
        final closing = scope.dispose();
        gate.completeError(StateError('late'));
        await pending;
        await closing;
        expect(buildCount, 1);
      });

      test(
        'isRegistered/isInstantiated and delete helpers delegate to inner store',
        () async {
          final scope = LevitScope.root('introspection_scope');
          final store = LevitStore.async((_) async => 7);

          expect(store.isRegisteredIn(scope), isFalse);
          expect(store.isInstantiatedIn(scope), isFalse);

          expect(await store.findIn(scope), 7);
          expect(store.isRegisteredIn(scope), isTrue);
          expect(store.isInstantiatedIn(scope), isTrue);

          await scope.run(() async {
            // Covers LevitAsyncStore.delete() which relies on Ls.currentScope.
            expect(await store.delete(force: true), isTrue);
          });

          expect(store.isRegisteredIn(scope), isFalse);
          expect(store.isInstantiatedIn(scope), isFalse);
        },
      );
    });
  });

  group('async store failure lifo disposal', () {
    test(
        'failing LevitAsyncStore disposes ref.own(reactive) once in LIFO order with custom disposer',
        () async {
      final scope = Levit.createScope('async-store-lifo');
      final order = <String>[];
      var reactiveClosed = false;

      final store = LevitStore.async<int>((ref) async {
        final rx = ref.own(
          LxVar<int>(1),
          dispose: (value) async {
            order.add('custom-rx-was-disposed:${value.isDisposed}');
            await value.close();
            reactiveClosed = true;
          },
        );
        ref.own(Object(), dispose: (_) => order.add('second-resource'));
        await Future<void>.delayed(Duration.zero);
        expect(rx.value, 1);
        throw StateError('async-build-failed');
      });

      await expectLater(store.findIn(scope), throwsStateError);
      await scope.waitForInitialization();

      expect(reactiveClosed, isTrue);
      expect(order, ['second-resource', 'custom-rx-was-disposed:false']);

      await scope.dispose();
    });
  });

  group('store identity override', () {
    setUp(Levit.enableAutoLinking);

    test(
      'definition identity survives shared tags and covariant observation',
      () async {
        final scope = LevitScope.root();
        var builds = 0;
        final first = LevitStore<int>((_) {
          builds++;
          return 1;
        });
        final second = LevitStore<int>((_) => 2);
        final LevitStore<num> widened = first;
        expect(first.findIn(scope, tag: 'shared'), 1);
        expect(second.findIn(scope, tag: 'shared'), 2);
        expect(widened.findIn(scope, tag: 'shared'), 1);
        expect(builds, 1);
        expect(scope.registeredCount, 2);
        await scope.dispose();
      },
    );

    test(
      'sync and async overrides are local recipes owned by receiving scopes',
      () async {
        final store = LevitStore((ref) => ref.own(1.lx));
        final asyncStore = LevitAsyncStore((ref) async => ref.own(2.lx));
        final parent = LevitScope.root();
        final original = store.findIn(parent);
        final child = parent.createScope('child');
        child.applyOverrides([
          store.overrideWith((ref) => ref.own(10.lx)),
          asyncStore.overrideWith((ref) async => ref.own(20.lx)),
        ]);
        final overridden = store.findIn(child);
        final asyncOverridden = await asyncStore.findIn(child);
        expect(overridden.value, 10);
        expect(asyncOverridden.value, 20);
        expect(store.findIn(parent), same(original));
        final sibling = parent.createScope('sibling');
        expect(store.findIn(sibling), same(original));
        final local = store.findIn(sibling, localOnly: true);
        expect(local, isNot(same(original)));
        expect(() => child.overrideStore(store, (_) => 9.lx), throwsStateError);
        await child.dispose();
        expect(overridden.isDisposed, isTrue);
        expect(asyncOverridden.isDisposed, isTrue);
        expect(original.isDisposed, isFalse);
        await parent.dispose();
        expect(local.isDisposed, isTrue);
      },
    );

    test(
      'ref typed lookups preserve variants and local inheritance choices',
      () async {
        final scope = LevitScope.root();
        final a = LevitStore((_) => Object());
        final b = LevitAsyncStore((_) async => Object());
        final ancestor = a.findIn(scope);
        final child = scope.createScope('child');
        final combined = LevitAsyncStore(
          (ref) async => (
            ref.findStore(a),
            ref.findStore(a, localOnly: true),
            await ref.findAsyncStore(b, tag: 'variant', localOnly: true),
          ),
        );
        final values = await combined.findIn(child);
        expect(values.$1, same(ancestor));
        expect(values.$2, isNot(same(ancestor)));
        expect(values.$3, same(await b.findIn(child, tag: 'variant')));
        await scope.dispose();
      },
    );

    test(
      'test harness waits for real completion and reports teardown failure',
      () async {
        final gate = Completer<void>();
        final harness = LevitTestScope();
        final store = LevitStore((ref) {
          ref.onDispose(() => gate.future);
          return 1;
        });
        harness.run(() => store.find());
        var done = false;
        final closing = harness.close().then((_) => done = true);
        await Future<void>.delayed(Duration.zero);
        expect(done, isFalse);
        gate.complete();
        await closing;
        expect(harness.scope.isDisposed, isTrue);
        final broken = LevitTestScope();
        final failure = LevitStore((ref) {
          ref.onDispose(() => throw StateError('cleanup'));
          return 1;
        });
        failure.findIn(broken.scope);
        await expectLater(broken.close(), throwsA(isA<LevitTestException>()));
      },
    );
  });

  group('store initialization lifetime', () {
    const limit = Duration(seconds: 3);
    for (final concurrent in [false, true]) {
      test(
          'circular async stores fail and allow teardown with ${concurrent ? "independent" : "nested"} starts',
          () async {
        final scope = Levit.createScope('lookup');
        final ready = Completer<void>();
        late final LevitAsyncStore<int> first, second;
        first = LevitStore.async((ref) async {
          await ready.future;
          return 1 + await ref.findAsyncStore(second);
        });
        second = LevitStore.async((ref) async {
          await ready.future;
          return ref.findAsyncStore(first);
        });
        final lookups = [
          scope.findAsyncStore(first),
          if (concurrent) scope.findAsyncStore(second)
        ];
        ready.complete();
        await expectLater(
            Future.wait(lookups).timeout(limit), throwsStateError);
        await scope.dispose().timeout(limit);
      });
    }

    test('circular store reads through controller initialization fail promptly',
        () async {
      final scope = Levit.createScope('nested');
      late final LevitAsyncStore<int> first, second;
      first = LevitStore.async((ref) async {
        return ref.put(() => _Reader(second)).ready;
      });
      second = LevitStore.async((ref) async {
        await Future<void>.value();
        return ref.findAsyncStore(first);
      });
      await expectLater(
          scope.findAsyncStore(first).timeout(limit), throwsStateError);
      await scope.dispose().timeout(limit);
    });

    test('independent builders can await a shared pending store', () async {
      final scope = Levit.createScope('shared');
      final ready = Completer<int>();
      final shared = LevitStore.async((_) => ready.future);
      final readers = List.generate(2,
          (_) => LevitStore.async((ref) async => ref.findAsyncStore(shared)));
      final results =
          Future.wait(readers.map((store) => scope.findAsyncStore(store)));
      ready.complete(42);
      expect(await results, [42, 42]);
      await scope.dispose();
    });

    test(
        'scope waits for failed store cleanup in reverse order and reports cleanup errors',
        () async {
      final scope = Levit.createScope('rollback');
      final gate = Completer<void>();
      final calls = <int>[];
      final buildError = StateError('build');
      final cleanupError = StateError('release');
      final store = LevitStore<int>((ref) {
        ref.onDispose(() {
          calls.add(1);
        });
        ref.onDispose(() async {
          await gate.future;
          calls.add(2);
          throw cleanupError;
        });
        throw buildError;
      });
      expect(() => scope.findStore(store), throwsA(same(buildError)));
      var done = false;
      final closing = expectLater(
          scope.dispose().whenComplete(() => done = true),
          throwsA(
            isA<LevitDisposalException>().having(
                (error) => error.failures.single.error,
                'error',
                same(cleanupError)),
          ));
      await Future<void>.delayed(Duration.zero);
      expect(done, isFalse);
      expect(calls, isEmpty);
      gate.complete();
      await closing.timeout(limit);
      expect(calls, [2, 1]);
    });
  });

  group('store teardown order', () {
    test('a store closes before the stores and services its builder used',
        () async {
      final scope = Levit.createScope('order');
      final closed = <String>[];
      LevitStore<String> track(String name, void Function(LevitRef ref) use) =>
          LevitStore((ref) {
            use(ref);
            ref.onDispose(() => closed.add(name));
            return name;
          });
      final database = track('database', (_) {});
      final repository = track('repository', (ref) => ref.findStore(database));
      final session = LevitStore.async((ref) async {
        await Future<void>.delayed(Duration.zero);
        ref.findStore(repository);
        ref.onDispose(() => closed.add('session'));
        return 1;
      });

      await scope.findAsyncStore(session);
      await scope.dispose();

      expect(closed, ['session', 'repository', 'database']);
    });
  });

  group('sync store failure retry', () {
    test(
        'immediate synchronous retry after LevitStore builder failure succeeds',
        () async {
      final scope = Levit.createScope('store-retry');
      var attempts = 0;
      var cleanedFirst = false;

      final store = LevitStore<int>((ref) {
        attempts++;
        if (attempts == 1) {
          ref.onDispose(() => cleanedFirst = true);
          throw StateError('transient-build-error');
        }
        return 42;
      });

      expect(() => store.findIn(scope), throwsStateError);
      // Immediate synchronous retry without awaiting microtasks must succeed.
      expect(store.findIn(scope), 42);
      expect(attempts, 2);

      await scope.dispose();
      expect(cleanedFirst, isTrue);
    });
  });
}
