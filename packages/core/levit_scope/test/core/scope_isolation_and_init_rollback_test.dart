import 'dart:async';

import 'package:levit_scope/levit_scope.dart';
import 'package:levit_scope/spi.dart';
import 'package:test/test.dart';

class _ThrowingInitService implements LevitScopeDisposable {
  _ThrowingInitService({this.throwOnAttach = false});

  final bool throwOnAttach;
  bool disposed = false;

  @override
  void onInit() {
    if (!throwOnAttach) throw StateError('onInit failed');
  }

  @override
  void didAttachToScope(LevitScope scope, {String? key}) {
    if (throwOnAttach) throw StateError('didAttachToScope failed');
  }

  @override
  void onClose() {
    disposed = true;
  }
}

class _CountingScopeMiddleware extends LevitScopeMiddleware {
  int registerCount = 0;
  int deleteCount = 0;
  void Function()? onRegisterCallback;

  @override
  void onDependencyRegister(
    int scopeId,
    String scopeName,
    String key,
    LevitDependency info, {
    required String source,
    int? parentScopeId,
  }) {
    registerCount++;
    onRegisterCallback?.call();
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
    deleteCount++;
  }
}

void main() {
  test(
    'nested runZoned inside runSyncWithScope preserves bridged child scope under parentScope.run',
    () async {
      final parentScope = LevitScope.root('parent');
      final childScope = parentScope.createScope('child');
      final otherScope = LevitScope.root('other');
      parentScope.put(() => 'from-parent');
      childScope.put(() => 'from-child');
      otherScope.put(() => 'from-other');

      late LevitScope insideNestedRunZoned;
      late LevitScope insideOtherRun;
      late String resolvedInsideNested;

      parentScope.run(() {
        LsSpi.runSyncWithScope(childScope, () {
          runZoned(() {
            insideNestedRunZoned = Ls.currentScope;
            resolvedInsideNested = Ls.find<String>();
          });
          otherScope.run(() {
            insideOtherRun = Ls.currentScope;
          });
        });
      });

      expect(insideNestedRunZoned, same(childScope));
      expect(resolvedInsideNested, 'from-child');
      expect(insideOtherRun, same(otherScope));

      await otherScope.dispose();
      await parentScope.dispose();
    },
  );

  test(
    'put, lazyPut, and lazyPutAsync roll back registration and dispose instance when initialization throws',
    () async {
      final scope = LevitScope.root('rollback');
      late _ThrowingInitService putInstance;
      expect(
        () => scope.put<_ThrowingInitService>(() {
          putInstance = _ThrowingInitService();
          return putInstance;
        }),
        throwsStateError,
      );
      expect(scope.isRegisteredLocally<_ThrowingInitService>(), isFalse);
      expect(putInstance.disposed, isTrue);

      late _ThrowingInitService lazyInstance;
      scope.lazyPut<_ThrowingInitService>(() {
        lazyInstance = _ThrowingInitService(throwOnAttach: true);
        return lazyInstance;
      });
      expect(() => scope.find<_ThrowingInitService>(), throwsStateError);
      expect(scope.isInstantiated<_ThrowingInitService>(), isFalse);
      expect(lazyInstance.disposed, isTrue);

      late _ThrowingInitService asyncInstance;
      scope.lazyPutAsync<_ThrowingInitService>(() async {
        asyncInstance = _ThrowingInitService();
        return asyncInstance;
      }, tag: 'async');
      await expectLater(
        scope.findAsync<_ThrowingInitService>(tag: 'async'),
        throwsStateError,
      );
      expect(
        scope.isInstantiated<_ThrowingInitService>(tag: 'async'),
        isFalse,
      );
      expect(asyncInstance.disposed, isTrue);

      await scope.dispose();
    },
  );

  test(
    'nullable lazyPut and lazyPutAsync cache null as an instantiated singleton',
    () async {
      final scope = LevitScope.root('nullable');
      var syncCalls = 0;
      scope.lazyPut<String?>(() {
        syncCalls++;
        return null;
      });
      expect(scope.find<String?>(), isNull);
      expect(scope.find<String?>(), isNull);
      expect(syncCalls, 1);
      expect(scope.isInstantiated<String?>(), isTrue);

      var taggedCalls = 0;
      scope.lazyPut<String?>(() {
        taggedCalls++;
        return null;
      }, tag: 't');
      expect(scope.find<String?>(tag: 't'), isNull);
      expect(scope.find<String?>(tag: 't'), isNull);
      expect(taggedCalls, 1);

      var asyncCalls = 0;
      scope.lazyPutAsync<int?>(() async {
        asyncCalls++;
        return null;
      });
      expect(await scope.findAsync<int?>(), isNull);
      expect(await scope.findAsync<int?>(), isNull);
      expect(asyncCalls, 1);
      expect(scope.isInstantiated<int?>(), isTrue);

      await scope.dispose();
    },
  );

  test(
    'lazyPut and lazyPutAsync reject overwriting permanent uninstantiated registrations and notify delete on replacement',
    () async {
      final mw = _CountingScopeMiddleware();
      LevitScope.addMiddleware(mw);
      addTearDown(() => LevitScope.removeMiddleware(mw));

      final scope = LevitScope.root('permanent_guard');
      scope.lazyPut<int>(() => 1, tag: 'perm', permanent: true);
      expect(() => scope.lazyPut<int>(() => 2, tag: 'perm'), throwsStateError);

      scope.lazyPutAsync<String>(() async => 'a',
          tag: 'async_perm', permanent: true);
      expect(
        () => scope.lazyPutAsync<String>(() async => 'b', tag: 'async_perm'),
        throwsStateError,
      );

      scope.lazyPut<double>(() => 1.0);
      scope.lazyPut<double>(() => 2.0);
      scope.lazyPutAsync<double>(() async => 3.0, tag: 'async_rep');
      scope.lazyPutAsync<double>(() async => 4.0, tag: 'async_rep');
      expect(mw.deleteCount, 2);
      expect(scope.find<double>(), 2.0);
      expect(await scope.findAsync<double>(tag: 'async_rep'), 4.0);

      await scope.dispose();
    },
  );

  test(
    'scope middleware token replacement avoids duplication, clears sibling tokens, and iterates safely',
    () async {
      final mw1 = _CountingScopeMiddleware();
      final mw2 = _CountingScopeMiddleware();
      final mw3 = _CountingScopeMiddleware();
      LevitScope.addMiddleware(mw1, token: 's1');
      LevitScope.addMiddleware(mw1, token: 's1_alias');
      LevitScope.addMiddleware(mw2, token: 's2');
      addTearDown(() {
        LevitScope.removeMiddleware(mw1);
        LevitScope.removeMiddleware(mw2);
        LevitScope.removeMiddleware(mw3);
      });

      // Replacing one token of multi-tokenized mw1 with brand-new mw3 keeps mw1 and adds mw3.
      LevitScope.addMiddleware(mw3, token: 's1');
      LevitScope.removeMiddleware(mw3);
      LevitScope.addMiddleware(mw1, token: 's1');

      // Replacing s1 with already-registered mw2 keeps mw1 via s1_alias.
      LevitScope.addMiddleware(mw2, token: 's1');
      final scope = LevitScope.root('mw_tokens');
      scope.put(() => 1);
      expect(mw1.registerCount, 1);
      expect(mw2.registerCount, 1);

      // Replacing s1_alias removes mw1 and does not duplicate mw2.
      LevitScope.addMiddleware(mw2, token: 's1_alias');
      scope.put(() => 'two');
      expect(mw1.registerCount, 1);
      expect(mw2.registerCount, 2);

      // Removing s1 clears all sibling tokens for mw2.
      expect(LevitScope.removeMiddlewareByToken('s1'), isTrue);
      expect(LevitScope.containsMiddlewareToken('s2'), isFalse);
      expect(LevitScope.containsMiddlewareToken('s1_alias'), isFalse);

      // Re-entrant middleware removal inside onDependencyRegister iterates safely.
      mw1.onRegisterCallback = () => LevitScope.removeMiddleware(mw1);
      LevitScope.addMiddleware(mw1);
      LevitScope.addMiddleware(mw2);
      scope.put(() => true);
      expect(mw2.registerCount, 3);

      await scope.dispose();
    },
  );

  test(
    'forked child zone unary and binary callbacks preserve sync scope and closing-scope aborted init records async cleanup failure',
    () async {
      final scopeA = LevitScope.root('unary_binary_a')..put(() => 'A');
      final scopeB = LevitScope.root('unary_binary_b')..put(() => 'B');

      scopeA.run(() {
        final childZone = Zone.current.fork();
        expect(
            childZone.runUnary((int x) => '${Ls.find<String>()}:$x', 1), 'A:1');
        expect(
          childZone.runBinary(
              (int x, int y) => '${Ls.find<String>()}:${x + y}', 2, 3),
          'A:5',
        );
        // Crossing into scopeB's zone clears sync scopeA.
        late Zone zoneB;
        scopeB.run(() {
          zoneB = Zone.current;
        });
        expect(zoneB.runUnary((int x) => '${Ls.find<String>()}:$x', 7), 'B:7');
        expect(
          zoneB.runBinary(
              (int x, int y) => '${Ls.find<String>()}:${x + y}', 4, 5),
          'B:9',
        );
      });

      final closingScope = LevitScope.root('closing_abort');
      expect(
        () => closingScope.put<_FailingInitAndAsyncClose>(() {
          closingScope.requestCancel();
          return _FailingInitAndAsyncClose();
        }),
        throwsStateError,
      );
      await Future<void>.delayed(Duration.zero);
      await expectLater(
        closingScope.dispose(),
        throwsA(isA<LevitDisposalException>()),
      );

      await scopeA.dispose();
      await scopeB.dispose();
    },
  );
}

class _FailingInitAndAsyncClose extends LevitScopeDisposable {
  @override
  void onInit() => throw StateError('init boom');

  @override
  Future<void> onClose() async {
    await Future<void>.delayed(Duration.zero);
    throw StateError('aborted close boom');
  }
}
