import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter/testing.dart';

import '../example/lib/countdown_interop.dart';

class CounterController extends LevitController {
  final count = 0.lx;
  void increment() => count.value++;
}

class _SpyChangeNotifier extends ChangeNotifier {
  bool disposed = false;

  @override
  void dispose() {
    disposed = true;
    super.dispose();
  }
}

class _SearchController extends LevitController {
  late final queryController = own(TextEditingController(text: 'levit'));
  late final spy = own(_SpyChangeNotifier());
}

class _StreamControllerOwner extends LevitController {
  _StreamControllerOwner(this._stream);

  final Stream<int> _stream;

  @override
  void onInit() {
    super.onInit();
    own(_stream.listen((_) {}));
  }
}

class _SessionWriter extends LevitController with LevitTasksMixin {
  @override
  int get maxConcurrentTasks => 1;
}

class _FailingCloseOwner extends LevitController {
  @override
  Future<void> onClose() async {
    await super.onClose();
    await Future<void>.value();
    throw StateError('async close failed');
  }
}

void main() {
  group('documentation contract', () {
    testWidgets('documented Flutter bootstrap and scoped counter', (
      tester,
    ) async {
      Levit.enableAutoLinking();
      late CounterController controller;
      await tester.pumpWidget(
        MaterialApp(
          home: LScopedView<CounterController>.put(
            () => controller = CounterController(),
            builder: (context, value) => TextButton(
              onPressed: value.increment,
              child: Text('${value.count()}'),
            ),
          ),
        ),
      );
      await tester.tap(find.byType(TextButton));
      await tester.pump();
      expect(find.text('1'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await controller.disposed;
      expect(controller.count.isDisposed, isTrue);
      Levit.disableAutoLinking();
    });
  });

  testWidgets('session replacement drains an observed write before reopening',
      (tester) async {
    final lifecycle = LScopeController();
    final release = Completer<void>();
    final events = <String>[];
    Widget session(int version) => LScope(
          lifecycle: lifecycle,
          args: [version],
          configure: (scope) {
            scope.drainTimeout = null;
            events.add('open $version');
            scope.put(_SessionWriter.new);
          },
          child: Builder(builder: (context) {
            final writer = context.levit.find<_SessionWriter>();
            return LWatch(() => Text(
                  writer.isBusy() ? 'busy' : 'idle',
                  textDirection: TextDirection.ltr,
                ));
          }),
        );

    await tester.pumpWidget(session(1));
    final writer = lifecycle.scope!.find<_SessionWriter>();
    final write = writer.runLatestOrNull<int>('save', (_) async {
      events.add('write');
      await release.future;
      events.add('finish');
      return 1;
    });
    await tester.pumpAndSettle();
    expect(find.text('busy'), findsOneWidget);

    await tester.pumpWidget(session(2));
    await tester.pump(const Duration(minutes: 1));
    expect(events, ['open 1', 'write']);
    expect(writer.isClosing, isTrue);

    release.complete();
    await tester.pumpAndSettle();
    expect(await write, isNull);
    expect(writer.isClosed, isTrue);
    expect(events, ['open 1', 'write', 'finish', 'open 2']);
    expect(find.text('idle'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await lifecycle.dispose();
  });

  group('flutter test scope change notifier', () {
    test(
      'LevitTestScope from levit_flutter initializes ChangeNotifier disposal automatically',
      () async {
        final harness = LevitTestScope();
        final controller = harness.run(
          () => harness.scope.put(_SearchController.new),
        );

        expect(controller.queryController.text, 'levit');
        expect(controller.spy.disposed, isFalse);

        await harness.dispose();

        expect(controller.spy.disposed, isTrue);
        expect(
          () => controller.queryController.addListener(() {}),
          anyOf(throwsFlutterError, throwsStateError),
        );
      },
    );
  });

  group('value listenable kit', () {
    testWidgets(
      'kit exports the adapter and feature teardown closes the countdown example',
      (tester) async {
        Levit.enableAutoLinking();
        addTearDown(Levit.disableAutoLinking);
        await tester.pumpWidget(const CountdownInteropApp());
        final context = tester.element(
          find.byType(ValueListenableBuilder<Duration>),
        );
        final controller = context.levit.find<CountdownInteropController>();
        final display = controller.display as LevitValueListenable<Duration>;
        expect(find.text('5.0 s'), findsOneWidget);
        await tester.tap(find.text('Pause'));
        await tester.pump();
        expect(controller.countdown.isPaused, isTrue);
        await tester.tap(find.text('Resume'));
        expect(controller.countdown.isRunning, isTrue);
        await tester.tap(find.text('Stop'));
        await tester.pump();
        expect(
            controller.countdown.remaining.value, const Duration(seconds: 5));
        await tester.pumpWidget(const SizedBox.shrink());
        await controller.disposed;
        expect(display.isDisposed, isTrue);
        expect(controller.countdown.isDisposed, isTrue);
        expect(controller.countdown.remaining.isDisposed, isTrue);
      },
    );
  });

  group('close scope lifecycle in test helper', () {
    testWidgets(
      'closeScopeLifecycleInTest awaits broadcast StreamSubscription teardown inside FakeAsync',
      (tester) async {
        final streamController = StreamController<int>.broadcast();
        addTearDown(streamController.close);

        final lifecycle = LScopeController();
        late _StreamControllerOwner owner;

        await tester.pumpWidget(
          LScope(
            lifecycle: lifecycle,
            configure: (scope) {
              owner = scope.put(
                () => _StreamControllerOwner(streamController.stream),
              );
            },
            child: const SizedBox.shrink(),
          ),
        );
        await tester.pump();
        expect(owner.isDisposed, isFalse);

        await tester.pumpWidget(const SizedBox.shrink());
        await closeScopeLifecycleInTest(
          lifecycle,
          pump: tester.pump,
          runAsync: tester.runAsync,
        );

        expect(owner.isDisposed, isTrue);
      },
    );

    testWidgets(
      'closeScopeLifecycleInTest rethrows asynchronous close errors cleanly',
      (tester) async {
        final lifecycle = LScopeController();

        await tester.pumpWidget(
          LScope(
            lifecycle: lifecycle,
            configure: (scope) {
              scope.put(_FailingCloseOwner.new);
            },
            child: const SizedBox.shrink(),
          ),
        );
        await tester.pump();

        final captured = <FlutterErrorDetails>[];
        final previousOnError = FlutterError.onError;
        FlutterError.onError = captured.add;
        try {
          await expectLater(
            closeScopeLifecycleInTest(
              lifecycle,
              pump: tester.pump,
              runAsync: tester.runAsync,
            ),
            throwsA(isA<LevitDisposalException>()),
          );
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
        } finally {
          FlutterError.onError = previousOnError;
        }
      },
    );
  });
}
