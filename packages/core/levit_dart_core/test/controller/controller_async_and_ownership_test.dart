import 'dart:async';

import 'package:levit_dart_core/levit_dart_core.dart';
import 'package:test/test.dart';

class MyMiddleware implements LevitReactiveMiddleware, LevitScopeMiddleware {
  @override
  LevitReactiveOnSet? get onSet => null;
  @override
  LevitReactiveOnBatch? get onBatch => null;
  @override
  LevitReactiveOnDispose? get onDispose => null;
  @override
  void Function(LxReactive)? get onInit => null;
  @override
  void Function(LxReactive, List<LxReactive>)? get onGraphChange => null;
  @override
  void Function(LxReactive, LxListenerContext?)? get startedListening => null;
  @override
  void Function(LxReactive, LxListenerContext?)? get stoppedListening => null;
  @override
  void Function(Object, StackTrace?, LxReactive?)? get onReactiveError => null;

  @override
  void onScopeCreate(int scopeId, String scopeName, int? parentScopeId) {}
  @override
  void onScopeDispose(int scopeId, String scopeName) {}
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
  void onDependencyDelete(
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
  void Function() onDependencyInit<S>(
    void Function() onInit,
    S instance,
    LevitScope scope,
    String key,
    LevitDependency info,
  ) =>
      onInit;
}

class MyController extends LevitController {
  final count = 0.lx;
}

class NonControllerDisposable extends LevitScopeDisposable {
  final count = 0.lx;
  @override
  void onInit() {
    count.value = 1;
  }
}

class AsyncInitController extends LevitController {
  LxVar<int>? rx;
  @override
  Future<void> onInit() async {
    super.onInit();
    await Future.delayed(Duration(milliseconds: 10));
    rx = 1.lx;
  }
}

class ErrorInitController extends LevitController {
  @override
  void onInit() {
    super.onInit();
    throw Exception('Init error');
  }
}

class _Owner extends LevitController {}

class _InitializingOwner extends LevitController {
  _InitializingOwner(this.initialize, this.work);
  final Future<void> initialize;
  final Future<int> work;
  LxFuture<int>? state;
  @override
  Future<void> onInit() async {
    super.onInit();
    await initialize;
    state = LxFuture(work);
  }
}

class _DerivedController extends LevitController {
  _DerivedController(this._streamController, this._future);

  final StreamController<int> _streamController;
  final Future<String> _future;

  final firstName = 'Ada'.lx;
  final lastName = 'Lovelace'.lx;
  final query = 'dart'.lx;

  late final fullName = lxComputed(
    () => '${firstName()} ${lastName()}',
    name: 'fullName',
  );
  late final searchResult = lxAsyncComputed(
    () async => 'results:${query()}',
    emitWaitingOnRecompute: true,
    name: 'searchResult',
  );
  late final ticks = lxStream(
    () => _streamController.stream,
    initial: 0,
    completionPolicy: LxStreamCompletionPolicy.retain,
    name: 'ticks',
  );
  late final greeting = lxFuture(
    _future,
    initial: 'pending',
    name: 'greeting',
  );
}

class _OwnerController extends LevitController {}

final class _Owner5 extends LevitController {
  Iterable<Object> get resources => ownedResources;
}

final class _DrainingOwner extends LevitController {
  _DrainingOwner(this.release, this.events, {this.fail = false});
  final Completer<void> release;
  final List<String> events;
  final bool fail;

  @override
  Future<void> onBeforeClose() async {
    events.add('draining');
    await release.future;
    await super.onBeforeClose();
    events.add('drained');
    if (fail) throw StateError('drain');
  }
}

final class _AsyncResource implements LevitDisposable {
  _AsyncResource(this.label, this.events, {this.fail = false});

  final String label;
  final List<String> events;
  final bool fail;

  @override
  Future<void> dispose() async {
    await Future<void>.delayed(Duration.zero);
    events.add(label);
    if (fail) throw StateError(label);
  }
}

final class _DynamicAsyncResource {
  bool disposed = false;

