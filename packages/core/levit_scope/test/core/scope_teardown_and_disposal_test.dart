import 'dart:async';

import 'package:levit_scope/levit_scope.dart';
import 'package:levit_scope/spi.dart';
import 'package:test/test.dart';

abstract interface class _Port {
  String get value;
}

final class _Service implements _Port, LevitDisposable {
  _Service(this.value, {this.onDispose});

  @override
  final String value;
  final FutureOr<void> Function()? onDispose;
  int disposeCount = 0;

  @override
  FutureOr<void> dispose() {
    disposeCount++;
    return onDispose?.call();
  }
}

final class _FailingLifecycle extends LevitScopeDisposable {
  _FailingLifecycle(this.label, this.closed);

  final String label;
  final List<String> closed;

  @override
  Future<void> onClose() async {
    closed.add(label);
    throw StateError(label);
  }
}

class _Resource extends LevitScopeDisposable {
  _Resource(this.name, this.events, {this.release});
  final String name;
  final List<String> events;
  final Future<void>? release;

  @override
  Future<void> onClose() async {
    events.add('closing $name');
    await release;
    events.add('closed $name');
  }
}

class _Closing implements LevitDisposable {
  _Closing(this.name, this.closed, [this.gate]);
  final String name;
  final List<String> closed;
  final Future<void>? gate;

  @override
  Future<void> dispose() async {
    await gate;
    closed.add(name);
  }
}

class _Draining extends _Closing implements LevitDrainable {
  _Draining(super.name, super.closed);

  @override
  void requestCancel() {}

  @override
  Future<void> drain() => Completer<void>().future;
}

Matcher get _timedOut => throwsA(isA<LevitDisposalException>().having(
    (error) => error.failures.map((failure) => failure.error),
    'errors',
    everyElement(isA<TimeoutException>())));

abstract class _Service3 extends LevitScopeDisposable {
  _Service3(this.closed, {this.setUp, this.pause = false});
  final List<String> closed;
  final void Function()? setUp;
  final bool pause;

  @override
  void onInit() => setUp?.call();

  @override
  FutureOr<void> onClose() async {
    if (pause) await Future<void>.delayed(Duration.zero);
    closed.add('$runtimeType'.substring(1));
  }
}

class _Database extends _Service3 {
  _Database(super.closed, {super.setUp, super.pause});
}

class _Repository extends _Service3 {
  _Repository(super.closed, {super.setUp, super.pause});
}

class _Controller extends _Service3 {
  _Controller(super.closed, {super.setUp, super.pause});
}

abstract interface class _Port3 {}

class _Adapter extends _Service3 implements _Port3 {
  _Adapter(super.closed);
}

class _DisposeProbe extends LevitScopeDisposable {
  int closeCount = 0;

  @override
  void onClose() {
    closeCount++;
  }
}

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

class _FailingInitAndAsyncClose extends LevitScopeDisposable {
  @override
  void onInit() => throw StateError('init boom');

  @override
  Future<void> onClose() async {
    await Future<void>.delayed(Duration.zero);
    throw StateError('aborted close boom');
  }
}

