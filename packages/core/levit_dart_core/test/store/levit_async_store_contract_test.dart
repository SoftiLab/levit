import 'dart:async';

import 'package:levit_dart_core/levit_dart_core.dart';
import 'package:test/test.dart';

void main() {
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

    test('a build that fails while its scope closes is not retried', () async {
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
}
