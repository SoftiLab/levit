import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter_core/levit_flutter_core.dart';

import '../helpers.dart';

class _GraphObserverMiddleware extends LevitReactiveMiddleware {
  int startedCalls = 0;

  @override
  void Function(LxReactive, LxListenerContext?)? get startedListening =>
      (_, __) => startedCalls++;
  @override
  void Function(LxReactive, LxListenerContext?)? get stoppedListening =>
      (_, __) {};
  @override
  void Function(LxReactive, List<LxReactive>)? get onGraphChange => (_, __) {};
}

void main() {
  setUp(() async {
    await Levit.reset(force: true);
  });

  group('LAsyncView resolution and updates', () {
    testWidgets(
        'a resolver throwing before returning a future uses the error builder',
        (tester) async {
      final failure = StateError('resolve');
      await tester.pumpWidget(MaterialApp(
          home: LView<int>.async(
        resolver: (_) => throw failure,
        error: (_, error) =>
            Text(identical(error, failure) ? 'unavailable' : 'wrong error'),
        builder: (_, value) => Text('$value'),
      )));
      await tester.pumpAndSettle();
      expect(tester.takeException(), same(failure));
      expect(find.text('unavailable'), findsOneWidget);
    });

    testWidgets('LAsyncView constructor resolves existing async dependency', (
      tester,
    ) async {
      final completer = Completer<TestController>();
      Levit.lazyPutAsync(() => completer.future);
      await tester.pumpWidget(
        MaterialApp(
          home: LView<TestController>.async(
            loading: (_) => const Text('Loading...'),
            builder: (context, controller) =>
                Text('Count: ${controller.count}'),
          ),
        ),
      );
      expect(find.text('Loading...'), findsOneWidget);
      completer.complete(TestController()..count = 100);
      await tester.pumpAndSettle();
      expect(find.text('Count: 100'), findsOneWidget);
    });

    testWidgets('LScope.async + LView supports autoWatch: false', (
      tester,
    ) async {
      final controller = TestController();
      final completer = Completer<void>();

      await tester.pumpWidget(
        MaterialApp(
          home: LScope.async(
            configure: (scope) async {
              await completer.future;
              scope.put(() => controller);
            },
            loading: (_) => const Text('Loading...'),
            child: LView<TestController>(
              autoWatch: false,
              builder: (context, c) => Text('Count: ${c.reactiveCount.value}'),
            ),
          ),
        ),
      );

      expect(find.text('Loading...'), findsOneWidget);
      completer.complete();
      await tester.pumpAndSettle();
      expect(find.text('Count: 0'), findsOneWidget);

      controller.reactiveCount.value++;
      await tester.pump();
      expect(find.text('Count: 0'), findsOneWidget);
    });

    testWidgets('fresh async resolver closures do not refetch without args', (
      tester,
    ) async {
      var resolutions = 0;
      Widget stage(String label) => MaterialApp(
            home: LView<String>.async(
              resolver: (_) async {
                resolutions++;
                return label;
              },
              builder: (_, value) => Text(value),
            ),
          );
      await tester.pumpWidget(stage('first'));
      await tester.pumpAndSettle();
      await tester.pumpWidget(stage('second'));
      await tester.pumpAndSettle();
      expect(find.text('first'), findsOneWidget);
      expect(resolutions, 1);
    });

    testWidgets(
        'LAsyncView refetches when args content, length, or nullity changes', (
      tester,
    ) async {
      int callCount = 0;
      Future<int> mockResolver(BuildContext context) async => ++callCount;

      Widget buildWith(List<Object?>? args) => MaterialApp(
            home: LView<int>.async(
              resolver: mockResolver,
              args: args,
              builder: (context, val) => Text('Value: $val'),
              loading: (_) => const Text('Loading...'),
            ),
          );

      await tester.pumpWidget(buildWith(const [1]));
      await tester.pumpAndSettle();
      expect(find.text('Value: 1'), findsOneWidget);

      await tester.pumpWidget(buildWith(const [1]));
      await tester.pumpAndSettle();
      expect(callCount, 1);

      await tester.pumpWidget(buildWith(const [2]));
      await tester.pumpAndSettle();
      expect(find.text('Value: 2'), findsOneWidget);

      await tester.pumpWidget(buildWith(const [2, 3]));
      await tester.pumpAndSettle();
      expect(find.text('Value: 3'), findsOneWidget);

      await tester.pumpWidget(buildWith(const [2, 99]));
      await tester.pumpAndSettle();
      expect(find.text('Value: 4'), findsOneWidget);

      await tester.pumpWidget(buildWith(null));
      await tester.pumpAndSettle();
      expect(find.text('Value: 5'), findsOneWidget);

      await tester.pumpWidget(buildWith(const []));
      await tester.pumpAndSettle();
      expect(find.text('Value: 6'), findsOneWidget);
    });

    testWidgets('LAsyncView updates resolver on didUpdateWidget with new args',
        (
      tester,
    ) async {
      Future<String> resolver1(BuildContext c) async => 'val1';
      Future<String> resolver2(BuildContext c) async => 'val2';
      await tester.pumpWidget(
        MaterialApp(
          home: LView<String>.async(
            resolver: resolver1,
            args: const [1],
            builder: (context, value) => Text(value),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('val1'), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          home: LView<String>.async(
            resolver: resolver2,
            args: const [2],
            builder: (context, value) => Text(value),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('val2'), findsOneWidget);
    });

    testWidgets('LAsyncView supports autoWatch: false', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: LView<String>.async(
            resolver: (context) async => 'no-watch',
            builder: (context, value) => Text(value),
            autoWatch: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('no-watch'), findsOneWidget);
    });

    testWidgets(
      'LView.asyncStore renders the resolved asynchronous store value',
      (tester) async {
        final state = LevitAsyncStore((ref) async => 'hello');
        await tester.pumpWidget(
          MaterialApp(
            home: LView.asyncStore(
              state,
              builder: (context, value) => Text(value),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('hello'), findsOneWidget);
      },
    );

    testWidgets(
      'LView.store resolves its store after asynchronous scope initialization',
      (tester) async {
        final state = LevitStore((ref) => 'async_scoped_val');
        await tester.pumpWidget(
          MaterialApp(
            home: LScope.async(
              configure: (_) async {},
              child:
                  LView.store(state, builder: (context, value) => Text(value)),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('async_scoped_val'), findsOneWidget);
      },
    );
  });

  group('LAsyncView errors, LWatch.status, and global context fallback', () {
    testWidgets('LAsyncView renders custom error builder and reports failure', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: LView<String>.async(
            resolver: (context) async => throw Exception('View Error'),
            builder: (context, value) => Text(value),
            error: (context, err) => Text('Custom Error: $err'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Custom Error'), findsOneWidget);
      expect(tester.takeException(), isException);
    });

    testWidgets('LAsyncView does not report a failure it no longer shows', (
      tester,
    ) async {
      final obsolete = Completer<String>();
      Widget build(int id) => MaterialApp(
            home: LView<String>.async(
              args: [id],
              resolver: (_) => id == 1 ? obsolete.future : Future.value('done'),
              builder: (context, value) => Text(value),
            ),
          );
      await tester.pumpWidget(build(1));
      await tester.pumpWidget(build(2));
      obsolete.completeError(StateError('obsolete'));
      await tester.pumpAndSettle();
      expect(find.text('done'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'LAsyncView throws when neither builder nor buildView is supplied',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: LView<int>.async(resolver: (context) => Future.value(1)),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isA<UnimplementedError>());
      },
    );

    testWidgets(
      'LAsyncView hides resolver details in the default error message',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: LView<int>.async(
              resolver: (context) => Future.error('fail'),
              builder: (context, val) => Text('$val'),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Unable to load data.'), findsOneWidget);
        expect(tester.takeException(), 'fail');
        expect(find.textContaining('fail'), findsNothing);
      },
    );

    testWidgets(
      'LWatch.status renders idle, transitions to success, hides error details, and notifies graph middleware',
      (tester) async {
        final mw = _GraphObserverMiddleware();
        LevitReactiveMiddleware.add(mw);
        addTearDown(() => LevitReactiveMiddleware.remove(mw));

        final status = LxVar<LxStatus<int>>(LxIdle());
        addTearDown(status.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: LWatch.status<int>(
              status,
              onIdle: (_) => const Text('Idle'),
              onSuccess: (val) => Text('Val: $val'),
            ),
          ),
        );
        expect(find.text('Idle'), findsOneWidget);

        status.value = const LxSuccess(42);
        await tester.pump();
        expect(find.text('Val: 42'), findsOneWidget);

        status.value = LxError('err', StackTrace.empty);
        await tester.pump();
        expect(find.text('Unable to load data.'), findsOneWidget);
        expect(find.textContaining('err'), findsNothing);

        final counter = 0.lx;
        addTearDown(counter.dispose);
        await tester.pumpWidget(
          MaterialApp(home: LWatch(() => Text('Count: ${counter.value}'))),
        );
        expect(find.text('Count: 0'), findsOneWidget);
        expect(mw.startedCalls, greaterThan(0));

        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets(
        'LevitBuildContextExtensions fall back to global scope outside LScope',
        (
      tester,
    ) async {
      late Future<String?> missingAsync;
      late bool registered;
      late bool instantiated;
      late bool storeRegistered;
      late bool storeInstantiated;
      late int storeValue;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              missingAsync = context.levit.findOrNullAsync<String>();
              expect(context.levit.isRegistered<String>(), isFalse);
              expect(context.levit.isInstantiated<String>(), isFalse);
              Levit.put(() => 'global');
              registered = context.levit.isRegistered<String>();
              instantiated = context.levit.isInstantiated<String>();
              Levit.lazyPutAsync(() async => 'global_async', tag: 'a');
              final state = LevitStore((ref) => 7);
              storeValue = context.levit.findStore(state);
              storeRegistered = context.levit.isStoreRegistered(state);
              storeInstantiated = context.levit.isStoreInstantiated(state);
              return const SizedBox();
            },
          ),
        ),
      );

      expect(await missingAsync, isNull);
      expect(registered, isTrue);
      expect(instantiated, isTrue);
      expect(storeValue, 7);
      expect(storeRegistered, isTrue);
      expect(storeInstantiated, isTrue);
    });
  });
}