void main() {
  test(
      'a single registration uses its owner and closes once across repeated disposal',
      () async {
    final owner = LevitScope.root('owner');
    final caller = LevitScope.root('caller');
    final gate = Completer<void>();
    final events = <String>[];
    final service = LsSpi.runSyncWithScope(caller, () {
      final created = owner.put(() {
        expect(Ls.currentScope, same(owner));
        return _Resource('service', events, release: gate.future);
      });
      expect(Ls.currentScope, same(caller));
      return created;
    });
    expect(owner.find<_Resource>(), same(service));
    final closing = owner.dispose();
    expect(owner.dispose(), same(closing));
    expect(events, ['closing service']);
    expect(owner.isDisposed, isFalse);
    gate.complete();
    await closing;
    expect(events, ['closing service', 'closed service']);
    await caller.dispose();
  });

  group('async disposal and alias', () {
    group('awaited scope disposal', () {
      test('disposal diagnostics preserve singular and plural failures', () {
        final failure = LevitDisposalFailure(
          resource: _Service('failed'),
          error: StateError('close'),
          stackTrace: StackTrace.current,
        );

        expect(failure.toString(), contains('_Service'));
        const detail = '\n  _Service: Bad state: close';
        expect(
          LevitDisposalException([failure]).toString(),
          'LevitDisposalException(1 cleanup failure)$detail',
        );
        expect(
          LevitDisposalException([failure, failure]).toString(),
          'LevitDisposalException(2 cleanup failures)$detail$detail',
        );
        expect(
          LevitDisposalException(List.filled(7, failure)).toString(),
          'LevitDisposalException(7 cleanup failures)${detail * 5}\n  2 more',
        );
      });

      test('awaits direct LevitDisposable and is idempotent', () async {
        final scope = LevitScope.root('async_disposal');
        final gate = Completer<void>();
        final service = _Service('ready', onDispose: () => gate.future);
        scope.put(() => service);

        final first = scope.dispose();
        final second = scope.dispose();

        expect(identical(first, second), isTrue);
        expect(scope.isClosing, isTrue);
        expect(scope.isDisposed, isFalse);
        expect(service.disposeCount, 1);

        gate.complete();
        await first;
        await scope.disposed;

        expect(scope.isDisposed, isTrue);
        expect(service.disposeCount, 1);
        expect(() => scope.find<_Service>(), throwsStateError);
      });

      test('disposes in reverse order and aggregates every failure', () async {
        final scope = LevitScope.root('aggregate_disposal');
        final closed = <String>[];
        scope.put(() => _FailingLifecycle('first', closed), tag: 'first');
        scope.put(() => _FailingLifecycle('second', closed), tag: 'second');

        await expectLater(
          scope.dispose(),
          throwsA(
            isA<LevitDisposalException>().having(
              (error) => error.failures.length,
              'failure count',
              2,
            ),
          ),
        );

        expect(closed, <String>['second', 'first']);
        expect(scope.isDisposed, isTrue);
      });
    });

    group('bindExisting', () {
      test('resolves one owned instance through multiple ports', () async {
        final scope = LevitScope.root('aliases');
        final service = _Service('same');
        scope.put<_Service>(() => service);
        scope.alias<_Port, _Service>();

        expect(identical(scope.find<_Port>(), scope.find<_Service>()), isTrue);
        expect(scope.registeredCount, 2);

        expect(await scope.delete<_Port>(), isTrue);
        expect(service.disposeCount, 0);
        expect(scope.isRegistered<_Service>(), isTrue);

        scope.alias<_Port, _Service>();
        expect(await scope.delete<_Service>(), isTrue);
        expect(service.disposeCount, 1);
        expect(scope.isRegistered<_Port>(), isFalse);
      });

      test('supports lazy async singleton aliases', () async {
        final scope = LevitScope.root('async_alias');
        var builds = 0;
        scope.lazyPutAsync<_Service>(() async {
          builds++;
          return _Service('async');
        });
        scope.alias<_Port, _Service>();

        expect(() => scope.find<_Port>(), throwsA(isA<StateError>()));
        final port = await scope.findAsync<_Port>();
        final service = await scope.findAsync<_Service>();

        expect(identical(port, service), isTrue);
        expect(builds, 1);
        await scope.dispose();
        expect(service.disposeCount, 1);
      });

      test('tagged aliases support every resolution path', () async {
        final scope = LevitScope.root('tagged_aliases');
        final service = _Service('tagged');
        scope.put<_Service>(() => service, tag: 'source');
        scope.alias<_Port, _Service>(sourceTag: 'source', tag: 'port');

        expect(scope.find<_Port>(tag: 'port'), same(service));
        expect(scope.findOrNull<_Port>(tag: 'port'), same(service));
        expect(await scope.findAsync<_Port>(tag: 'port'), same(service));
        expect(await scope.findOrNullAsync<_Port>(tag: 'port'), same(service));
        expect(scope.isInstantiated<_Port>(tag: 'port'), isTrue);

        await scope.dispose();
      });

      test('global accessor binds within the active scope', () async {
        final scope = LevitScope.root('global_alias');
        final service = _Service('global');

        scope.run(() {
          Ls.put<_Service>(() => service);
          Ls.alias<_Port, _Service>();
          expect(Ls.find<_Port>(), same(service));
        });

        await scope.dispose();
      });

      test('rejects factory and missing-source aliases', () {
        final scope = LevitScope.root('invalid_aliases');
        expect(() => scope.alias<_Port, _Service>(), throwsStateError);

        scope.putFactory<_Service>(() => _Service('factory'));
        expect(() => scope.alias<_Port, _Service>(), throwsStateError);
      });

      test('rejects key collisions and alias registration replacement',
          () async {
        final scope = LevitScope.root('alias_collisions');
        scope.put<_Service>(() => _Service('source'));
        scope.alias<_Port, _Service>();

        expect(() => scope.alias<_Port, _Service>(), throwsStateError);
        expect(
          () => scope.lazyPut<_Port>(() => _Service('lazy')),
          throwsStateError,
        );
        expect(
          () => scope.lazyPutAsync<_Port>(() async => _Service('async')),
          throwsStateError,
        );
        expect(
          () => scope.alias<_Service, _Service>(),
          throwsArgumentError,
        );
        expect(
          () => scope.put<_Service>(() => _Service('replacement')),
          throwsStateError,
        );
        scope.put<_Service>(() => _Service('tagged'), tag: 'tagged');
        expect(
          () => scope.put<_Service>(
            () => _Service('tagged replacement'),
            tag: 'tagged',
          ),
          throwsStateError,
        );
        await scope.dispose();
      });
    });
  });

  group('awaited lifetime contract', () {
    test('singleton creation and cleanup both belong to disposal', () async {
      final scope = LevitScope.root();
      final events = <String>[];
      final create = Completer<_Resource>();
      final release = Completer<void>();
      scope.put(() => _Resource('dependency', events), tag: 'dependency');
      scope.lazyPutAsync(() => create.future);
      final resolving = scope.findAsync<_Resource>();
      final rejected = expectLater(resolving, throwsStateError);
      var disposed = false;
      final cleanup = scope.dispose().then((_) => disposed = true);
      await Future<void>.value();
      expect(events, isEmpty);
      expect(disposed, isFalse);
      create.complete(_Resource('late', events, release: release.future));
      await rejected;
      await Future<void>.delayed(Duration.zero);
      expect(disposed, isFalse);
      release.complete();
      await cleanup;
      expect(events, [
        'closing late',
        'closed late',
        'closing dependency',
        'closed dependency',
      ]);
    });

    test(
      'owned children close before parent dependencies; borrowed children survive',
      () async {
        final events = <String>[];
        final parent = LevitScope.root();
        parent.put(() => _Resource('parent', events));
        final child = parent.createScope('owned');
        child.put(() => _Resource('child', events));
        final borrowed = parent.createScope('borrowed', ownedByParent: false);
        await parent.dispose();
        expect(child.isDisposed, isTrue);
        expect(borrowed.isDisposed, isFalse);
        expect(events, [
          'closing child',
          'closed child',
          'closing parent',
          'closed parent',
        ]);
        await borrowed.dispose();
      },
    );

    test(
      'disposed waits while active and through asynchronous cleanup',
      () async {
        final scope = LevitScope.root();
        final release = Completer<void>();
        scope.put(() => _Resource('one', [], release: release.future));
        var done = false;
        final observed = scope.disposed.then((_) => done = true);
        await Future<void>.value();
        expect(done, isFalse);
        final closing = scope.dispose();
        expect(scope.dispose(), same(closing));
        await Future<void>.value();
        expect(done, isFalse);
        release.complete();
        await closing;
        await observed;
        expect(done, isTrue);
      },
    );

    test(
      'factory permanence is explicit and early release happens once',
      () async {
        final scope = LevitScope.root();
        final events = <String>[];
        var index = 0;
        scope.putFactory(() => _Resource('${++index}', events));
        final first = scope.find<_Resource>();
        scope.find<_Resource>();
        expect(await scope.releaseFactoryInstance(first), isTrue);
        expect(await scope.releaseFactoryInstance(first), isFalse);
        await scope.reset();
        expect(events, ['closing 1', 'closed 1', 'closing 2', 'closed 2']);
        expect(scope.isRegistered<_Resource>(), isFalse);
        await scope.dispose();
      },
    );

    test(
      'external initialization awaiting a late singleton cannot deadlock disposal',
      () async {
        final scope = LevitScope.root();
        final create = Completer<_Resource>();
        final events = <String>[];
        scope.lazyPutAsync(() => create.future);
        final setup = scope.trackInitialization(scope.findAsync<_Resource>());
        final rejected = expectLater(setup, throwsStateError);
        final closing = scope.dispose();
        create.complete(_Resource('late', events));
        await rejected;
        await closing;
        expect(events, ['closing late', 'closed late']);
      },
    );
  });

  group('bounded teardown', () {
    const limit = Duration(milliseconds: 20);
    late LevitScope scope;
    late List<String> closed;
    setUp(() {
      scope = LevitScope.root('app');
      closed = [];
    });

    tearDown(() {
      LevitScope.defaultDrainTimeout = const Duration(seconds: 30);
    });

    test('the nearest scope that sets a limit decides, then the default', () {
      final child = scope.createScope('child');
      expect(LevitScope.defaultDrainTimeout, const Duration(seconds: 30));
      expect(child.drainTimeout, LevitScope.defaultDrainTimeout);

      LevitScope.defaultDrainTimeout = null;
      expect(child.drainTimeout, isNull);

      scope.drainTimeout = limit;
      expect(child.drainTimeout, limit);
      child.drainTimeout = null;
      expect(child.drainTimeout, isNull);
      child.drainTimeout = Duration.zero;
      expect(child.drainTimeout, Duration.zero);

      const negative = Duration(seconds: -1);
      expect(() => scope.drainTimeout = negative, throwsArgumentError);
      expect(
        () => LevitScope.defaultDrainTimeout = negative,
        throwsArgumentError,
      );
      expect(scope.drainTimeout, limit);
    });

    test('a stuck resource is reported by default and the rest closes',
        () async {
      LevitScope.defaultDrainTimeout = limit;
      final child = scope.createScope('child')
        ..put(() => _Closing('database', closed), tag: 'database')
        ..put(() => _Closing('stuck', closed, Completer<void>().future),
            tag: 'stuck');

      await expectLater(child.dispose(), _timedOut);

      expect(closed, ['database']);
    });

    test('teardown without a limit outlasts the default', () async {
      LevitScope.defaultDrainTimeout = Duration.zero;
      final gate = Completer<void>();
      scope
        ..drainTimeout = null
        ..put(() => _Closing('slow', closed, gate.future));
      final disposal = scope.dispose();
      await Future<void>.delayed(limit);
      expect(closed, isEmpty);

      gate.complete();
      await disposal;
      expect(closed, ['slow']);
    });

    Future<List<Duration>> timersDuring(Future<void> Function() body) async {
      final timers = <Duration>[];
      await runZoned(
        body,
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, callback) {
            timers.add(duration);
            return parent.createTimer(zone, duration, callback);
          },
        ),
      );
      return timers;
    }

    test('only a limit set on a scope adds timers to the current zone',
        () async {
      final timers = await timersDuring(() async {
        for (final explicit in [false, true]) {
          final gate = Completer<void>();
          final owner = LevitScope.root('owner');
          if (explicit) owner.drainTimeout = const Duration(minutes: 1);
          owner.put(() => _Closing('resource', closed, gate.future));
          final disposal = owner.dispose();
          for (var i = 0; i < 20; i++) {
            await null;
          }
          gate.complete();
          await disposal;
        }
      });

      expect(timers, [const Duration(minutes: 1)]);
    });

    test('a resource that closes without waiting needs no timer', () async {
      final timers = await timersDuring(() async {
        final owner = LevitScope.root('owner')
          ..drainTimeout = const Duration(minutes: 1)
          ..put(() => _Closing('resource', closed, Future.value()));
        await owner.dispose();
      });

      expect(closed, ['resource']);
      expect(timers, isEmpty);
    });

    test('a late failure of abandoned cleanup is not reported twice', () async {
      final gate = Completer<void>();
      scope
        ..drainTimeout = limit
        ..put(() => _Closing('stuck', closed, gate.future));
      await expectLater(scope.dispose(), _timedOut);

      // An unhandled error would fail this test.
      gate.completeError(StateError('late'));
      await Future<void>.delayed(Duration.zero);
    });

    test('a resource that never closes does not keep the others open',
        () async {
      scope
        ..drainTimeout = limit
        ..put(() => _Closing('database', closed), tag: 'database')
        ..put(() => _Closing('stuck', closed, Completer<void>().future),
            tag: 'stuck');

      await expectLater(scope.dispose(), _timedOut);

      expect(closed, ['database']);
      expect(scope.isDisposed, isTrue);
    });

    test('work that never drains is abandoned after its limit', () async {
      scope
        ..drainTimeout = limit
        ..put(() => _Closing('database', closed), tag: 'database')
        ..put(() => _Draining('worker', closed), tag: 'worker');

      await expectLater(scope.dispose(), _timedOut);

      expect(closed, ['worker', 'database']);
    });

    for (final isFactory in [false, true]) {
      test(
          'a late ${isFactory ? 'factory' : 'singleton'} result closes instead '
          'of leaking', () async {
        final gate = Completer<void>();
        Future<_Closing> build() async {
          await gate.future;
          return _Closing('late', closed);
        }

        scope
          ..drainTimeout = limit
          ..put(() => _Closing('database', closed), tag: 'database');
        if (isFactory) {
          scope.putFactoryAsync(build);
        } else {
          scope.lazyPutAsync(build);
        }
        final lookup =
            expectLater(scope.findAsync<_Closing>(), throwsStateError);

        await expectLater(scope.dispose(), _timedOut);
        expect(closed, ['database']);

        gate.complete();
        await lookup;
        await Future<void>.delayed(Duration.zero);
        expect(closed, ['database', 'late']);
      });
    }

    test('work that settles in time reports nothing', () async {
      scope
        ..drainTimeout = const Duration(seconds: 30)
        ..put(() => _Closing('slow', closed,
            Future<void>.delayed(const Duration(milliseconds: 5))));
      await scope.dispose();
      expect(closed, ['slow']);
    });
  });

  group('dependency teardown order', () {
    late LevitScope scope;
    late List<String> closed;
    setUp(() {
      scope = LevitScope.root('app');
      closed = [];
    });

    test('lookups inside a nested initialization count for the outer build',
        () async {
      scope.put(() {
        scope.runInitialization(
            () => scope.put(() => _Database(closed), tag: 'late'));
        scope.runInitialization(() => scope.find<_Database>(tag: 'late'));
        return _Repository(closed);
      });
      await scope.dispose();
      expect(closed, ['Repository', 'Database']);
    });

    for (final pause in [false, true]) {
      test(
          'a dependency registered after its consumer closes after it '
          '(${pause ? 'asynchronous' : 'synchronous'} cleanup)', () async {
        scope.lazyPut(() {
          scope.find<_Repository>();
          return _Controller(closed, pause: pause);
        });
        scope.lazyPut(() => _Repository(closed,
            setUp: () => scope.find<_Database>(), pause: pause));
        scope.lazyPut(() => _Database(closed, pause: pause));
        scope.find<_Controller>();

        await scope.dispose();

        expect(closed, ['Controller', 'Repository', 'Database']);
      });
    }

    test('reset follows the same order and forgets released registrations',
        () async {
      void register() {
        scope.lazyPut(() {
          scope.find<_Database>();
          return _Controller(closed);
        });
        scope.lazyPut(() => _Database(closed));
      }

      register();
      scope.find<_Database>();
      scope.find<_Controller>();
      await scope.reset();
      expect(closed, ['Controller', 'Database']);

      closed.clear();
      register();
      scope.find<_Database>();
      await scope.reset();
      expect(closed, ['Database']);
      await scope.dispose();
    });

    test('tags, aliases, factories, nested puts and async builders count',
        () async {
      scope.lazyPutAsync(() async {
        await scope.findAsync<_Database>(tag: 'main');
        scope.find<_Port3>();
        scope.find<_Repository>();
        return _Controller(closed);
      });
      scope.lazyPutAsync(() async => _Database(closed), tag: 'main');
      scope.lazyPut(() => _Adapter(closed));
      scope.alias<_Port3, _Adapter>();
      scope.putFactory(() => _Repository(closed));
      await scope.findAsync<_Controller>();

      await scope.dispose();

      expect(closed.first, 'Controller');
      expect(closed, hasLength(4));
    });

    test('a value put by a lazy builder outlives the builder result', () async {
      scope.lazyPut(() {
        scope.put(() => _Database(closed));
        return _Controller(closed);
      });
      scope.find<_Controller>();
      await scope.dispose();
      expect(closed, ['Controller', 'Database']);
    });

    test('services that look each other up still close exactly once', () async {
      scope.lazyPut(
          () => _Controller(closed, setUp: () => scope.find<_Database>()));
      scope.lazyPut(
          () => _Database(closed, setUp: () => scope.find<_Controller>()));
      scope.find<_Controller>();
      await scope.dispose();
      expect(closed, unorderedEquals(['Controller', 'Database']));
    });

    test('unrelated registrations keep reverse registration order', () async {
      scope.lazyPut(() => _Database(closed));
      scope.lazyPut(() => _Repository(closed));
      scope.find<_Repository>();
      scope.find<_Database>();
      await scope.dispose();
      expect(closed, ['Repository', 'Database']);
    });

    test('an instance that builds itself later can declare its lookups',
        () async {
      final holder = scope.put(() => _Controller(closed));
      scope.lazyPut(() => _Database(closed));
      LsSpi.runConstruction(scope, holder, () => scope.find<_Database>());
      await scope.dispose();
      expect(closed, ['Controller', 'Database']);
    });
  });

  group('scope disposal invariants', () {
    group('LevitScope disposal invariants', () {
      test(
        'reset(force: true) then dispose closes dependency exactly once',
        () async {
          final scope = LevitScope.root('cleanup_once_scope');
          final probe = _DisposeProbe();

          scope.put(() => probe);
          await scope.reset(force: true);
          await scope.dispose();

          expect(probe.closeCount, 1);
        },
      );

      test(
        'child disposal does not leak to parent and does not affect parent ownership',
        () async {
          final root = LevitScope.root('root_scope');
          final parentProbe = _DisposeProbe();
          root.put<_DisposeProbe>(() => parentProbe, tag: 'parent');

          final child = root.createScope('child_scope');
          final childProbe = _DisposeProbe();
          child.put<_DisposeProbe>(() => childProbe, tag: 'child_local');

          expect(child.find<_DisposeProbe>(tag: 'parent'), same(parentProbe));
          expect(
            () => root.find<_DisposeProbe>(tag: 'child_local'),
            throwsException,
          );

          await child.dispose();

          expect(childProbe.closeCount, 1);
          expect(parentProbe.closeCount, 0);
          expect(root.find<_DisposeProbe>(tag: 'parent'), same(parentProbe));
          expect(
            () => root.find<_DisposeProbe>(tag: 'child_local'),
            throwsException,
          );
        },
      );

      test(
        'scope override isolation keeps parent instance intact after child disposal',
        () async {
          final root = LevitScope.root('override_root');
          final rootProbe = _DisposeProbe();
          root.put<_DisposeProbe>(() => rootProbe, tag: 'shared');

          final child = root.createScope('override_child');
          final childProbe = _DisposeProbe();
          child.put<_DisposeProbe>(() => childProbe, tag: 'shared');

          expect(root.find<_DisposeProbe>(tag: 'shared'), same(rootProbe));
          expect(child.find<_DisposeProbe>(tag: 'shared'), same(childProbe));

          await child.dispose();

          expect(childProbe.closeCount, 1);
          expect(root.find<_DisposeProbe>(tag: 'shared'), same(rootProbe));
          expect(rootProbe.closeCount, 0);

          await root.dispose();
          expect(rootProbe.closeCount, 1);
        },
      );
    });
  });

  group('scope isolation and init rollback', () {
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
        expect(
            () => scope.lazyPut<int>(() => 2, tag: 'perm'), throwsStateError);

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
          expect(childZone.runUnary((int x) => '${Ls.find<String>()}:$x', 1),
              'A:1');
          expect(
            childZone.runBinary(
                (int x, int y) => '${Ls.find<String>()}:${x + y}', 2, 3),
            'A:5',
          );
          // A callback in a different scope temporarily clears a sync override.
          late Zone zoneB;
          scopeB.run(() {
            zoneB = Zone.current;
          });
          expect(
              zoneB.runUnary((int x) => '${Ls.find<String>()}:$x', 7), 'B:7');
          expect(
            zoneB.runBinary(
                (int x, int y) => '${Ls.find<String>()}:${x + y}', 4, 5),
            'B:9',
          );
          LsSpi.runSyncWithScope(scopeA, () {
            expect(zoneB.runUnary((int _) => Ls.currentScope, 1), same(scopeB));
            expect(Ls.currentScope, same(scopeA));
            expect(zoneB.runBinary((int _, int __) => Ls.currentScope, 1, 2),
                same(scopeB));
            expect(Ls.currentScope, same(scopeA));
          });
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
  });
}
