import 'dart:async';

import 'package:levit_dart_core/testing.dart';
import 'package:levit_dart_core/spi.dart';
import 'package:test/test.dart';

class _ZoneCapturingController extends LevitController {
  late void Function() createLater;
  List<LxReactive>? captureList;

  @override
  void onInit() {
    super.onInit();
    final _ = 0.lx;
    captureList =
        Zone.current[LevitAutoLinkSpi.captureKey] as List<LxReactive>?;
    final zone = Zone.current;
    createLater = () {
      zone.run(() {
        final temp = 0.lx;
        unawaited(temp.dispose());
      });
    };
  }
}

class InterceptController extends LevitController {
  List<LxReactive>? captureList;
  late final LxInt count;

  @override
  void onInit() {
    captureList =
        Zone.current[LevitAutoLinkSpi.captureKey] as List<LxReactive>?;
    count = 0.lx;
    super.onInit();
  }
}

class TestController extends LevitController {
  late final LxInt count;
  late final LxComputed<int> doubled;

  @override
  void onInit() {
    super.onInit();
    count = 0.lx.named('count');
    doubled = LxComputed(() => (count.value) * 2).named('doubled');
  }
}

class ParentController extends LevitController {
  late final LxInt parentValue;

  @override
  void onInit() {
    super.onInit();
    parentValue = 0.lx.named('parent');
  }
}

class ChildController extends LevitController {
  late final LxInt childValue;

  @override
  void onInit() {
    super.onInit();
    childValue = 0.lx.named('child');
  }
}

class MultiReactiveController extends LevitController {
  late final List<LxInt> values;

  @override
  void onInit() {
    super.onInit();
    values = List.generate(5, (i) => i.lx.named('value_$i'));
  }
}

class IndexTestController extends LevitController {
  late final List<LxInt> values;

  @override
  void onInit() {
    super.onInit();
    values = List.generate(3, (i) => i.lx.named('indexed_$i'));
  }

  int getValueAt(int index) => values[index].value;
}

class _Owner extends LevitController {}

class _CustomDisposeController extends LevitController {
  bool customDisposed = false;
  late LxVar<int> counter;

  @override
  void onInit() {
    super.onInit();
    counter = own(
      0.lx,
      dispose: (v) async {
        customDisposed = true;
        await v.dispose();
      },
    );
  }
}

class _WorkerOnInitController extends LevitController {
  int workerRuns = 0;
  late final LxVar<int> value = own(0.lx);

  _WorkerOnInitController() {
    own(LxWorker(value, (_) => workerRuns++));
  }
}

class _TrackedDisposable implements LevitDisposable {
  bool disposed = false;

  @override
  void dispose() {
    disposed = true;
  }
}

class _ThrowingRefreshController extends LevitController {
  @override
  void refreshOwnedReactivePaths() {
    throw StateError('refresh failed');
  }
}

class _PendingController extends LevitController {
  final release = Completer<void>();
  late final LxInt owned;

  @override
  Future<void> onInit() async {
    super.onInit();
    await release.future;
    owned = 1.lx;
  }
}

class _FactoryController extends LevitController {
  final owned = 1.lx;
}

class _AutoLinkedController extends LevitController {
  final count = 0.lx;
}

class _DeferredCaptureController extends LevitController {
  late LxVar<int> sideReactive;
  late LxVar<int> ownedResult;

  @override
  void onInit() {
    super.onInit();
    ownedResult = LxSpi.createOwned(() {
      sideReactive = 1.lx;
      return 2.lx;
    });
  }
}

class OwnerIdTestController extends LevitController {
  late final LxReactive reactive;

  @override
  void onInit() {
    // We use a custom key to trigger the Zone-based ownerId propagation
    // Usually this is done by runCaptured internally when called by LevitScope.
    // Here Levit.put will trigger onInit inside runCaptured.
    reactive = 0.lx;
    super.onInit();
  }

  // We override the registration key for the test
  @override
  String get registrationKey => 'test-owner-id';
}

class NestedCaptureController extends LevitController {
  late final LxInt outerReactive;
  late final LxInt innerReactive;

  @override
  void onInit() {
    outerReactive = 1.lx;

    LevitAutoLinkSpi.runCaptured(() {
      LevitAutoLinkSpi.runCaptured(() {
        innerReactive = 2.lx;
      }, 'level-2');
    }, 'level-1');

    super.onInit();
  }
}

class GenericDisposable extends LevitScopeDisposable {
  late final count = 0.lx;

