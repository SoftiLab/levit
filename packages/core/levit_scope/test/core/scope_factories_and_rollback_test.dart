import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:levit_scope/levit_scope.dart';
import 'package:levit_scope/spi.dart';
import 'package:test/test.dart';

class _Service extends LevitScopeDisposable {
  _Service({this.failure, this.failOnAttach = false, this.close});

  Object? failure;
  final bool failOnAttach;
  final FutureOr<void> Function()? close;
  int closes = 0;

  @override
  void onInit() {
    if (!failOnAttach && failure != null) throw failure!;
  }

  @override
  void didAttachToScope(LevitScope scope, {String? key}) {
    if (failOnAttach && failure != null) throw failure!;
  }

  @override
  FutureOr<void> onClose() {
    closes++;
    return close?.call();
  }
}

class _WorkingService extends _Service implements LevitDrainable {
  _WorkingService(Object failure, this.events, this.gate,
      {this.cancel, super.close})
      : super(failure: failure);

  final List<String> events;
  final Completer<void> gate;
  final void Function()? cancel;

  @override
  void requestCancel() {
    events.add('cancel');
    cancel?.call();
  }

  @override
  Future<void> drain() {
    events.add('drain');
    return gate.future;
  }
}

class _ReentrantService extends _Service implements LevitDrainable {
  _ReentrantService(Object failure, this.check, {required bool failOnAttach})
      : super(failure: failure, failOnAttach: failOnAttach, close: check);

  final Future<void> Function() check;

  @override
  void requestCancel() {}

  @override
  Future<void> drain() => check();
}

class _SelfRemovingService extends _Service {
  late Future<bool> deletion;

  @override
  void didAttachToScope(LevitScope scope, {String? key}) {
    deletion = scope.delete<_SelfRemovingService>();
    throw StateError('attach');
  }
}

abstract class _Port {}

class _Impl implements _Port, LevitDisposable {
  bool disposed = false;

  @override
  void dispose() => disposed = true;
}

class Resource extends LevitScopeDisposable {
  Resource(this.id, this.closed, {this.fail = false});
  final int id;
  final List<int> closed;
  final bool fail;
  @override
  void onClose() {
    closed.add(id);
    if (fail) throw StateError('close $id');
  }
}

class _DisposableItem implements LevitScopeDisposable {
  final bool failClose;
  bool closed = false;

  _DisposableItem({this.failClose = false});

  @override
  void onInit() {}

  @override
  void didAttachToScope(LevitScope scope, {String? key}) {}

  @override
  FutureOr<void> onClose() {
    closed = true;
    if (failClose) throw StateError('close failure');
  }
}

class _FactoryItem implements LevitDisposable, LevitDrainable {
  bool cancelled = false;
  bool disposed = false;

  @override
  void requestCancel() => cancelled = true;

  @override
  Future<void> drain() async {}

  @override
  void dispose() => disposed = true;
}

class _CapturingMiddleware extends LevitScopeMiddleware {
  late LevitDependency lastInfo;

  @override
  void onDependencyRegister(
    int scopeId,
    String scopeName,
    String key,
    LevitDependency info, {
    required String source,
    int? parentScopeId,
  }) {
    lastInfo = info;
  }
}

class _AbandonableStuckResource
    implements LevitDisposable, LevitDrainable, LevitDrainAbandonable {
  bool abandoned = false;
  bool disposed = false;

  @override
  void requestCancel() {}

  @override
  Future<void> drain() => Completer<void>().future;

  @override
  void markDrainAbandoned() => abandoned = true;

  @override
  void dispose() => disposed = true;
}

class _FailingOnInitItem extends _FactoryItem implements LevitScopeDisposable {
  @override
  void didAttachToScope(LevitScope scope, {String? key}) {}

  @override
  void onInit() => throw StateError('init-failed');

  @override
  void onClose() {
    super.dispose();
    throw StateError('rollback-cleanup-failed');
  }
}

abstract interface class _Port5 {}

class _Service5 extends LevitScopeDisposable implements _Port5 {
  _Service5({this.initialize, this.attach, this.closeError});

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

class _AsyncResource implements LevitDisposable {
  _AsyncResource(this.gate);

  final Completer<void> gate;
  bool disposed = false;

