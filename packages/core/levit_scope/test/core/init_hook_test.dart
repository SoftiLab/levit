import 'package:test/test.dart';
import 'package:levit_scope/levit_scope.dart';
import 'package:levit_scope/spi.dart';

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

void main() {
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
      scope.lazyPut(() => service, isFactory: true);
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
