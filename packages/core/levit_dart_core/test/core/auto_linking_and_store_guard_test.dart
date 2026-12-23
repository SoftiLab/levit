import 'package:levit_dart_core/levit_dart_core.dart';
import 'package:test/test.dart';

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
        await v.close();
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

void main() {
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
}

class _ThrowingRefreshController extends LevitController {
  @override
  void refreshOwnedReactivePaths() {
    throw StateError('refresh failed');
  }
}
