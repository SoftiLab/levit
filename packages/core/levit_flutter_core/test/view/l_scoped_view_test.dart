import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter_core/levit_flutter_core.dart';

import '../helpers.dart';

class _ReactiveCounter extends LxVar<int> {
  _ReactiveCounter() : super(0);
}

class _ScopedReactiveView extends StatelessWidget {
  final void Function(_ReactiveCounter) onBuild;
  final bool watch;

  const _ScopedReactiveView({required this.onBuild, this.watch = true});

  @override
  Widget build(BuildContext context) {
    return LScopedView<_ReactiveCounter>(
      autoWatch: watch,
      configure: (s) => s.put<_ReactiveCounter>(() => _ReactiveCounter()),
      resolver: (context) => context.levit.find<_ReactiveCounter>(),
      builder: (context, controller) {
        onBuild(controller);
        return Text('Value: ${controller.value}');
      },
    );
  }
}

void main() {
  setUp(() async {
    await Levit.reset(force: true);
  });

  group('LScopedView lifecycle, autoWatch, and fallbacks', () {
    testWidgets('LScopedView creates controller and auto-watches updates', (
      tester,
    ) async {
      _ReactiveCounter? capturedController;
      int buildCount = 0;

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: _ScopedReactiveView(
            onBuild: (c) {
              capturedController = c;
              buildCount++;
            },
          ),
        ),
      );

      expect(find.text('Value: 0'), findsOneWidget);
      expect(buildCount, 1);

      capturedController!.value = 5;
      await tester.pump();

      expect(find.text('Value: 5'), findsOneWidget);
      expect(buildCount, 2);
    });

    testWidgets('LScopedView respects autoWatch: false', (tester) async {
      _ReactiveCounter? capturedController;
      int buildCount = 0;

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: _ScopedReactiveView(
            watch: false,
            onBuild: (c) {
              capturedController = c;
              buildCount++;
            },
          ),
        ),
      );

      expect(find.text('Value: 0'), findsOneWidget);
      expect(buildCount, 1);

      capturedController!.value = 5;
      await tester.pump();

      expect(find.text('Value: 0'), findsOneWidget);
      expect(buildCount, 1);
    });

    testWidgets('LScopedView.put registers, resolves, and isolates tags', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: LScopedView<TestController>.put(
            () => TestController()..count = 42,
            tag: 'scoped',
            builder: (context, controller) =>
                Text('Count: ${controller.count}'),
          ),
        ),
      );
      expect(find.text('Count: 42'), findsOneWidget);
      expect(() => Levit.find<TestController>(tag: 'scoped'), throwsException);
    });

    testWidgets('LScopedView renders orElse when controller is null', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: LScopedView<String>(
            orElse: (context) => const Text('Scoped Fallback UI'),
            builder: (context, controller) => Text('Success: $controller'),
          ),
        ),
      );

      expect(find.text('Scoped Fallback UI'), findsOneWidget);
      expect(find.text('Success'), findsNothing);
    });

    testWidgets(
      'LScopedView throws StateError when controller is null without orElse',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: LScopedView<String>(
              builder: (context, controller) => Text('Success: $controller'),
            ),
          ),
        );

        expect(tester.takeException(), isInstanceOf<StateError>());
      },
    );

    testWidgets('LView renders orElse when resolver returns null', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: LView<String>(
            resolver: (context) => null,
            orElse: (context) => const Text('Fallback UI'),
            builder: (context, controller) => Text('Success: $controller'),
          ),
        ),
      );

      expect(find.text('Fallback UI'), findsOneWidget);
      expect(find.text('Success'), findsNothing);
    });

    testWidgets('LView and LScopedView shorthands resolve sync and async deps',
        (
      tester,
    ) async {
      Levit.put(() => TestController()..count = 42);

      await tester.pumpWidget(
        MaterialApp(
          home: LView<TestController>(
            builder: (context, controller) =>
                Text('Count: ${controller.count}'),
          ),
        ),
      );
      expect(find.text('Count: 42'), findsOneWidget);

      final asyncCompleter = Completer<TestController>();
      Levit.lazyPutAsync<TestController>(
        () => asyncCompleter.future,
        tag: 'async',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: LView<TestController>.async(
            resolver: (context) =>
                context.levit.findAsync<TestController>(tag: 'async'),
            builder: (context, controller) =>
                Text('Async: ${controller.count}'),
            loading: (_) => const Text('Loading...'),
          ),
        ),
      );
      expect(find.text('Loading...'), findsOneWidget);
      asyncCompleter.complete(TestController()..count = 77);
      await tester.pumpAndSettle();
      expect(find.text('Async: 77'), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          home: LScopedView<TestController>(
            configure: (s) =>
                s.put<TestController>(() => TestController()..count = 123),
            builder: (context, controller) =>
                Text('Scoped: ${controller.count}'),
          ),
        ),
      );
      expect(find.text('Scoped: 123'), findsOneWidget);
    });
  });

  group('LevitStore view integration and localOnly contracts', () {
    testWidgets('LView.store resolves and reacts to store state', (
      tester,
    ) async {
      final counter = LevitStore((ref) => 0.lx);

      await tester.pumpWidget(
        LView.store(
          counter,
          builder: (context, count) => Text(
            'Count: ${count.value}',
            textDirection: TextDirection.ltr,
          ),
        ),
      );

      expect(find.text('Count: 0'), findsOneWidget);

      counter.find().value++;
      await tester.pump();
      expect(find.text('Count: 1'), findsOneWidget);
    });

    testWidgets('LScopedView.store creates isolated store instances per scope',
        (
      tester,
    ) async {
      final state = LevitStore((ref) => 'default'.lx);
      LxVar<String>? instanceA;
      LxVar<String>? instanceB;

      await tester.pumpWidget(
        Column(
          children: [
            LScopedView.store(
              state,
              scopeName: 'ScopeA',
              builder: (context, val) {
                instanceA = val;
                return Text('A: ${val.value}',
                    textDirection: TextDirection.ltr);
              },
            ),
            LScopedView.store(
              state,
              scopeName: 'ScopeB',
              builder: (context, val) {
                instanceB = val;
                return Text('B: ${val.value}',
                    textDirection: TextDirection.ltr);
              },
            ),
          ],
        ),
      );

      expect(find.text('A: default'), findsOneWidget);
      expect(find.text('B: default'), findsOneWidget);
      expect(identical(instanceA, instanceB), isFalse);

      instanceA!.value = 'updated';
      await tester.pump();
      expect(find.text('A: updated'), findsOneWidget);
      expect(find.text('B: default'), findsOneWidget);
    });

    for (final scoped in [false, true]) {
      for (final async in [false, true]) {
        for (final localOnly in [false, true]) {
          testWidgets(
            'store view scoped=$scoped async=$async localOnly=$localOnly',
            (tester) async {
              final store = LevitStore((ref) => ref.own(0.lx));
              final asyncStore = LevitStore.async((ref) async => ref.own(0.lx));
              late LevitScope parent;
              late LxVar<int> shared;
              late LxVar<int> local;
              final root = LevitScope.root();
              shared =
                  async ? await asyncStore.findIn(root) : store.findIn(root);
              shared.value = 42;

              Widget view() {
                Widget builder(BuildContext context, LxVar<int> value) {
                  local = value;
                  return Text('${value.value}');
                }

                if (async) {
                  final asyncView = LView.asyncStore(
                    asyncStore,
                    localOnly: localOnly,
                    builder: builder,
                  );
                  return scoped ? LScope(child: asyncView) : asyncView;
                }
                return scoped
                    ? LScopedView.store(
                        store,
                        localOnly: localOnly,
                        builder: builder,
                      )
                    : LView.store(
                        store,
                        localOnly: localOnly,
                        builder: builder,
                      );
              }

              await root.run(() async {
                await tester.pumpWidget(
                  Directionality(
                    textDirection: TextDirection.ltr,
                    child: LScope(
                      configure: (scope) => parent = scope,
                      child: view(),
                    ),
                  ),
                );
                await tester.pumpAndSettle();
              });
              expect(find.text(localOnly ? '0' : '42'), findsOneWidget);
              expect(identical(local, shared), !localOnly);
              await tester.pumpWidget(const SizedBox.shrink());
              await parent.dispose();
              expect(local.isDisposed, localOnly);
              expect(shared.isDisposed, isFalse);
              await root.dispose();
            },
          );
        }
      }
    }
  });
}
