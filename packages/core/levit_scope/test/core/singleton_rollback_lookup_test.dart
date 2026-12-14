import 'package:levit_scope/levit_scope.dart';
import 'package:test/test.dart';

abstract interface class _Port {}

class _Service extends LevitScopeDisposable implements _Port {
  _Service({this.initialize, this.attach, this.closeError});

  final void Function()? initialize;
  final void Function()? attach;
  final Object? closeError;
  int closes = 0;

  @override
  void onInit() => initialize?.call();

  @override
  void didAttachToScope(LevitScope scope, {String? key}) => attach?.call();

  @override
  void onClose() {
    closes++;
    if (closeError != null) throw closeError!;
  }
}

class _DeletionObserver extends LevitScopeMiddleware {
  _DeletionObserver(this.scope);

  final LevitScope scope;
  final observations = <(String, int)>[];
  final failure = StateError('observer');

  @override
  void onDependencyDelete(
      int scopeId, String scopeName, String key, LevitDependency info,
      {required String source, int? parentScopeId}) {
    observations.add((source, scope.registeredCount));
    if (observations.length == 1) throw failure;
  }
}

void main() {
  test('a failed singleton close preserves the hook error until teardown',
      () async {
    final scope = LevitScope.root();
    final hook = ArgumentError('setup');
    final close = StateError('close');
    final service = _Service(initialize: () => throw hook, closeError: close);
    expect(() => scope.put(() => service), throwsA(same(hook)));
    expect(scope.isRegistered<_Service>(), isFalse);
    await expectLater(
        scope.dispose(),
        throwsA(isA<LevitDisposalException>().having(
            (e) => e.failures.single.error, 'cleanup error', same(close))));
    expect(service.closes, 1);
  });

  for (final asyncBuilder in [false, true]) {
    for (final throughAlias in [false, true]) {
      final kind = asyncBuilder ? 'async' : 'sync';
      final key = throughAlias ? 'alias' : 'canonical key';
      test('$kind lazy retry via the $key rebuilds after a reentrant read',
          () async {
        final scope = LevitScope.root();
        addTearDown(scope.dispose);
        final child = scope.createScope('consumer');
        final failure = ArgumentError('setup');
        final created = <_Service>[];
        void readThenFail() {
          expect(child.find<_Service>(), same(created.single));
          expect(child.find<_Port>(), same(created.single));
          throw failure;
        }

        _Service build() {
          final service = created.isNotEmpty
              ? _Service()
              : throughAlias
                  ? _Service(attach: readThenFail)
                  : _Service(initialize: readThenFail);
          created.add(service);
          return service;
        }

        if (asyncBuilder) {
          scope.lazyPutAsync(() async => build());
        } else {
          scope.lazyPut(build);
        }
        scope.bindExisting<_Port, _Service>();
        if (asyncBuilder) {
          await expectLater(child.findAsync<_Port>(), throwsA(same(failure)));
          expect(() => child.find<_Service>(), throwsStateError);
          expect(() => child.find<_Port>(), throwsStateError);
        } else {
          expect(() => child.find<_Port>(), throwsA(same(failure)));
        }
        expect(created.single.closes, 1);
        expect(child.isRegistered<_Port>(), isTrue);
        expect(child.isInstantiated<_Port>(), isFalse);
        expect(scope.isInstantiated<_Service>(), isFalse);
        final _Port retry;
        if (asyncBuilder) {
          retry = throughAlias
              ? await child.findAsync<_Port>()
              : await child.findAsync<_Service>();
        } else {
          retry = throughAlias ? child.find<_Port>() : child.find<_Service>();
        }
        expect(created, hasLength(2));
        expect(retry, same(created.last));
        expect(child.find<_Service>(), same(retry));
        expect(child.find<_Port>(), same(retry));
        expect(child.isInstantiated<_Port>(), isTrue);
        expect(created.last.closes, 0);
        await scope.dispose();
        expect(created.map((service) => service.closes), [1, 1]);
      });
    }
  }

  test('tagged lazy rollback invalidates only aliases of the rejected key',
      () async {
    final scope = LevitScope.root();
    addTearDown(scope.dispose);
    final tag = Object();
    final otherTag = Object();
    final other = scope.put(_Service.new, tag: otherTag);
    final local = scope.put(_Service.new);
    final error = StateError('attach');
    var attempts = 0;
    scope.lazyPut(
        () => ++attempts == 1
            ? _Service(attach: () {
                scope.find<_Port>();
                throw error;
              })
            : _Service(),
        tag: tag);
    scope.bindExisting<_Port, _Service>(sourceTag: tag);
    scope.bindExisting<_Port, _Service>(sourceTag: tag, tag: 'second');
    scope.bindExisting<_Port, _Service>(sourceTag: otherTag, tag: 'other');
    await expectLater(
        scope.findAsync<_Service>(tag: tag), throwsA(same(error)));
    final retry = scope.find<_Port>();
    expect(attempts, 2);
    expect(scope.find<_Port>(tag: 'second'), same(retry));
    expect(scope.find<_Port>(tag: 'other'), same(other));
    expect(scope.find<_Service>(), same(local));
  });

  test('failed put retires every alias before notifying deletion observers',
      () async {
    final scope = LevitScope.root();
    final observer = _DeletionObserver(scope);
    LevitScope.addMiddleware(observer);
    addTearDown(() => LevitScope.removeMiddleware(observer));
    final error = ArgumentError('attach');
    final failed = _Service(attach: () {
      scope.bindExisting<_Port, _Service>();
      scope.bindExisting<_Port, _Service>(tag: 'second');
      scope.find<_Port>();
      throw error;
    });
    expect(() => scope.put(() => failed), throwsA(same(error)));
    expect(observer.observations, [('deleteAlias', 0), ('deleteAlias', 0)]);
    expect(failed.closes, 1);
    expect(scope.isRegisteredLocally<_Port>(), isFalse);
    expect(scope.isRegistered<_Port>(), isFalse);
    expect(scope.describe().registrations, isEmpty);
    scope.put(() => 42);
    expect(scope.findOrNull<_Port>(), isNull);
    expect(await scope.findOrNullAsync<_Port>(tag: 'second'), isNull);
    final next = scope.put(_Service.new);
    scope.bindExisting<_Port, _Service>();
    expect(scope.find<_Port>(), same(next));
    await expectLater(
        scope.dispose(),
        throwsA(isA<LevitDisposalException>().having(
            (e) => e.failures.single.error,
            'observer error',
            same(observer.failure))));
    expect(failed.closes, 1);
    expect(next.closes, 1);
  });
}