  @override
  Future<void> dispose() async {
    await gate.future;
    disposed = true;
  }
}

class _Resource {
  bool active = false;
  final release = Completer<void>();
  bool closed = false;
}

void main() {
  test('teardown still waits for cleanup adopted after the initial snapshot',
      () {
    final middleware = _CapturingMiddleware();
    LevitScope.addMiddleware(middleware);
    addTearDown(() => LevitScope.removeMiddleware(middleware));
    fakeAsync((clock) {
      const limit = Duration(milliseconds: 30);
      final scope = LevitScope.root()..drainTimeout = limit;
      final service = scope.put(() => _Service());
      final info = middleware.lastInfo;
      final initial = Completer<void>(), extra = Completer<void>();
      info.trackInitialization(initial.future);
      Object? failure;
      scope.dispose().catchError((Object error) {
        failure = error;
      });
      info.trackInitialization(extra.future);
      clock.elapse(limit);
      expect(service.closes, 0);
      clock.elapse(limit);
      expect(service.closes, 1);
      final failures = (failure as LevitDisposalException).failures;
      expect(failures.map((f) => f.resource), [scope, info]);
      expect(
          failures.map((f) => f.error), everyElement(isA<TimeoutException>()));
      initial.complete();
      extra.complete();
      clock.flushMicrotasks();
      expect(service.closes, 1);
    });
  });

  group('factory initialization rollback', () {
    for (final asyncBuilder in [false, true]) {
      test(
          'failed factory drain and close reject self-disposal, async builder $asyncBuilder',
          () async {
        final parent = LevitScope.root();
        final scope = parent.createScope('factory');
        final child = scope.createScope('consumer');
        final failure = StateError('setup');
        final gate = Completer<void>();
        final healthy = _Service();
        late Zone cleanupZone;
        var checked = 0;
        Future<void> check() async {
          await gate.future;
          cleanupZone = Zone.current;
          await expectLater(
              scope.delete<_Service>(tag: 'job'), throwsStateError);
          await expectLater(scope.reset(), throwsStateError);
          await expectLater(scope.releaseFactoryInstance(healthy, tag: 'job'),
              throwsStateError);
          expect(scope.dispose, throwsStateError);
          expect(parent.dispose, throwsStateError);
          await expectLater(scope.waitForInitialization(), throwsStateError);
          await child.waitForInitialization();
          await scope.runInitialization(() async {
            await expectLater(scope.waitForInitialization(), throwsStateError);
          });
          checked++;
        }

        final failed =
            _ReentrantService(failure, check, failOnAttach: asyncBuilder);
        var first = true;
        _Service build() {
          if (!first) return failed;
          first = false;
          return healthy;
        }

        if (asyncBuilder) {
          scope.putFactoryAsync(() async => build(), tag: 'job');
        } else {
          scope.putFactory(build, tag: 'job');
        }
        expect(await child.findAsync<_Service>(tag: 'job'), same(healthy));
        if (asyncBuilder) {
          await expectLater(
              child.findAsync<_Service>(tag: 'job'), throwsA(same(failure)));
        } else {
          expect(
              () => child.find<_Service>(tag: 'job'), throwsA(same(failure)));
        }
        expect(scope.describe().registrations.single.pendingInitializations, 1);
        final settling = scope.waitForInitialization();
        gate.complete();
        await settling.timeout(const Duration(seconds: 5));
        expect(checked, 2);
        expect(failed.closes, 1);
        expect(healthy.closes, 0);
        expect(scope.describe().registrations.single.pendingInitializations, 0);
        await cleanupZone.run(scope.waitForInitialization);
        expect(
            await cleanupZone
                .run(() => child.releaseFactoryInstance(healthy, tag: 'job')),
            isTrue);
        await parent.dispose();
        expect(healthy.closes, 1);
        expect(failed.closes, 1);
      });
    }

    test('an unhandled rollback self-disposal error reaches external teardown',
        () async {
      final scope = LevitScope.root();
      final error = ArgumentError('rejected');
      final service = _Service(failure: error, close: () => scope.reset());
      scope.putFactory(() => service);
      expect(() => scope.find<_Service>(), throwsA(same(error)));
      await expectLater(
          scope.dispose().timeout(const Duration(seconds: 5)),
          throwsA(isA<LevitDisposalException>().having(
              (e) => e.failures.single.error, 'cleanup error', isStateError)));
      expect(service.closes, 1);
    });

    for (final path in ['find', 'findAsync', 'async factory']) {
      for (final hook in ['onInit', 'didAttachToScope']) {
        test('$path rolls back each failed $hook and allows another lookup',
            () async {
          final parent = LevitScope.root();
          final child = parent.createScope('child');
          final error = StateError(hook);
          final instances = <_Service>[];
          _Service build() {
            final service = _Service(
              failure: instances.length < 3 ? error : null,
              failOnAttach: hook == 'didAttachToScope',
            );
            instances.add(service);
            return service;
          }

          if (path == 'async factory') {
            parent.putFactoryAsync(() async => build());
          } else {
            parent.putFactory(build);
          }
          for (var attempt = 0; attempt < 3; attempt++) {
            if (path == 'find') {
              expect(() => child.find<_Service>(), throwsA(same(error)));
            } else {
              await expectLater(
                  child.findAsync<_Service>(), throwsA(same(error)));
            }
            expect(instances.last.closes, 1);
            expect(parent.describe().registrations.single.ownedInstances, 0);
            expect(await child.releaseFactoryInstance(instances.last), isFalse);
          }
          await parent.waitForInitialization();
          expect(
              parent.describe().registrations.single.pendingInitializations, 0);
          expect(parent.isRegistered<_Service>(), isTrue);
          final healthy = await child.findAsync<_Service>();
          await child.dispose();
          expect(healthy.closes, 0);
          await parent.dispose();
          expect(instances.map((item) => item.closes), [1, 1, 1, 1]);
        });
      }
    }

    test('attachment cannot start a second teardown of its own failed result',
        () async {
      final scope = LevitScope.root();
      final service = _SelfRemovingService();
      scope.putFactory(() => service);
      expect(() => scope.find<_SelfRemovingService>(), throwsStateError);
      await expectLater(service.deletion, throwsStateError);
      await scope.waitForInitialization();
      expect(scope.isRegistered<_SelfRemovingService>(), isTrue);
      expect(service.closes, 1);
      await scope.dispose();
      expect(service.closes, 1);
    });

    test('a repeated factory result remains owned after a later hook throws',
        () async {
      final scope = LevitScope.root();
      final service = _Service();
      scope.putFactory(() => service);
      expect(scope.find<_Service>(), same(service));
      service.failure = StateError('duplicate');
      expect(() => scope.find<_Service>(), throwsStateError);
      await scope.waitForInitialization();
      expect(scope.describe().registrations.single.ownedInstances, 1);
      expect(service.closes, 0);
      await scope.dispose();
      expect(service.closes, 1);
    });

    for (final operation in ['delete', 'reset', 'dispose']) {
      test('$operation and settlement await cancellation, drain and close',
          () async {
        final scope = LevitScope.root();
        final events = <String>[];
        final drain = Completer<void>();
        final closing = Completer<void>();
        final close = Completer<void>();
        final error = StateError('hook');
        final service = _WorkingService(error, events, drain, close: () {
          events.add('close');
          closing.complete();
          return close.future;
        });
        scope.putFactoryAsync<_Service>(() async => service);
        await expectLater(scope.findAsync<_Service>(), throwsA(same(error)));
        expect(events, ['cancel', 'drain']);
        expect(() => scope.lazyPut(_Service.new), throwsStateError);
        expect(
            () => scope.lazyPutAsync(() async => _Service()), throwsStateError);
        var settled = false;
        var removed = false;
        final settling =
            scope.waitForInitialization().then((_) => settled = true);
        final Future<void> cleanup = switch (operation) {
          'delete' => scope.delete<_Service>(),
          'reset' => scope.reset(),
          _ => scope.dispose(),
        };
        final removing = cleanup.then((_) => removed = true);
        drain.complete();
        await closing.future;
        await Future<void>.delayed(Duration.zero);
        expect(settled, isFalse);
        expect(removed, isFalse);
        close.complete();
        await Future.wait([settling, removing]);
        await scope.dispose();
        expect(events, ['cancel', 'drain', 'close']);
        expect(service.closes, 1);
      });
    }

    test('rollback is pending before cancellation can start deletion',
        () async {
      final scope = LevitScope.root();
      final gate = Completer<void>();
      Future<bool>? deleting;
      final service = _WorkingService(StateError('hook'), [], gate,
          cancel: () => deleting = scope.delete<_Service>());
      scope.putFactory<_Service>(() => service);
      expect(() => scope.find<_Service>(), throwsStateError);
      expect(deleting, isNotNull);
      expect(() => scope.lazyPut(_Service.new), throwsStateError);
      gate.complete();
      expect(await deleting, isTrue);
      expect(service.closes, 1);
      await scope.dispose();
    });

    test('concurrent removal and disposal both observe a late rollback error',
        () async {
      final scope = LevitScope.root();
      final gate = Completer<void>();
      final failure = StateError('close');
      final service =
          _Service(failure: StateError('init'), close: () => gate.future);
      scope.putFactory(() => service);
      expect(() => scope.find<_Service>(), throwsStateError);
      final expected = throwsA(isA<LevitDisposalException>().having(
          (e) => e.failures.single.error, 'cleanup error', same(failure)));
      final deleting = expectLater(scope.delete<_Service>(), expected);
      final disposing = expectLater(scope.dispose(), expected);
      gate.completeError(failure);
      await Future.wait([deleting, disposing]);
      expect(service.closes, 1);
    });

    test('rollback failures reach teardown without affecting healthy releases',
        () async {
      final scope = LevitScope.root();
      final failure = StateError('init');
      final errors = [
        StateError('cancel'),
        StateError('drain'),
        StateError('close')
      ];
      final gate = Completer<void>();
      final failed = _WorkingService(failure, [], gate,
          cancel: () => throw errors[0], close: () => throw errors[2]);
      var attempts = 0;
      scope.putFactory<_Service>(() => ++attempts == 1 ? failed : _Service());
      expect(() => scope.find<_Service>(), throwsA(same(failure)));
      expect(scope.describe().registrations.single.ownedInstances, 0);
      gate.completeError(errors[1]);
      await scope.waitForInitialization();
      expect(failed.closes, 1);
      final healthy = scope.find<_Service>();
      expect(await scope.releaseFactoryInstance(healthy), isTrue);
      expect(healthy.closes, 1);
      expect(() => scope.lazyPut(_Service.new), throwsStateError);
      await expectLater(
          scope.dispose(),
          throwsA(isA<LevitDisposalException>().having(
              (e) => e.failures.map((f) => f.error), 'errors', errors)));
      expect(failed.closes, 1);
    });
  });

  test('sync and async registration preserve the same instantiated singleton',
      () async {
    final scope = LevitScope.root();
    addTearDown(scope.dispose);
    final original = scope.put(_Impl.new);
    scope.lazyPut(_Impl.new);
    final trigger = scope.lazyPutAsync(() async => _Impl());
    expect(await trigger(), same(original));
    expect(() => scope.putFactory(_Impl.new), throwsStateError);
    expect(() => scope.putFactoryAsync(() async => _Impl()), throwsStateError);
    expect(scope.find<_Impl>(), same(original));
  });

  group('factory over aliased registration', () {
    test(
        'lazyPut with isFactory rejects replacing an aliased uninstantiated singleton',
        () async {
      final scope = LevitScope.root();
      scope.lazyPut<_Impl>(() => _Impl());
      scope.alias<_Port, _Impl>();

      expect(
        () => scope.putFactory<_Impl>(() => _Impl()),
        throwsStateError,
      );

      await scope.dispose();
    });

    test(
        'lazyPutAsync with isFactory rejects replacing an aliased uninstantiated singleton',
        () async {
      final scope = LevitScope.root();
      scope.lazyPutAsync<_Impl>(() async => _Impl());
      scope.alias<_Port, _Impl>();

      expect(
        () => scope.putFactoryAsync<_Impl>(() async => _Impl()),
        throwsStateError,
      );

      await scope.dispose();
    });
  });

  group('factory ownership contract', () {
    test('registering scope owns factory results in reverse order', () async {
      final closed = <int>[];
      var next = 0;
      final parent = LevitScope.root('parent');
      final child = parent.createScope('child');
      parent.putFactory(
        () => Resource(++next, closed),
        permanent: true,
      );
      child.find<Resource>();
      await child.findAsync<Resource>();
      await child.dispose();
      expect(closed, isEmpty);
      await parent.reset(); // Explicit permanence survives a non-forced reset.
      expect(closed, isEmpty);
      expect(
        () => parent.putFactory(() => Resource(3, closed)),
        throwsStateError,
      );
      expect(() => parent.lazyPut(() => Resource(3, closed)), throwsStateError);
      expect(() => parent.put(() => Resource(3, closed)), throwsStateError);
      expect(
        () => parent.lazyPutAsync(() async => Resource(3, closed)),
        throwsStateError,
      );
      await parent.delete<Resource>(force: true);
      expect(closed, [2, 1]);
      await parent.dispose();
      expect(closed, [2, 1]);
    });

    for (final operation in ['delete', 'reset', 'dispose']) {
      test(
        '$operation waits for pending async creation and rejects its result',
        () async {
          final closed = <int>[];
          final scope = LevitScope.root();
          final create = Completer<Resource>();
          scope.putFactoryAsync(() => create.future);
          final result = scope.findAsync<Resource>();
          final rejected = expectLater(result, throwsStateError);
          var finished = false;
          final Future<dynamic> cleanup = switch (operation) {
            'delete' => scope.delete<Resource>(force: true),
            'reset' => scope.reset(force: true),
            _ => scope.dispose(),
          };
          final completion = cleanup.then((_) => finished = true);
          await Future<void>.value();
          expect(finished, isFalse);
          expect(() => scope.put(() => Resource(2, closed)), throwsStateError);
          create.complete(Resource(1, closed));
          await rejected;
          await completion;
          expect(closed, [1]);
          await scope.dispose();
        },
      );
    }

    test(
      'concurrent late results close once in reverse completion order',
      () async {
        final scope = LevitScope.root();
        final closed = <int>[];
        final creates = List.generate(3, (_) => Completer<Resource>());
        var index = 0;
        scope.putFactoryAsync(() => creates[index++].future);
        final first = scope.findAsync<Resource>();
        final duplicate = Resource(1, closed);
        creates[0].complete(duplicate);
        await first;
        final second = scope.findAsync<Resource>();
        final third = scope.findAsync<Resource>();
        final rejected = [
          expectLater(second, throwsStateError),
          expectLater(third, throwsStateError),
        ];
        final disposal = scope.dispose();
        creates[1].complete(duplicate);
        await Future<void>.value();
        expect(closed, isEmpty);
        creates[2].complete(Resource(2, closed));
        await disposal;
        await Future.wait(rejected);
        expect(closed, [2, 1]);
      },
    );

    test('async factory replacement requires awaited deletion', () async {
      final scope = LevitScope.root();
      final closed = <int>[];
      scope.put(() => Resource(0, closed));
      expect(
        () => scope.putFactoryAsync(() async => Resource(1, closed)),
        throwsStateError,
      );
      await scope.delete<Resource>();
      final creation = Completer<Resource>();
      scope.putFactoryAsync(() => creation.future);
      final result = scope.findAsync<Resource>();
      final rejected = expectLater(result, throwsStateError);
      final deleting = scope.delete<Resource>(force: true);
      expect(
        () => scope.lazyPutAsync(() async => Resource(2, closed)),
        throwsStateError,
      );
      creation.complete(Resource(1, closed));
      await deleting;
      await rejected;
      scope.putFactoryAsync(() async => Resource(2, closed));
      await scope.findAsync<Resource>();
      await scope.dispose();
      expect(closed, [0, 1, 2]);
    });

    test('failed pending creation does not strand removal', () async {
      final scope = LevitScope.root();
      final create = Completer<Resource>();
      scope.putFactoryAsync(() => create.future);
      final failed = expectLater(
        scope.findAsync<Resource>(),
        throwsArgumentError,
      );
      final disposal = scope.dispose();
      create.completeError(ArgumentError('creation'));
      await failed;
      await disposal;
    });

    test(
      'cleanup failures aggregate and registration ordering remains LIFO',
      () async {
        final closed = <int>[];
        final scope = LevitScope.root();
        scope.put(() => Resource(0, closed), tag: 'singleton');
        var id = 0;
        scope.putFactory(() => Resource(++id, closed, fail: true));
        scope.find<Resource>();
        scope.find<Resource>();
        await expectLater(
          scope.dispose(),
          throwsA(
            isA<LevitDisposalException>().having(
              (e) => e.failures.length,
              'failures',
              2,
            ),
          ),
        );
        expect(closed, [2, 1, 0]);
      },
    );

    test(
      'pending failures and concurrent teardown do not lose cleanup failures',
      () async {
        final scope = LevitScope.root();
        final closed = <int>[];
        final create = Completer<Resource>();
        scope.putFactoryAsync(() => create.future);
        final rejected = expectLater(
          scope.findAsync<Resource>(),
          throwsStateError,
        );
        final deleted = expectLater(
          scope.delete<Resource>(force: true),
          throwsA(isA<LevitDisposalException>()),
        );
        final disposed = expectLater(
          scope.dispose(),
          throwsA(isA<LevitDisposalException>()),
        );
        create.complete(Resource(1, closed, fail: true));
        await Future.wait([rejected, deleted, disposed]);
        expect(closed, [1]);
      },
    );
  });

  group('in flight replacement and factory release', () {
    test(
      'lazyPut and lazyPutAsync reject overwriting an in-flight lazyPutAsync singleton',
      () async {
        final scope = LevitScope.root('in_flight');
        final gate = Completer<void>();
        scope.lazyPutAsync<_DisposableItem>(() async {
          await gate.future;
          return _DisposableItem();
        });

        final pending = scope.findAsync<_DisposableItem>();
        expect(
          () => scope.lazyPut<_DisposableItem>(() => _DisposableItem()),
          throwsStateError,
        );
        expect(
          () => scope
              .lazyPutAsync<_DisposableItem>(() async => _DisposableItem()),
          throwsStateError,
        );

        gate.complete();
        final created = await pending;
        await scope.dispose();
        expect(created.closed, isTrue);
      },
    );

    test(
      'failed releaseFactoryInstance does not fail subsequent healthy releases',
      () async {
        final scope = LevitScope.root('factory_release');
        var count = 0;
        scope.putFactory<_DisposableItem>(
          () => _DisposableItem(failClose: ++count == 1),
        );

        final failing = scope.find<_DisposableItem>();
        final healthy = scope.find<_DisposableItem>();

        await expectLater(
          scope.releaseFactoryInstance<_DisposableItem>(failing),
          throwsA(isA<LevitDisposalException>()),
        );

        expect(
          await scope.releaseFactoryInstance<_DisposableItem>(healthy),
          isTrue,
        );
        expect(healthy.closed, isTrue);

        await expectLater(
          scope.dispose(),
          throwsA(isA<LevitDisposalException>()),
        );
      },
    );

    test(
      'synchronous builders reject deleting their own registration or disposing their scope',
      () async {
        final scope = LevitScope.root('sync_guard');
        scope.lazyPut<_DisposableItem>(() {
          expect(() => scope.delete<_DisposableItem>(), throwsStateError);
          expect(() => scope.dispose(), throwsStateError);
          return _DisposableItem();
        });

        final item = scope.find<_DisposableItem>();
        expect(scope.isRegistered<_DisposableItem>(), isTrue);
        expect(scope.find<_DisposableItem>(), same(item));

        await scope.dispose();
        expect(item.closed, isTrue);
      },
    );
  });

  group('release factory instance isolation', () {
    test(
        'releaseFactoryInstance respects drainTimeout when initialization stalls',
        () async {
      final middleware = _CapturingMiddleware();
      LevitScope.addMiddleware(middleware);
      addTearDown(() => LevitScope.removeMiddleware(middleware));

      final scope = LevitScope.root()
        ..drainTimeout = const Duration(milliseconds: 50);
      scope.putFactory(_FactoryItem.new);

      final item = scope.find<_FactoryItem>();
      final stalled = Completer<void>();
      middleware.lastInfo.trackInitialization(stalled.future);

      await expectLater(
        scope.releaseFactoryInstance(item).timeout(const Duration(seconds: 1)),
        throwsA(
          isA<LevitDisposalException>().having(
            (e) => e.failures.any((f) => f.error is TimeoutException),
            'has timeout failure',
            isTrue,
          ),
        ),
      );
      expect(item.cancelled, isTrue);
      expect(item.disposed, isTrue);

      stalled.complete();
      await expectLater(
          scope.dispose(), throwsA(isA<LevitDisposalException>()));
    });

    test(
        'releaseFactoryInstance does not replay sibling rollback errors on healthy instances',
        () async {
      final scope = LevitScope.root();
      var count = 0;
      scope.putFactory<_FactoryItem>(() {
        count++;
        if (count == 2) return _FailingOnInitItem();
        return _FactoryItem();
      });

      final first = scope.find<_FactoryItem>();
      expect(() => scope.find<_FactoryItem>(), throwsStateError);
      await scope.waitForInitialization();
      final third = scope.find<_FactoryItem>();

      // Healthy siblings should release cleanly without replaying sibling failure.
      expect(await scope.releaseFactoryInstance(first), isTrue);
      expect(await scope.releaseFactoryInstance(third), isTrue);

      await expectLater(
          scope.dispose(), throwsA(isA<LevitDisposalException>()));
    });

    test(
        'scope marks LevitDrainAbandonable resource abandoned when drain times out',
        () async {
      final scope = LevitScope.root()
        ..drainTimeout = const Duration(milliseconds: 30);
      final resource = _AbandonableStuckResource();
      scope.put(() => resource);

      await expectLater(
        scope.dispose(),
        throwsA(isA<LevitDisposalException>()),
      );
      expect(resource.abandoned, isTrue);
      expect(resource.disposed, isTrue);
    });
  });

  group('singleton rollback lookup', () {
    test('a failed singleton close preserves the hook error until teardown',
        () async {
      final scope = LevitScope.root();
      final hook = ArgumentError('setup');
      final close = StateError('close');
      final service =
          _Service5(initialize: () => throw hook, closeError: close);
      expect(() => scope.put(() => service), throwsA(same(hook)));
      expect(scope.isRegistered<_Service5>(), isFalse);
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
          final created = <_Service5>[];
          void readThenFail() {
            expect(child.find<_Service5>(), same(created.single));
            expect(child.find<_Port5>(), same(created.single));
            throw failure;
          }

          _Service5 build() {
            final service = created.isNotEmpty
                ? _Service5()
                : throughAlias
                    ? _Service5(attach: readThenFail)
                    : _Service5(initialize: readThenFail);
            created.add(service);
            return service;
          }

          if (asyncBuilder) {
            scope.lazyPutAsync(() async => build());
          } else {
            scope.lazyPut(build);
          }
          scope.alias<_Port5, _Service5>();
          if (asyncBuilder) {
            await expectLater(
                child.findAsync<_Port5>(), throwsA(same(failure)));
            expect(() => child.find<_Service5>(), throwsStateError);
            expect(() => child.find<_Port5>(), throwsStateError);
          } else {
            expect(() => child.find<_Port5>(), throwsA(same(failure)));
          }
          expect(created.single.closes, 1);
          expect(child.isRegistered<_Port5>(), isTrue);
          expect(child.isInstantiated<_Port5>(), isFalse);
          expect(scope.isInstantiated<_Service5>(), isFalse);
          final _Port5 retry;
          if (asyncBuilder) {
            retry = throughAlias
                ? await child.findAsync<_Port5>()
                : await child.findAsync<_Service5>();
          } else {
            retry =
                throughAlias ? child.find<_Port5>() : child.find<_Service5>();
          }
          expect(created, hasLength(2));
          expect(retry, same(created.last));
          expect(child.find<_Service5>(), same(retry));
          expect(child.find<_Port5>(), same(retry));
          expect(child.isInstantiated<_Port5>(), isTrue);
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
      final other = scope.put(_Service5.new, tag: otherTag);
      final local = scope.put(_Service5.new);
      final error = StateError('attach');
      var attempts = 0;
      scope.lazyPut(
          () => ++attempts == 1
              ? _Service5(attach: () {
                  scope.find<_Port5>();
                  throw error;
                })
              : _Service5(),
          tag: tag);
      scope.alias<_Port5, _Service5>(sourceTag: tag);
      scope.alias<_Port5, _Service5>(sourceTag: tag, tag: 'second');
      scope.alias<_Port5, _Service5>(sourceTag: otherTag, tag: 'other');
      await expectLater(
          scope.findAsync<_Service5>(tag: tag), throwsA(same(error)));
      final retry = scope.find<_Port5>();
      expect(attempts, 2);
      expect(scope.find<_Port5>(tag: 'second'), same(retry));
      expect(scope.find<_Port5>(tag: 'other'), same(other));
      expect(scope.find<_Service5>(), same(local));
    });

    test('failed put retires every alias before notifying deletion observers',
        () async {
      final scope = LevitScope.root();
      final observer = _DeletionObserver(scope);
      LevitScope.addMiddleware(observer);
      addTearDown(() => LevitScope.removeMiddleware(observer));
      final error = ArgumentError('attach');
      final failed = _Service5(attach: () {
        scope.alias<_Port5, _Service5>();
        scope.alias<_Port5, _Service5>(tag: 'second');
        scope.find<_Port5>();
        throw error;
      });
      expect(() => scope.put(() => failed), throwsA(same(error)));
      expect(observer.observations, [('deleteAlias', 0), ('deleteAlias', 0)]);
      expect(failed.closes, 1);
      expect(scope.isRegisteredLocally<_Port5>(), isFalse);
      expect(scope.isRegistered<_Port5>(), isFalse);
      expect(scope.describe().registrations, isEmpty);
      scope.put(() => 42);
      expect(scope.findOrNull<_Port5>(), isNull);
      expect(await scope.findOrNullAsync<_Port5>(tag: 'second'), isNull);
      final next = scope.put(_Service5.new);
      scope.alias<_Port5, _Service5>();
      expect(scope.find<_Port5>(), same(next));
      await expectLater(
          scope.dispose(),
          throwsA(isA<LevitDisposalException>().having(
              (e) => e.failures.single.error,
              'observer error',
              same(observer.failure))));
      expect(failed.closes, 1);
      expect(next.closes, 1);
    });
  });

  group('reentrant put cleanup', () {
    group('Re-entrant put cleanup', () {
      test(
        'disposes created resource and throws when scope closes during put',
        () async {
          final scope = LevitScope.root('disposed_during_put');
          final gate = Completer<void>();
          late _AsyncResource created;

          expect(
            () => scope.put<_AsyncResource>(() {
              created = _AsyncResource(gate);
              scope.requestCancel();
              return created;
            }),
            throwsStateError,
          );

          gate.complete();
          await Future<void>.delayed(Duration.zero);
          expect(created.disposed, isTrue);
        },
      );

      test(
        'disposes and tracks created resource when key is registered during put',
        () async {
          final scope = LevitScope.root('duplicate_during_put');
          final existingGate = Completer<void>()..complete();
          final createdGate = Completer<void>();
          late _AsyncResource created;

          expect(
            () => scope.put<_AsyncResource>(() {
              scope.put<_AsyncResource>(() => _AsyncResource(existingGate));
              created = _AsyncResource(createdGate);
              return created;
            }),
            throwsStateError,
          );

          var settled = false;
          final waiting = scope.waitForInitialization().then((_) {
            settled = true;
          });
          await Future<void>.delayed(Duration.zero);
          expect(settled, isFalse);

          createdGate.complete();
          await waiting;
          expect(created.disposed, isTrue);
          await scope.dispose();
        },
      );
    });
  });

  group('registration resource hooks', () {
    test(
        'resource adapter checks execution before removal and awaits factory cleanup',
        () async {
      LsSpi.installResourceAdapter(
        matches: (value) => value is _Resource,
        check: (value) {
          if (value is _Resource && value.active) throw StateError('active');
        },
        close: (value) async {
          final resource = value as _Resource;
          await resource.release.future;
          resource.closed = true;
        },
      );
      final scope = LevitScope.root()..putFactory(_Resource.new);
      final instance = scope.find<_Resource>()..active = true;
      await expectLater(scope.delete<_Resource>(), throwsStateError);
      expect(scope.isRegistered<_Resource>(), isTrue);
      instance.active = false;
      final deleting = scope.delete<_Resource>();
      await Future<void>.delayed(Duration.zero);
      expect(instance.closed, isFalse);
      instance.release.complete();
      expect(await deleting, isTrue);
      expect(instance.closed, isTrue);
      await scope.dispose();
    });

    for (final closing in [false, true]) {
      test(
          'teardown reports rollback failures ${closing ? "after" : "before"} cancellation',
          () async {
        final scope = LevitScope.root();
        final error = StateError('rollback');
        if (closing) scope.requestCancel();
        await LsSpi.trackRollback(scope, Object(), () async => throw error);
        await expectLater(
            scope.dispose(),
            throwsA(isA<LevitDisposalException>().having(
                (failure) => failure.failures.single.error,
                'cause',
                same(error))));
      });
    }
  });
}