  Future<void> dispose() async {
    await Future<void>.delayed(Duration.zero);
    disposed = true;
  }
}

class _GuardedController extends LevitController {}

void main() {
  group('async oninit capture', () {
    setUp(() {
      Levit.enableAutoLinking();
    });

    tearDown(() async {
      await Levit.reset(force: true);
      Levit.disableAutoLinking();
    });

    test('Async onInit capture', () async {
      final controller = Levit.put(() => AsyncInitController());
      await Future.delayed(Duration(milliseconds: 50));
      expect(controller.rx, isNotNull);
    });
  });

  group('async owner contract', () {
    test(
      'late initialization capture is drained before owner cleanup completes',
      () async {
        Levit.enableAutoLinking();
        final scope = LevitScope.root();
        final initialize = Completer<void>();
        final work = Completer<int>();
        final owner = scope.put(
          () => _InitializingOwner(initialize.future, work.future),
        );
        var done = false;
        final cleanup = scope.dispose().then((_) => done = true);
        initialize.complete();
        await Future<void>.delayed(Duration.zero);
        expect(owner.state, isNotNull);
        expect(done, isFalse);
        work.complete(1);
        await cleanup;
        expect(owner.state!.isDisposed, isTrue);
        Levit.disableAutoLinking();
      },
    );

    test(
      'direct controller close drains pending async initialization capture',
      () async {
        Levit.enableAutoLinking();
        final scope = LevitScope.root();
        final initialize = Completer<void>();
        final work = Completer<int>();
        final owner = scope.put(
          () => _InitializingOwner(initialize.future, work.future),
        );
        var closed = false;
        final closing = Future<void>.sync(
          owner.onClose,
        ).then((_) => closed = true);
        await Future<void>.delayed(Duration.zero);
        expect(closed, isFalse);
        initialize.complete();
        await Future<void>.delayed(Duration.zero);
        expect(owner.state, isNotNull);
        expect(closed, isFalse);
        work.complete(7);
        await closing;
        expect(owner.state!.isDisposed, isTrue);
        await scope.dispose();
        Levit.disableAutoLinking();
      },
    );

    test(
      'owner drains work before releasing state regardless of ownership order',
      () async {
        final owner = _Owner();
        final trigger = 0.lx;
        final finish = Completer<void>();
        late LxVar<int> state;
        final observations = <bool>[];
        owner.own(
          LxWorker(trigger, (_) async {
            try {
              await finish.future;
            } finally {
              observations.add(state.isDisposed);
            }
          }),
        );
        state = owner.own(0.lx);
        trigger.value++;
        var closed = false;
        final closing = Future<void>.sync(
          owner.onClose,
        ).then((_) => closed = true);
        await Future<void>.value();
        expect(state.isDisposed, isFalse);
        expect(closed, isFalse);
        expect(() => owner.own(1.lx), throwsStateError);
        finish.complete();
        await closing;
        expect(observations, [false]);
        expect(state.isDisposed, isTrue);
        await trigger.close();
      },
    );

    test(
      'explicit disposer replaces duck-typed cleanup and is awaited once',
      () async {
        final owner = _Owner();
        final resource = Object();
        expect(() => owner.own(resource), throwsArgumentError);
        final gate = Completer<void>();
        var calls = 0;
        owner.own(
          resource,
          dispose: (_) async {
            calls++;
            await gate.future;
          },
        );
        owner.own(resource, dispose: (_) => fail('duplicate disposer'));
        final closing = Future<void>.sync(owner.onClose);
        await Future<void>.delayed(Duration.zero);
        expect(calls, 1);
        expect(owner.isDisposed, isFalse);
        gate.complete();
        await closing;
        await owner.onClose();
        expect(calls, 1);
      },
    );

    test('owned worker cannot await disposal of its owner', () async {
      final owner = _Owner();
      final source = 0.lx;
      final checked = Completer<void>();
      owner.own(
        LxWorker(source, (_) async {
          expect(owner.onClose, throwsStateError);
          checked.complete();
        }),
      );
      source.value++;
      await checked.future;
      expect(owner.isClosed, isFalse);
      await owner.onClose();
      await source.close();
    });
  });

  group('controller computed helpers', () {
    group('Controller and store lx shorthands', () {
      test(
        'owns and disposes lxComputed, lxAsyncComputed, lxStream, and lxFuture on controller close',
        () async {
          final streamController = StreamController<int>.broadcast();
          final completer = Completer<String>();
          final scope = Levit.createScope('derived-controller-test');
          final controller = scope.put(
            () => _DerivedController(streamController, completer.future),
          );

          expect(controller.fullName(), 'Ada Lovelace');
          expect(controller.fullName.name, 'fullName');

          controller.firstName.value = 'Grace';
          controller.lastName.value = 'Hopper';
          expect(controller.fullName(), 'Grace Hopper');

          controller.searchResult.addListener(() {});
          expect(await controller.searchResult.wait, 'results:dart');
          controller.query.value = 'levit';
          expect(controller.searchResult.isWaiting, isTrue);
          expect(controller.searchResult.lastValue, 'results:dart');
          expect(await controller.searchResult.wait, 'results:levit');

          expect(controller.ticks.name, 'ticks');
          expect(controller.ticks.completionPolicy,
              LxStreamCompletionPolicy.retain);
          controller.ticks.addListener(() {});
          streamController.add(42);
          await Future<void>.delayed(Duration.zero);
          expect(controller.ticks.status, isA<LxSuccess<int>>());
          expect((controller.ticks.status as LxSuccess<int>).value, 42);

          expect(controller.greeting.name, 'greeting');
          completer.complete('hello');
          expect(await controller.greeting.wait, 'hello');

          await scope.dispose();
          await streamController.close();
          expect(controller.fullName.isDisposed, isTrue);
          expect(controller.searchResult.isDisposed, isTrue);
          expect(controller.ticks.isDisposed, isTrue);
          expect(controller.greeting.isDisposed, isTrue);
        },
      );

      test(
        'creates owned lxComputed, lxAsyncComputed, lxStream, and lxFuture values via LevitRef',
        () async {
          final baseStore = LevitStore((_) => 2.lx);
          final doubledStore = LevitStore((ref) {
            final base = ref.findStore(baseStore);
            return ref.lxComputed(() => base() * 2, name: 'doubled');
          });
          final asyncStore = LevitStore((ref) {
            final doubled = ref.findStore(doubledStore);
            return ref.lxAsyncComputed(
              () async => doubled() + 1,
              emitWaitingOnRecompute: true,
            );
          });
          final streamStore = LevitStore(
            (ref) => ref.lxStream(
              () => Stream.value(7),
              completionPolicy: LxStreamCompletionPolicy.retain,
              name: 'storeStream',
            ),
          );
          final futureStore = LevitStore(
            (ref) => ref.lxFuture(Future.value('done'), name: 'storeFuture'),
          );

          final scope = Levit.createScope('derived-store-test');
          final base = baseStore.findIn(scope);
          final doubled = doubledStore.findIn(scope);
          final asyncValue = asyncStore.findIn(scope);
          final streamValue = streamStore.findIn(scope);
          final futureValue = futureStore.findIn(scope);

          expect(doubled(), 4);
          asyncValue.addListener(() {});
          expect(await asyncValue.wait, 5);
          expect(streamValue.name, 'storeStream');
          streamValue.addListener(() {});
          await Future<void>.delayed(Duration.zero);
          expect((streamValue.status as LxSuccess<int>).value, 7);
          expect(futureValue.name, 'storeFuture');
          expect(await futureValue.wait, 'done');

          base.value = 5;
          expect(doubled(), 10);
          expect(asyncValue.isWaiting, isTrue);
          expect(asyncValue.lastValue, 5);
          expect(await asyncValue.wait, 11);

          await scope.dispose();
          expect(doubled.isDisposed, isTrue);
          expect(asyncValue.isDisposed, isTrue);
          expect(streamValue.isDisposed, isTrue);
          expect(futureValue.isDisposed, isTrue);
        },
      );

      test('store helpers honor the old spelling unless explicitly overridden',
          () async {
        final scope = Levit.createScope('waiting-options');
        addTearDown(scope.dispose);
        final source = 1.lx;
        addTearDown(source.close);
        final store = LevitStore((ref) {
          Future<int> read() async => source();
          return (
            // ignore: deprecated_member_use_from_same_package
            ref.lxAsyncComputed(read, showWaiting: true),
            ref.lxAsyncComputed(
              read,
              emitWaitingOnRecompute: false,
              // ignore: deprecated_member_use_from_same_package
              showWaiting: true,
            ),
          );
        });
        final (legacy, current) = store.findIn(scope);
        legacy.addListener(() {});
        current.addListener(() {});
        await Future.wait([legacy.wait, current.wait]);
        source.value++;
        expect(legacy.isWaiting, isTrue);
        expect(current.isSuccess, isTrue);
        expect(await Future.wait([legacy.wait, current.wait]), [2, 2]);
      });
    });
  });

  group('fast path controller', () {
    test('Fast Path with Controller', () {
      Levit.disableAutoLinking();
      Lx.clearMiddlewares();
      final controller = Levit.put(() => MyController());
      expect(controller.count.ownerId, isNull);
      Levit.enableAutoLinking();
    });
  });

  group('opaque own error and store key', () {
    test(
      'own rejects unsupported resource without exposing its raw value in error text',
      () async {
        final scope = LevitScope.root('opaque_own');
        final controller = scope.put(_OwnerController.new);

        expect(
          () => controller.own('super-secret-api-key'),
          throwsA(
            isA<ArgumentError>().having(
              (e) => e.toString(),
              'message',
              allOf(
                  contains('String'), isNot(contains('super-secret-api-key'))),
            ),
          ),
        );
        await scope.dispose();
      },
    );

    test(
      'LevitStore integer variant tag does not leak raw integer in registration key',
      () async {
        final scope = LevitScope.root('opaque_store_variant');
        final store = LevitStore<int>((_) => 1);
        store.findIn(scope, tag: 42424242);

        final keys = scope.registeredKeys.join(',');
        expect(keys, isNot(contains('42424242')));
        await scope.dispose();
      },
    );
  });

  group('resource owner', () {
    setUp(Levit.enableAutoLinking);
    tearDown(() async {
      Levit.disableAutoLinking();
      await Levit.reset(force: true);
    });

    test('any returned resource owner adopts captured reactives', () async {
      late LxVar<int> value;
      final owner = Levit.put<_Owner5>(() {
        value = 0.lx;
        return _Owner5();
      });

      expect(value.ownerId, isNotNull);
      expect(value.isDisposed, isFalse);

      await Levit.delete<_Owner5>();

      expect(owner.isDisposed, isTrue);
      expect(value.isDisposed, isTrue);
      await owner.disposed;
    });

    test('own is identity-based, LIFO, awaited, and terminal', () async {
      final events = <String>[];
      final owner = _Owner5();
      final first = _AsyncResource('first', events);
      final second = _AsyncResource('second', events);

      expect(identical(owner.own(first), first), isTrue);
      owner.own(first);
      owner.own(second);

      await owner.onClose();
      await owner.disposed;

      expect(events, <String>['second', 'first']);
      expect(owner.isDisposed, isTrue);
      expect(() => owner.own(_AsyncResource('late', events)), throwsStateError);
    });

    test('default diagnostics and explicit async cleanup are exposed',
        () async {
      final owner = _Owner5();
      final reactive = owner.own(0.lx);
      final resource = owner.own(
        _DynamicAsyncResource(),
        dispose: (resource) => resource.dispose(),
      );

      expect(reactive.ownerId, '?');
      expect(owner.resources, containsAll(<Object>[reactive, resource]));

      await owner.onClose();

      expect(resource.disposed, isTrue);
      expect(reactive.isDisposed, isTrue);
    });

    for (final fail in [false, true]) {
      test(
        'pre-close hook preserves resources until completion, failure=$fail',
        () async {
          final events = <String>[];
          final release = Completer<void>();
          final owner = _DrainingOwner(release, events, fail: fail);
          final state = owner.own(0.lx);
          owner.own(_AsyncResource('resource', events, fail: fail));
          final closing = owner.onClose();
          expect(owner.onClose(), same(closing));
          expect(owner.isClosing, isTrue);
          expect(() => owner.own(1), throwsStateError);
          expect(state.isDisposed, isFalse);
          final finished = fail
              ? expectLater(
                  closing,
                  throwsA(
                    isA<LevitDisposalException>().having(
                      (e) => e.failures.length,
                      'failures',
                      2,
                    ),
                  ),
                )
              : closing;
          release.complete();
          await finished;
          expect(events, ['draining', 'drained', 'resource']);
          expect(state.isDisposed, isTrue);
        },
      );
    }

    test(
      'owner cleanup aggregates failures after attempting every resource',
      () async {
        final events = <String>[];
        final owner = _Owner5();
        owner.own(_AsyncResource('first', events, fail: true));
        owner.own(_AsyncResource('second', events, fail: true));

        await expectLater(
          owner.onClose(),
          throwsA(
            isA<LevitDisposalException>().having(
              (error) => error.failures.length,
              'failure count',
              2,
            ),
          ),
        );

        expect(events, <String>['second', 'first']);
        expect(owner.isDisposed, isTrue);
        await owner.disposed;
      },
    );
  });

  group('run guarded async', () {
    group('LevitController.runGuardedAsync', () {
      test('returns result while controller is open', () async {
        final controller = _GuardedController();

        final result = await controller.runGuardedAsync(() async => 42);

        expect(result, 42);
      });

      test(
        'returns null when already closed and discardResultOnClose=true',
        () async {
          final controller = _GuardedController();
          await controller.onClose();

          final result = await controller.runGuardedAsync(() async => 42);

          expect(result, isNull);
        },
      );

      test(
        'returns result when already closed and discardResultOnClose=false',
        () async {
          final controller = _GuardedController();
          await controller.onClose();

          final result = await controller.runGuardedAsync(
            () async => 42,
            discardResultOnClose: false,
          );

          expect(result, 42);
        },
      );

      test('returns null if controller closes before action completes',
          () async {
        final controller = _GuardedController();
        final completer = Completer<int>();

        final future = controller.runGuardedAsync(() async {
          return completer.future;
        });

        await controller.onClose();
        completer.complete(7);

        expect(await future, isNull);
      });

      test('reports error and rethrows', () async {
        final controller = _GuardedController();
        Object? receivedError;

        final future = controller.runGuardedAsync<void>(
          () async => throw StateError('boom'),
          onError: (error, _) => receivedError = error,
        );

        await expectLater(future, throwsA(isA<StateError>()));
        expect(receivedError, isA<StateError>());
      });
    });
  });
}
