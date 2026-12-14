import 'dart:async';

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

void main() {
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
        await expectLater(scope.delete<_Service>(tag: 'job'), throwsStateError);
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
        scope.lazyPutAsync(() async => build(), tag: 'job', isFactory: true);
      } else {
        scope.lazyPut(build, tag: 'job', isFactory: true);
      }
      expect(await child.findAsync<_Service>(tag: 'job'), same(healthy));
      if (asyncBuilder) {
        await expectLater(
            child.findAsync<_Service>(tag: 'job'), throwsA(same(failure)));
      } else {
        expect(() => child.find<_Service>(tag: 'job'), throwsA(same(failure)));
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
    scope.lazyPut(() => service, isFactory: true);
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
          parent.lazyPutAsync(() async => build(), isFactory: true);
        } else {
          parent.lazyPut(build, isFactory: true);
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
    scope.lazyPut(() => service, isFactory: true);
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
    scope.lazyPut(() => service, isFactory: true);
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
      scope.lazyPutAsync<_Service>(() async => service, isFactory: true);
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

  test('rollback is pending before cancellation can start deletion', () async {
    final scope = LevitScope.root();
    final gate = Completer<void>();
    Future<bool>? deleting;
    final service = _WorkingService(StateError('hook'), [], gate,
        cancel: () => deleting = scope.delete<_Service>());
    scope.lazyPut<_Service>(() => service, isFactory: true);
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
    scope.lazyPut(() => service, isFactory: true);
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
    scope.lazyPut<_Service>(() => ++attempts == 1 ? failed : _Service(),
        isFactory: true);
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
        throwsA(isA<LevitDisposalException>()
            .having((e) => e.failures.map((f) => f.error), 'errors', errors)));
    expect(failed.closes, 1);
  });
}
