import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter_core/levit_flutter_core.dart';

class _RegisteredService implements LevitDisposable {
  _RegisteredService(this.onDispose);
  final VoidCallback onDispose;

  @override
  void dispose() => onDispose();
}

class _StuckController extends LevitController {
  _StuckController(this.onReleased);
  final VoidCallback onReleased;
  final queue = 0.lx;

  @override
  void onInit() {
    super.onInit();
    own(Object(), dispose: (_) => onReleased());
    LxWorker(queue, (_) => Completer<void>().future);
    queue.value++;
  }
}

class _Repository implements LevitDisposable {
  _Repository(this.onReleased);
  final VoidCallback onReleased;

  @override
  void dispose() => onReleased();
}

class _ClosingService extends LevitController {
  _ClosingService(this.onDispose);
  final VoidCallback onDispose;
  bool cancelled = false;
  bool wasDisposed = false;

  @override
  void requestCancel() {
    cancelled = true;
    super.requestCancel();
  }

  @override
  Future<void> onClose() async {
    wasDisposed = true;
    onDispose();
    await super.onClose();
  }
}

void main() {
  Future<void> openAndClose(
    WidgetTester tester,
    void Function(LevitScope scope) configure,
  ) async {
    await tester.pumpWidget(
      LScope(configure: configure, child: const SizedBox()),
    );
    await tester.pumpWidget(const SizedBox());
  }

  group('Scope teardown and stuck cleanup contracts', () {
    testWidgets(
      'unmounting LScope.async during stuck configure finishes within drainTimeout and disposes registered services',
      (tester) async {
        final lifecycle = LScopeController();
        var serviceDisposed = false;

        await tester.pumpWidget(
          LScope.async(
            lifecycle: lifecycle,
            configure: (scope) async {
              scope.drainTimeout = const Duration(milliseconds: 200);
              scope.put(() => _RegisteredService(() => serviceDisposed = true));
              await Completer<void>().future;
            },
            child: const SizedBox(),
          ),
        );
        await tester.pump();

        var closedCompleted = false;
        unawaited(lifecycle.disposed.then((_) => closedCompleted = true));

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pump();

        expect(closedCompleted, isTrue);
        expect(serviceDisposed, isTrue);
        expect(tester.takeException(), isA<LevitDisposalException>());
      },
    );

    testWidgets('a closed screen reports stuck work and releases the rest', (
      tester,
    ) async {
      final released = <String>[];
      await openAndClose(tester, (scope) {
        scope
          ..drainTimeout = const Duration(seconds: 5)
          ..put(() => _Repository(() => released.add('repository')))
          ..put(() => _StuckController(() => released.add('controller')));
      });

      await tester.pump(const Duration(seconds: 4));
      expect(released, isEmpty);

      await tester.pump(const Duration(seconds: 10));
      expect(released, contains('repository'));
      expect(
        tester.takeException().toString(),
        allOf(contains('_StuckController'), contains('did not finish')),
      );
    });

    testWidgets('the default limit leaves no timer behind in a widget test', (
      tester,
    ) async {
      await openAndClose(tester, (scope) {
        scope.put(() => _StuckController(() {}));
      });
      await tester.pump(const Duration(minutes: 10));
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'LScopeController.close rejects inside scope initialization',
      (tester) async {
        final lifecycle = LScopeController();
        Object? caughtError;

        await tester.pumpWidget(
          LScope(
            lifecycle: lifecycle,
            configure: (scope) {
              unawaited(
                lifecycle.dispose().catchError((Object error) {
                  caughtError = error;
                }),
              );
            },
            child: const SizedBox(),
          ),
        );
        await tester.pump();

        expect(caughtError, isA<StateError>());

        await tester.pumpWidget(const SizedBox());
        await lifecycle.dispose();
      },
    );

    testWidgets(
      'unmount during initialization cancels and closes in the owner zone',
      (tester) async {
        final owner = Object();
        final lifecycle = runZoned(
          LScopeController.new,
          zoneValues: {owner: true},
        );
        Object? closeZoneMarker;
        late LevitScope capturedScope;
        late _ClosingService service;

        await tester.pumpWidget(
          LScope(
            lifecycle: lifecycle,
            configure: (scope) {
              capturedScope = scope;
              service = scope.put(
                () => _ClosingService(
                    () => closeZoneMarker = Zone.current[owner]),
              );
            },
            child: const SizedBox(),
          ),
        );
        await tester.pump();

        var closedCompleted = false;
        unawaited(lifecycle.disposed.then((_) => closedCompleted = true));

        await capturedScope.runInitialization(() async {
          await tester.pumpWidget(const SizedBox());
        });
        await tester.pump();

        expect(service.cancelled, isTrue);
        expect(service.wasDisposed, isTrue);
        expect(closeZoneMarker, isTrue);
        expect(capturedScope.isDisposed, isTrue);
        expect(closedCompleted, isTrue);
      },
    );
  });
}