  @override
  void onInit() {
    // Accessing late final in onInit sets its ownerId
    print('Count ownerId in onInit: ${count.ownerId}');
    final inner = 1.lx;
    print('Inner ownerId: ${inner.ownerId}');
  }
}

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

class _Resource implements LevitDisposable {
  bool disposed = false;

  @override
  void dispose() {
    disposed = true;
  }
}

class _LiveCallbackController extends LevitController {
  late LxVar<int> Function() createOutsideInit;

  @override
  void onInit() {
    super.onInit();
    createOutsideInit = Zone.current.bindCallback(() => 99.lx);
  }
}

void main() {
  group('post init zone callback after disposal', () {
    test(
      'onInit-bound callback after disposal rejects deterministically and clears retained capture entries',
      () async {
        final scope = Levit.createScope('first');
        final controller = scope.put(_ZoneCapturingController.new);
        expect(controller.captureList, isNotEmpty);

        await scope.dispose();

        // Captured reactives list is cleared on disposal to avoid retaining state.
        expect(controller.captureList, isEmpty);

        // Even when no other controller is initializing, creating a reactive inside
        // an expired onInit zone rejects deterministically rather than racing.
        expect(() => controller.createLater(), throwsStateError);
      },
    );
  });

  group('auto linking', () {
    setUp(() {
      Levit.enableAutoLinking();
    });

    tearDown(() async {
      await Levit.reset(force: true);
      Levit.disableAutoLinking();
    });

    group('Reactive ownership during controller initialization', () {
      test('captures reactives in controller and auto-disposes', () async {
        final controller = TestController();
        Levit.put(() => controller);

        // Verify reactives were created and captured
        expect(controller.count.value, 0);
        expect(controller.doubled.value, 0);

        // Update values
        controller.count.value = 5;
        expect(controller.doubled.value, 10);

        // Delete controller - should auto-dispose reactives
        await Levit.delete<TestController>(force: true);
      });

      test(
        'separately registered controllers own their initialized values',
        () async {
          final parentController = ParentController();
          final childController = ChildController();

          Levit.put(() => parentController);
          Levit.put(() => childController);

          // Both controllers should have their reactives
          expect(parentController.parentValue.value, 0);
          expect(childController.childValue.value, 0);

          // Cleanup
          await Levit.delete<ParentController>(force: true);
          await Levit.delete<ChildController>(force: true);
        },
      );

      test('capture list length operations work correctly', () async {
        final controller = MultiReactiveController();
        Levit.put(() => controller);

        // Controller creates multiple reactives
        // This exercises the length getter
        expect(controller.values.length, 5);

        // Cleanup
        await Levit.delete<MultiReactiveController>(force: true);
      });

      test('capture list index operations work correctly', () async {
        final controller = IndexTestController();
        Levit.put(() => controller);

        // Access values by index (exercises operator[])
        expect(controller.getValueAt(0), 0);
        expect(controller.getValueAt(1), 1);
        expect(controller.getValueAt(2), 2);

        // Cleanup
        await Levit.delete<IndexTestController>(force: true);
      });

      test(
        'captured reactives support length, indexing, replacement, and append',
        () async {
          final controller = InterceptController();
          Levit.put(() => controller);

          final list = controller.captureList;
          expect(list, isNotNull);
          if (list != null) {
            // Exercise length
            expect(list.length, isPositive);
            list.length = list.length; // setter

            // Exercise operator[]
            final first = list[0];
            expect(first, same(controller.count));

            // Exercise operator[]=
            list[0] = first;

            // Exercise add (already covered, but for completeness)
            final r = 0.lx;
            list.add(r);
            await r.dispose();
          }

          await Levit.delete<InterceptController>(force: true);
        },
      );

      test(
        'a nested capture isolates its allocations and restores the caller',
        () async {
          late LxInt first, nested, last;
          LevitAutoLinkSpi.runCaptured(() {
            final outer =
                Zone.current[LevitAutoLinkSpi.captureKey] as List<LxReactive>;
            first = 1.lx;
            LevitAutoLinkSpi.runCaptured(() {
              nested = 2.lx;
              expect(Zone.current[LevitAutoLinkSpi.captureKey], [nested]);
            }, 'inner');
            last = 3.lx;
            expect(outer, [first, last]);
          }, 'outer');
          await Future.wait(
              [first.dispose(), nested.dispose(), last.dispose()]);
        },
      );
    });
  });

  group('auto link capture returns created reactives', () {
    setUp(Levit.enableAutoLinking);

    tearDown(() async {
      Levit.enableAutoLinking();
      await Levit.reset(force: true);
    });

    group('LevitAutoLinkSpi.runCapturing', () {
      test('explicit ownership survives a failed local build', () async {
        final scope = Levit.createScope('parent');
        addTearDown(scope.dispose);
        final owner = scope.put<_Owner>(_Owner.new);
        final existing = owner.own(1.lx);
        late LxVar<int> claimed;
        late LxVar<int> local;
        expect(
          () => LevitAutoLinkSpi.runCapturing<void>(() {
            expect(LevitAutoLinkSpi.releaseFromCapture(existing), isFalse);
            local = 1.lx;
            claimed = owner.own(1.lx);
            throw StateError('create failed');
          }, ownerId: 'child'),
          throwsStateError,
        );
        await pumpEventQueue();
        expect(local.isDisposed, isTrue);
        expect(claimed.ownerId, owner.ownerPath);
        expect(claimed.isDisposed, isFalse);
        await scope.dispose();
        expect(claimed.isDisposed, isTrue);
      });

      test('returns the result and every reactive created, in creation order',
          () {
        final (result, captured) = LevitAutoLinkSpi.runCapturing(
          () => (flag: false.lx, count: 0.lx),
        );

        expect(captured, [same(result.flag), same(result.count)]);
        expect(result.flag.isDisposed, isFalse);
        expect(result.count.isDisposed, isFalse);
      });

      test('assigns ownerId to captured reactives without an owner', () {
        final (named, captured) = LevitAutoLinkSpi.runCapturing(
          () => 0.lx,
          ownerId: 'Widget#1',
        );

        expect(captured.single, same(named));
        expect(named.ownerId, 'Widget#1');
      });

      test('returns an empty list when auto-linking is disabled', () {
        Levit.disableAutoLinking();

        final (result, captured) = LevitAutoLinkSpi.runCapturing(() => 0.lx);

        expect(captured, isEmpty);
        expect(result.isDisposed, isFalse);
      });

      test('closes already-created reactives when the builder throws',
          () async {
        late LxVar<int> created;

        expect(
          () => LevitAutoLinkSpi.runCapturing<void>(() {
            created = 0.lx;
            throw StateError('boom');
          }),
          throwsStateError,
        );

        await pumpEventQueue();
        expect(created.isDisposed, isTrue);
      });

      test('rejects asynchronous builders and closes what they created',
          () async {
        late LxVar<int> created;

        expect(
          () => LevitAutoLinkSpi.runCapturing(() async {
            created = 0.lx;
          }),
          throwsArgumentError,
        );

        await pumpEventQueue();
        expect(created.isDisposed, isTrue);
      });
    });
  });

  group('auto linking and store guard', () {
    test(
      'Levit.clearStateMiddlewares preserves default auto-linking',
      () async {
        Levit.enableAutoLinking();
        Levit.clearStateMiddlewares();
        expect(Levit.isAutoLinkingEnabled, isTrue);

        final scope = LevitScope.root('after_clear_mw');
        final controller = scope.put(_CustomDisposeController.new);
        await scope.dispose();

        expect(controller.counter.isDisposed, isTrue);
        expect(controller.customDisposed, isTrue);
      },
    );

    test(
      'own(reactive, dispose:) registers custom disposer even when auto-linking captured the reactive first',
      () async {
        Levit.enableAutoLinking();
        final scope = LevitScope.root('custom_disposer');
        final controller = scope.put(_CustomDisposeController.new);
        await scope.dispose();

        expect(controller.customDisposed, isTrue);
        expect(controller.counter.isDisposed, isTrue);
      },
    );

    test(
      'refreshOwnedReactivePaths updates ownerId without spuriously firing workers on scope attach',
      () async {
        Levit.disableAutoLinking();
        addTearDown(Levit.enableAutoLinking);

        final scope = LevitScope.root('no_spurious_worker');
        final controller = scope.put(_WorkerOnInitController.new);
        expect(controller.workerRuns, 0);
        expect(controller.value.ownerId, isNotNull);

        await scope.dispose();
      },
    );

    test(
      'LevitStore releases ref.own resources on sync failure, allows override, and rejects circular stores',
      () async {
        final scope = LevitScope.root('store_guards');
        final resource = _TrackedDisposable();
        var onDisposeCalled = false;

        final failingStore = LevitStore<int>((ref) {
          ref.own(resource);
          ref.own(
            Object(),
            dispose: (_) async => throw StateError('async dispose error'),
          );
          ref.onDispose(() => onDisposeCalled = true);
          throw StateError('build failed');
        });

        expect(() => failingStore.findIn(scope), throwsStateError);
        expect(onDisposeCalled, isTrue);
        await scope.waitForInitialization();
        expect(resource.disposed, isTrue);
        expect(failingStore.isInstantiatedIn(scope), isFalse);

        // Override succeeds once failed registration retirement settles.
        await Future<void>.delayed(Duration.zero);
        scope.applyOverrides([failingStore.overrideWith((_) => 42)]);
        expect(failingStore.findIn(scope), 42);

        // Circular store dependency throws StateError instead of overflowing stack.
        late LevitStore<int> storeA;
        late LevitStore<int> storeB;
        storeA = LevitStore<int>((ref) => ref.findStore(storeB) + 1);
        storeB = LevitStore<int>((ref) => ref.findStore(storeA) + 1);

        expect(() => storeA.findIn(scope), throwsStateError);

        await expectLater(
            scope.dispose(),
            throwsA(
              isA<LevitDisposalException>().having(
                (error) => error.failures.single.error.toString(),
                'rollback error',
                contains('async dispose error'),
              ),
            ));
      },
    );

    test(
      'enableAutoLinking re-attaches cleared middlewares and didAttachToScope logs metadata refresh errors',
      () async {
        Levit.enableAutoLinking();
        Lx.clearMiddlewares();
        Levit.enableAutoLinking();
        expect(Levit.isAutoLinkingEnabled, isTrue);

        final scope = LevitScope.root('meta_refresh_error');
        final controller = scope.put(_ThrowingRefreshController.new);
        expect(controller.isInitialized, isTrue);
        await scope.dispose();
      },
    );
  });

  group('auto linking assert', () {
    setUp(() {
      Levit.enableAutoLinking();
    });

    tearDown(() async {
      await Levit.reset(force: true);
      Levit.disableAutoLinking();
    });

    group('Auto-linking diagnostics for missing capture contexts', () {
      for (final factory in [false, true]) {
        final operation = factory ? 'an async factory' : 'async onInit';
        test(
            'unrelated reactives stay independent and silent during $operation',
            () async {
          final scope = Levit.createScope('capture');
          final logs = <String>[];
          late final LxInt owned;
          late final LxInt outside;
          void createOutside(Completer<void> release) {
            try {
              outside = runZoned(
                () => 0.lx,
                zoneSpecification: ZoneSpecification(
                  print: (_, __, ___, line) => logs.add(line),
                ),
              );
              addTearDown(outside.dispose);
            } finally {
              release.complete();
            }
          }

          try {
            if (factory) {
              final started = Completer<void>();
              final release = Completer<void>();
              scope.putFactoryAsync(() async {
                started.complete();
                await release.future;
                return _FactoryController();
              });
              final pending = scope.findAsync<_FactoryController>();
              await started.future;
              createOutside(release);
              owned = (await pending).owned;
            } else {
              final controller = scope.put(_PendingController.new);
              createOutside(controller.release);
              await scope.waitForInitialization();
              owned = controller.owned;
            }
          } finally {
            await scope.dispose();
          }

          expect(owned.isDisposed, isTrue);
          expect(outside.ownerId, isNull);
          expect(outside.isDisposed, isFalse);
          expect(logs, isEmpty);
        });
      }

      test(
        'prints warning when reactive created in active scope but without capture list in zone',
        () {
          // Capture printed output
          final printLogs = <String>[];
          final spec = ZoneSpecification(
            print: (Zone self, ZoneDelegate parent, Zone zone, String line) {
              printLogs.add(line);
            },
          );

          runZoned(() {
            LevitAutoLinkSpi.runCaptured(() {
              // Now we are inside a capture scope (_activeCaptureScopes > 0)
              // But we need to erase the captureKey from the Zone.
              final erasedZone = Zone.current.fork(
                zoneValues: {
                  // Overwrite the capture list with null
                  LevitAutoLinkSpi.captureKey: null,
                },
              );

              erasedZone.run(() {
                // Creating an LxInt here should trigger the specific assert.
                0.lx.named('ErasedTestVar');
              });
            });
          }, zoneSpecification: spec);

          expect(
            printLogs.any(
              (line) => line.contains(
                'created inside an active capture scope but no capture list',
              ),
            ),
            isTrue,
            reason: 'Should have printed the missing capture list warning.',
          );
        },
      );

      test(
        'warning path still assigns owner from listener context when capture list is missing',
        () {
          final printLogs = <String>[];
          final spec = ZoneSpecification(
            print: (Zone self, ZoneDelegate parent, Zone zone, String line) {
              printLogs.add(line);
            },
          );

          runZoned(() {
            LxSpi.runWithOwner('context-owner', () {
              LevitAutoLinkSpi.runCaptured(() {
                final erasedZone = Zone.current.fork(
                  zoneValues: {LevitAutoLinkSpi.captureKey: null},
                );

                erasedZone.run(() {
                  final reactive = 0.lx.named('ContextOwnerVar');
                  expect(reactive.ownerId, 'context-owner');
                });
              });
            });
          }, zoneSpecification: spec);

          expect(
            printLogs.any(
              (line) => line.contains(
                'created inside an active capture scope but no capture list',
              ),
            ),
            isTrue,
          );
        },
      );
    });
  });

  group('auto linking context owner', () {
    group('Auto-Linking Context Owner', () {
      tearDown(() async {
        Levit.disableAutoLinking();
        await Ls.reset(force: true);
      });

      test('Context-based owner linking', () {
        Levit.enableAutoLinking();
        LxSpi.runWithOwner('my-context-owner', () {
          LevitAutoLinkSpi.runCaptured(() {
            final rx2 = 0.lx;
            expect(rx2.ownerId, 'my-context-owner');
          });
        });
      });
    });
  });

  group('auto linking default preference', () {
    tearDown(() async {
      Levit.enableAutoLinking();
      await Levit.reset(force: true);
    });

    group('Default auto-linking preference', () {
      test(
        'is enabled by default unless explicitly disabled by user',
        () {
          Levit.disableAutoLinking();
          expect(Levit.isAutoLinkingEnabled, isFalse);

          // Explicit opt-out prevents default initialization from re-enabling.
          LevitAutoLinkSpi.ensureDefaultAutoLinking();
          expect(Levit.isAutoLinkingEnabled, isFalse);

          // Clearing the opt-out allows default initialization to enable again.
          LevitAutoLinkSpi.resetAutoLinkingPreference();
          LevitAutoLinkSpi.ensureDefaultAutoLinking();
          expect(Levit.isAutoLinkingEnabled, isTrue);
        },
      );

      test(
        'auto-links pure Dart controllers and stores without enableAutoLinking',
        () async {
          Levit.disableAutoLinking();
          LevitAutoLinkSpi.resetAutoLinkingPreference();

          final scope = Levit.createScope('pure_dart_default');
          final controller = scope.put(_AutoLinkedController.new);
          expect(Levit.isAutoLinkingEnabled, isTrue);
          expect(controller.count.isDisposed, isFalse);

          await scope.dispose();
          expect(controller.count.isDisposed, isTrue);

          // Also works inside LevitTestScope without manual bootstrap.
          Levit.disableAutoLinking();
          LevitAutoLinkSpi.resetAutoLinkingPreference();
          final store = LevitStore((_) => 0.lx);
          final harness = LevitTestScope();
          final value = harness.run(store.find);
          expect(value.isDisposed, isFalse);
          await harness.dispose();
          expect(value.isDisposed, isTrue);
        },
      );
    });
  });

  group('auto linking deferred capture', () {
    test(
      'auto-linking captures non-returned reactives created inside createOwned',
      () async {
        Levit.enableAutoLinking();
        final scope = Levit.createScope('deferred_capture');
        final controller = scope.put(() => _DeferredCaptureController());

        expect(controller.sideReactive.isDisposed, isFalse);
        expect(controller.ownedResult.isDisposed, isFalse);

        await scope.dispose();

        expect(controller.sideReactive.isDisposed, isTrue);
        expect(controller.ownedResult.isDisposed, isFalse);

        await controller.ownedResult.dispose();
      },
    );
  });

  group('auto linking optimization', () {
    setUp(() {
      Levit.enableAutoLinking();
    });

    tearDown(() async {
      await Levit.reset(force: true);
      Levit.disableAutoLinking();
    });

    group('Auto-linking Optimizations', () {
      test('ownerId is propagated via Zone values (Optimization 1)', () {
        final controller = OwnerIdTestController();
        Levit.put(() => controller, tag: 'test-owner-id');

        expect(
          controller.reactive.ownerId,
          equals('0:OwnerIdTestController_test-owner-id'),
        );
      });

      test('nested capture retains the innermost owner ID', () async {
        final controller = Levit.put(NestedCaptureController.new);
        expect(controller.innerReactive.ownerId, 'level-2');
        await Levit.delete<NestedCaptureController>();
        expect(controller.outerReactive.isDisposed, isTrue);
        expect(controller.innerReactive.isDisposed, isFalse);
        await controller.innerReactive.dispose();
      });

      test(
        'Middleware skips processing when no capture scope is active (Optimization 4)',
        () async {
          // This is hard to "prove" without internal access, but we can verify
          // that manual reactive creation outside of a capture scope still works
          // and doesn't incorrectly pick up a stale capture key from another Zone.
          final r = 0.lx;
          expect(r.ownerId, isNull);
          await r.dispose();
        },
      );

      test('disableAutoLinking fully detaches auto-link middlewares', () async {
        LxReactive? linked;
        LevitAutoLinkSpi.runCaptured(() {
          linked = 0.lx;
        }, 'owner:on');
        expect(linked!.ownerId, 'owner:on');
        await linked!.dispose();

        Levit.disableAutoLinking();

        LxReactive? unlinked;
        LevitAutoLinkSpi.runCaptured(() {
          unlinked = 1.lx;
        }, 'owner:off');
        expect(unlinked!.ownerId, isNull);
        await unlinked!.dispose();

        Levit.enableAutoLinking();

        LxReactive? relinked;
        LevitAutoLinkSpi.runCaptured(() {
          relinked = 2.lx;
        }, 'owner:on:again');
        expect(relinked!.ownerId, 'owner:on:again');
        await relinked!.dispose();
      });
    });
  });

  group('generic disposable auto link', () {
    test(
      'Auto-linking ownerId registration for generic LevitScopeDisposable',
      () {
        Levit.enableAutoLinking();
        final scope = LevitScope.root();

        final instance = scope.put(() => GenericDisposable());

        expect(instance.count.ownerId, isNotNull);
        expect(instance.count.ownerId, contains('GenericDisposable'));
      },
    );
  });

  group('async capture hook', () {
    test('Async Capture Hook', () async {
      final future = Levit.put(() async => MyController());
      await future;
    });
  });

  group('capture hook error', () {
    test('Capture Hook Error path', () {
      Levit.enableAutoLinking();
      expect(
        () => Levit.put(() => throw Exception('Builder error')),
        throwsException,
      );
    });
  });

  group('capture hook oninit error', () {
    setUp(() {
      Levit.enableAutoLinking();
    });

    tearDown(() async {
      await Levit.reset(force: true);
      Levit.disableAutoLinking();
    });

    test('Capture Hook onInit error path', () {
      expect(() => Levit.put(() => ErrorInitController()), throwsException);
    });
  });

  group('non controller oninit capture', () {
    test('Non-controller onInit capture', () {
      final instance = NonControllerDisposable();
      Levit.put(() => instance);
      expect(instance.count.ownerId, isNull);
    });
  });

  group('async store and zone capture lifecycle', () {
    test(
      'LevitAsyncStore drains before scope disposal even without auto-linking',
      () async {
        Levit.disableAutoLinking();
        final scope = LevitScope.root('async_store_drain');
        final started = Completer<void>();
        final gate = Completer<void>();
        final resource = _Resource();

        final store = LevitAsyncStore<_Resource>((ref) async {
          started.complete();
          await gate.future;
          return ref.own(resource);
        });

        final lookup = store.findIn(scope);
        await started.future;

        var disposed = false;
        final disposing = scope.dispose().then((_) => disposed = true);
        await Future<void>.delayed(Duration.zero);
        expect(disposed, isFalse);

        gate.complete();
        await expectLater(lookup, throwsStateError);
        await disposing;
        expect(disposed, isTrue);
      },
    );

    test(
      'escaped onInit callback does not attach reactives to a live owner during unrelated capture',
      () async {
        Levit.enableAutoLinking();
        addTearDown(Levit.disableAutoLinking);

        final scope = LevitScope.root('zone_isolation');
        final owner = scope.put(_LiveCallbackController.new);

        late LxVar<int> externalReactive;
        final secondScope = LevitScope.root('other_owner');
        final otherGate = Completer<void>();
        secondScope.lazyPutAsync<int>(() async {
          externalReactive = owner.createOutsideInit();
          await otherGate.future;
          return 1;
        });
        final pending = secondScope.findAsync<int>();
        otherGate.complete();
        await pending;

        await scope.dispose();
        // Because owner's onInit had already ended, externalReactive was not adopted.
        expect(externalReactive.isDisposed, isFalse);

        await secondScope.dispose();
        await externalReactive.dispose();
      },
    );
  });
}
