import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:levit_dart_core/testing.dart';
import 'package:levit_scope/spi.dart';
import 'package:test/test.dart';

import '../helpers.dart';

class ThrowingDisposable {
  void dispose() => throw Exception('Dispose failed');
}

class ThrowingCancelable {
  void cancel() => throw Exception('Cancel failed');
}

class ThrowingCloseable {
  void close() => throw Exception('Close failed');
}

class TestController2 extends LevitController {
  void addCustomReactive(LxReactive rx) {
    own(rx);
  }
}

class CustomReactive implements LxReactive<int> {
  @override
  String? ownerId;

  @override
  String? name;

  @override
  int get value => 0;

  set value(int v) {}

  @override
  Future<void> dispose() async {}

  @override
  void refresh() {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class ThrowingReactive implements LxReactive<int> {
  ThrowingReactive({this.throwOnRefresh = false, this.throwOnClose = false});

  final bool throwOnRefresh;
  final bool throwOnClose;

  @override
  String? ownerId;

  @override
  String? name;

  @override
  int get value => 0;

  @override
  Future<void> dispose() async {
    if (throwOnClose) {
      throw StateError('close fail');
    }
  }

  @override
  void refresh() {
    if (throwOnRefresh) {
      throw StateError('refresh fail');
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class TestController3 extends LevitController {}

class _ReentrantCloseController extends LevitController {
  _ReentrantCloseController({
    required this.onBeforeAction,
    required this.onCloseAction,
  });

  final Future<void> Function(LevitController self)? onBeforeAction;
  final Future<void> Function(LevitController self)? onCloseAction;
  Object? beforeError;
  Object? closeError;

  @override
  Future<void> onBeforeClose() async {
    if (onBeforeAction != null) {
      try {
        await onBeforeAction!(this);
      } catch (e) {
        beforeError = e;
      }
    }
    await super.onBeforeClose();
  }

  @override
  Future<void> onClose() async {
    if (onCloseAction != null) {
      try {
        await onCloseAction!(this);
      } catch (e) {
        closeError = e;
      }
    }
    await super.onClose();
  }
}

class _Editor extends LevitController {
  final draft = ''.lx;
  var releases = 0;

  @override
  void onInit() {
    super.onInit();
    own(Object(), dispose: (_) {
      releases++;
    });
    throw StateError('Editor unavailable');
  }
}

class _AbandonableChild implements LevitDisposable, LevitDrainAbandonable {
  bool abandoned = false;
  bool disposed = false;

  @override
  void markDrainAbandoned() => abandoned = true;

  @override
  void dispose() => disposed = true;
}

class _StuckDrainController extends LevitController {
  bool siblingClosed = false;
  late final LxVar<int> state;
  late final _AbandonableChild abandonableChild;

  @override
  void onInit() {
    super.onInit();
    state = own(0.lx);
    abandonableChild = own(_AbandonableChild());
    own(Object(), dispose: (_) => siblingClosed = true);
  }

  @override
  Future<void> onBeforeClose() async {
    await Completer<void>().future;
    await super.onBeforeClose();
  }
}

void main() {
  group('controller', () {
    setUp(() async {
      await Levit.reset(force: true);
    });

    group('LevitController (Pure Dart)', () {
      test('lifecycle hooks are called', () async {
        final controller = TestController();

        expect(controller.isInitialized, isFalse);
        controller.onInit();
        expect(controller.isInitialized, isTrue);

        expect(controller.closeCalled, isFalse);
        await controller.onClose();
        expect(controller.closeCalled, isTrue);
      });

      test('isClosed is alias for isDisposed', () async {
        final controller = TestController();

        expect(controller.isDisposed, isFalse);

        await controller.onClose();

        expect(controller.isDisposed, isTrue);
      });

      test('initialized getter works', () {
        final ctrl = TestController();
        expect(ctrl.isInitialized, isFalse);
        ctrl.onInit();
        expect(ctrl.isInitialized, isTrue);
      });
    });

    group('LevitController own', () {
      test('disposes StreamSubscription on close', () async {
        final controller = TestController();

        // Wrapped in TrackingSubscription and cancelled by controller.onClose().
        // ignore: cancel_subscriptions
        final stream = Stream.value(1).listen((_) {});
        final sub = TrackingSubscription(stream);
        controller.own(sub);

        await controller.onClose();

        expect(sub.cancelCalled, isTrue);
      });

      test('disposes watch closure on close', () async {
        final controller = TestController();
        final count = 0.lx;
        bool disposed = false;

        final disposeFunc = LxWorker(count, (_) {});
        controller.own(() {
          disposeFunc();
          disposed = true;
        });

        expect(disposed, isFalse);

        await controller.onClose();

        expect(disposed, isTrue);
      });

      test('disposes LxFuture on close', () async {
        final controller = TestController();
        final future = LxFuture<int>(Future.value(42));

        controller.own(future);

        await Future.delayed(Duration.zero);

        await controller.onClose();

        expect(() => future.dispose(), returnsNormally);
      });

      test('calls Function on close', () async {
        final controller = TestController();
        bool functionCalled = false;

        controller.own(() => functionCalled = true);

        await controller.onClose();

        expect(functionCalled, isTrue);
      });

      test('prevents double close', () async {
        final controller = TestController();
        int closeCount = 0;

        controller.own(() => closeCount++);

        await controller.onClose();
        await controller.onClose();

        expect(closeCount, 1);
      });

      test('onClose sets isDisposed', () async {
        final controller = TestController();

        expect(controller.isDisposed, isFalse);

        await controller.onClose();

        expect(controller.isDisposed, isTrue);
        expect(controller.closeCalled, isTrue);
      });

      test('disposes LxStream on close', () async {
        final controller = TestController();
        final streamController = StreamController<int>.broadcast();
        final stream = LxStream(streamController.stream);

        controller.own(stream);

        await controller.onClose();

        expect(() => stream.dispose(), returnsNormally);
        streamController.close();
      });

      test('disposes LxComputed on close', () async {
        final controller = TestController();
        final count = 0.lx;
        final computed = LxComputed(() => count.value * 2);

        controller.own(computed);

        await controller.onClose();

        await Future.delayed(Duration.zero);
        expect(() => computed.dispose(), returnsNormally);
      });
    });
  });

  group('controller disposal edge cases', () {
    group('LevitController Disposal Edge Cases', () {
      test('own handles Timer and Sink', () async {
        final controller = TestController();
        final timer = Timer(const Duration(hours: 1), () {});
        controller.own(timer);

        // Owned and closed via controller.own(sc.sink) in controller.onClose().
        // ignore: close_sinks
        final sc = StreamController<int>.broadcast();
        controller.own(sc.sink);

        await controller.onClose();
        expect(timer.isActive, false);
        expect(sc.isClosed, true);
      });

      test('own handles StreamSubscription', () async {
        final controller = TestController();
        var cancelCalled = false;
        final streamController = StreamController<int>.broadcast(
          onCancel: () {
            cancelCalled = true;
          },
        );
        final subscription = streamController.stream.listen((_) {});
        controller.own(subscription);

        await controller.onClose();
        await Future<void>.delayed(Duration.zero);

        expect(cancelCalled, isTrue);
        await streamController.close();
      });

      test('own aggregates exceptions after cleanup', () async {
        final controller = TestController();

        controller.own(ThrowingDisposable(),
            dispose: (value) => value.dispose());
        controller.own(ThrowingCancelable(),
            dispose: (value) => value.cancel());
        controller.own(ThrowingCloseable(), dispose: (value) => value.close());

        await expectLater(
          controller.onClose(),
          throwsA(
            isA<LevitDisposalException>().having(
              (error) => error.failures.length,
              'failure count',
              3,
            ),
          ),
        );
        expect(controller.isClosed, isTrue);
      });

      test('identical objects are not added twice', () async {
        final controller = TestController();
        final timer = Timer(Duration.zero, () {});
        controller.own(timer);
        controller.own(timer);
        await controller.onClose();
      });
    });
  });

  group('levit controller edge cases', () {
    test('LevitController updates ownerId for non-LxBase LxReactive items', () {
      final controller = TestController2();
      // Simulate manual construction without scope

      // Create a reactive that is strictly LxReactive but NOT LxBase
      // Note: implementing LxReactive directly
      final customReactive = CustomReactive();
      expect(customReactive.ownerId, isNull);

      controller.addCustomReactive(customReactive);

      // Manually trigger didAttachToScope as Levit.put would
      // We can use a mock scope or a real one. Real one is easier.
      final scope = LevitScope.root();
      controller.didAttachToScope(scope, key: 'custom_ctrl');

      // Verification:
      // The controller should have updated the ownerId of customReactive
      // matching the logic at controller.dart:86-87
      expect(customReactive.ownerId, '${scope.id}:custom_ctrl');
    });

    test('didAttachToScope swallows reactive refresh failures', () {
      final controller = TestController2();
      final reactive = ThrowingReactive(throwOnRefresh: true);
      controller.addCustomReactive(reactive);

      final scope = LevitScope.root();
      expect(
        () => controller.didAttachToScope(scope, key: 'refresh_fail'),
        returnsNormally,
      );
      expect(reactive.ownerId, '${scope.id}:refresh_fail');
    });

    test('onClose aggregates disposal failures from reactive close', () async {
      final controller = TestController2();
      controller.addCustomReactive(ThrowingReactive(throwOnClose: true));

      await expectLater(
        controller.onClose(),
        throwsA(isA<LevitDisposalException>()),
      );
      expect(controller.isClosed, isTrue);
    });
  });

  group('levit controller lifecycle', () {
    group('Controller initialization and disposal', () {
      test('Properties reflect state', () async {
        final controller = TestController3();

        expect(controller.isInitialized, false);
        expect(controller.isClosed, false);
        expect(controller.registrationKey, null);

        controller.onInit();
        expect(controller.isInitialized, true);

        await controller.onClose();
        expect(controller.isClosed, true);

        // Simulate scope attachment (normally done by DI)
        final scope = LevitScope.root();
        controller.didAttachToScope(scope, key: 'testKey');
        expect(controller.registrationKey, 'testKey');
      });
    });
  });

  group('reentrant teardown guard', () {
    const limit = Duration(seconds: 1);

    test(
        'calling scope.dispose or drain inside onBeforeClose throws StateError promptly',
        () async {
      final scope = Levit.createScope('reentrant-before')..drainTimeout = null;
      final controller = scope.put(
        () => _ReentrantCloseController(
          onBeforeAction: (self) async {
            await scope.dispose();
          },
          onCloseAction: null,
        ),
      );

      await scope.dispose().timeout(limit);
      expect(controller.beforeError, isA<StateError>());
    });

    test(
        'calling drain inside onBeforeClose throws StateError instead of deadlocking',
        () async {
      final scope = Levit.createScope('reentrant-drain')..drainTimeout = null;
      final controller = scope.put(
        () => _ReentrantCloseController(
          onBeforeAction: (self) async {
            await self.drain();
          },
          onCloseAction: null,
        ),
      );

      await scope.dispose().timeout(limit);
      expect(controller.beforeError, isA<StateError>());
    });

    test('calling scope.dispose inside onClose throws StateError promptly',
        () async {
      final scope = Levit.createScope('reentrant-close')..drainTimeout = null;
      final controller = scope.put(
        () => _ReentrantCloseController(
          onBeforeAction: null,
          onCloseAction: (self) async {
            await scope.dispose();
          },
        ),
      );

      await scope.dispose().timeout(limit);
      expect(controller.closeError, isA<StateError>());
    });

    test(
        'outer onBeforeClose can dispose an unrelated inner controller cleanly',
        () async {
      final outerScope = Levit.createScope('outer');
      final innerScope = Levit.createScope('inner');
      final inner = innerScope.put(
        () => _ReentrantCloseController(
          onBeforeAction: null,
          onCloseAction: null,
        ),
      );
      outerScope.put(
        () => _ReentrantCloseController(
          onBeforeAction: (_) => innerScope.dispose(),
          onCloseAction: null,
        ),
      );

      await outerScope.dispose().timeout(limit);
      expect(inner.isDisposed, isTrue);
    });
  });

  group('factory resource rollback', () {
    test('failed factory controllers release owned and auto-linked resources',
        () async {
      final harness = LevitTestScope();
      addTearDown(harness.dispose);
      final editors = <_Editor>[];
      harness.putFactory(() {
        final editor = _Editor();
        editors.add(editor);
        return editor;
      });
      for (var i = 0; i < 3; i++) {
        expect(() => harness.find<_Editor>(), throwsStateError);
      }
      await harness.settle();
      for (final editor in editors) {
        expect(editor.isDisposed, isTrue);
        expect(editor.draft.isDisposed, isTrue);
        expect(editor.releases, 1);
      }
      await harness.dispose();
      expect(editors.map((editor) => editor.releases), [1, 1, 1]);
    });
  });

  group('timed out drain closes owned resources', () {
    test(
      'timed-out controller drain closes sibling owned resources without a second timeout',
      () {
        fakeAsync((clock) {
          final scope = Levit.createScope('stuck-drain')
            ..drainTimeout = const Duration(milliseconds: 60);
          final controller = scope.put(_StuckDrainController.new);

          LevitDisposalException? failure;
          unawaited(scope.dispose().onError<LevitDisposalException>((error, _) {
            failure = error;
          }));
          clock.elapse(const Duration(milliseconds: 59));
          expect(failure, isNull);
          expect(controller.abandonableChild.abandoned, isFalse);
          expect(controller.siblingClosed, isFalse);

          clock.elapse(const Duration(milliseconds: 1));
          expect(failure?.failures.single.error, isA<TimeoutException>());
          expect(controller.abandonableChild.abandoned, isTrue);
          expect(controller.abandonableChild.disposed, isTrue);
          expect(controller.siblingClosed, isTrue);
          expect(controller.state.isDisposed, isTrue);
        });
      },
    );
  });

  group('controller lifecycle', () {
    setUp(() => Levit.reset(force: true));
    tearDown(() => Levit.reset(force: true));

    group('LevitController Scope Access', () {
      test('scope property is null initially', () {
        final controller = TestController3();
        expect(controller.scope, isNull);
      });

      test('scope is set after resolution via DI', () {
        final scope = Levit.createScope('test_scope');
        scope.put(() => TestController3());

        final controller = scope.find<TestController3>();

        expect(controller.scope, equals(scope));
        expect(controller.scope!.name, contains('test_scope'));
      });

      test('manual didAttachToScope sets scope', () {
        final controller = TestController3();
        final scope = Levit.createScope('manual');

        controller.didAttachToScope(scope);

        expect(controller.scope, equals(scope));
      });
    });
  });
}
