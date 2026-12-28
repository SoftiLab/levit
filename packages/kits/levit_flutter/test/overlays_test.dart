import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter/testing.dart';
import 'package:levit_flutter/utilities.dart';

class _PageController extends LevitController {
  final value = 'Hello'.lx;
}

class _LifecycleProbeController extends LevitController
    with LevitAppLifecycleMixin {
  int resumedCalls = 0;

  @override
  void onAppResumed() {
    resumedCalls++;
  }
}

class _AppAndLoopController extends LevitController
    with LevitLoopMixin, LevitLoopLifecycleMixin, LevitAppLifecycleMixin {}

class _Workspace extends LevitController {}

typedef _Show = Future<int?> Function(
  BuildContext context,
  WidgetBuilder builder, {
  required bool awaitRemoval,
});

Future<int?> _dialog(
  BuildContext context,
  WidgetBuilder builder, {
  required bool awaitRemoval,
}) =>
    showLevitDialog<int>(
      context: context,
      builder: builder,
      awaitRemoval: awaitRemoval,
    );

Future<int?> _sheet(
  BuildContext context,
  WidgetBuilder builder, {
  required bool awaitRemoval,
}) =>
    showLevitModalBottomSheet<int>(
      context: context,
      builder: builder,
      awaitRemoval: awaitRemoval,
    );

/// Records how an overlay future completed.
class _Outcome {
  bool done = false;
  int? value;
}

void main() {
  group('overlays', () {
    testWidgets('showLevitDialog preserves page scope for find',
        (tester) async {
      const buttonKey = Key('open_dialog');

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(splashFactory: NoSplash.splashFactory),
          home: LScope.put(
            () => _PageController(),
            child: Builder(
              builder: (context) {
                return Scaffold(
                  body: const Center(child: Text('Page')),
                  floatingActionButton: FloatingActionButton(
                    key: buttonKey,
                    onPressed: () {
                      showLevitDialog(
                        context: context,
                        builder: (dialogContext) {
                          try {
                            final controller =
                                dialogContext.levit.find<_PageController>();
                            return AlertDialog(
                              content: Text('Found: ${controller.value()}'),
                            );
                          } catch (_) {
                            return const AlertDialog(
                              content: Text('Error: Exception'),
                            );
                          }
                        },
                      );
                    },
                  ),
                );
              },
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(buttonKey));
      await tester.pumpAndSettle();

      expect(find.text('Found: Hello'), findsOneWidget);
    });

    testWidgets('showLevitModalBottomSheet preserves page scope for find', (
      tester,
    ) async {
      const buttonKey = Key('open_sheet');

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(splashFactory: NoSplash.splashFactory),
          home: LScope.put(
            () => _PageController(),
            child: Builder(
              builder: (context) {
                return Scaffold(
                  body: const Center(child: Text('Page')),
                  floatingActionButton: FloatingActionButton(
                    key: buttonKey,
                    onPressed: () {
                      showLevitModalBottomSheet(
                        context: context,
                        builder: (sheetContext) {
                          try {
                            final controller =
                                sheetContext.levit.find<_PageController>();
                            return SizedBox(
                              height: 120,
                              child: Center(
                                child: Text('Found: ${controller.value()}'),
                              ),
                            );
                          } catch (_) {
                            return const SizedBox(
                              height: 120,
                              child: Center(child: Text('Error: Exception')),
                            );
                          }
                        },
                      );
                    },
                  ),
                );
              },
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(buttonKey));
      await tester.pumpAndSettle();

      expect(find.text('Found: Hello'), findsOneWidget);
    });
  });

  group('overlays and lifecycle mixins', () {
    test('lifecycle mixins forward pending cleanup and its failure', () async {
      final controller = _AppAndLoopController();
      final release = Completer<void>();
      final error = StateError('resource cleanup failed');
      controller.own(() async {
        await release.future;
        throw error;
      });

      final closing = controller.onClose();
      expect(controller.onClose(), same(closing));
      final check = expectLater(
        closing,
        throwsA(isA<LevitDisposalException>().having(
          (e) => e.failures.single.error,
          'resource error',
          same(error),
        )),
      );
      release.complete();
      await check;
    });

    testWidgets(
      'showLevitDialog keeps captured scope after launching widget unmounts',
      (tester) async {
        final showLauncher = true.lx;
        final rebuildDialog = 0.lx;

        await tester.pumpWidget(
          MaterialApp(
            home: LScope(
              configure: (s) => s.put<String>(() => 'captured-value'),
              child: LWatch(() {
                if (!showLauncher.value) {
                  return const Scaffold(body: Text('replaced'));
                }
                return Scaffold(
                  body: Builder(
                    builder: (launcherContext) => ElevatedButton(
                      onPressed: () {
                        unawaited(
                          showLevitDialog<void>(
                            context: launcherContext,
                            builder: (dialogContext) => LWatch(() {
                              final tick = rebuildDialog.value;
                              final value = dialogContext.levit.find<String>();
                              return AlertDialog(
                                content: Text('$value:$tick'),
                              );
                            }),
                          ),
                        );
                      },
                      child: const Text('open'),
                    ),
                  ),
                );
              }),
            ),
          ),
        );

        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        expect(find.text('captured-value:0'), findsOneWidget);

        // Unmount the launcher widget while the dialog remains open, then rebuild dialog.
        showLauncher.value = false;
        await tester.pumpAndSettle();
        rebuildDialog.value = 1;
        await tester.pumpAndSettle();

        expect(find.text('captured-value:1'), findsOneWidget);
        await showLauncher.dispose();
        await rebuildDialog.dispose();
      },
    );

    testWidgets(
      'LevitAppLifecycleMixin detaches on requestCancel and ignores double onInit leak',
      (tester) async {
        final controller = _LifecycleProbeController();
        controller.onInit();
        controller.onInit();

        tester.binding
            .handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        expect(controller.resumedCalls, 1);

        controller.requestCancel();
        tester.binding
            .handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        expect(controller.resumedCalls, 1);

        await controller.onClose();
      },
    );
  });

  group('overlay await removal', () {
    late LScopeController lifecycle;

    /// Mounts a scope owning [_Workspace] and a launcher that shows the overlay
    /// through [show]. Tapping 'open' records the result in the returned outcome.
    Future<_Outcome> mount(
      WidgetTester tester,
      _Show show, {
      required bool awaitRemoval,
      bool nested = false,
    }) async {
      final outcome = _Outcome();
      lifecycle = LScopeController();
      final Widget button = Builder(
        builder: (context) => ElevatedButton(
          onPressed: () async {
            final owner = context.levit.find<_Workspace>();
            final value = await show(
              context,
              (inner) {
                expect(inner.levit.find<_Workspace>(), same(owner));
                // Only the button hits: taps elsewhere reach the barrier.
                return Center(
                  child: Material(
                    child: ElevatedButton(
                      onPressed: () => Navigator.of(inner).pop(7),
                      child: const Text('choose'),
                    ),
                  ),
                );
              },
              awaitRemoval: awaitRemoval,
            );
            outcome
              ..value = value
              ..done = true;
          },
          child: const Text('open'),
        ),
      );
      final launcher = nested
          ? Navigator(
              onGenerateRoute: (_) => MaterialPageRoute<void>(
                builder: (_) => Scaffold(body: button),
              ),
            )
          : button;
      await tester.pumpWidget(
        MaterialApp(
          home: LScope(
            lifecycle: lifecycle,
            configure: (scope) => scope.put<_Workspace>(_Workspace.new),
            child: Scaffold(body: launcher),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('choose'), findsOneWidget);
      return outcome;
    }

    Future<void> unmount(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await closeScopeLifecycleInTest(
        lifecycle,
        pump: tester.pump,
        runAsync: tester.runAsync,
      );
    }

    for (final (name, show) in [('dialog', _dialog), ('sheet', _sheet)]) {
      group('$name overlay', () {
        testWidgets('by default resolves at pop while content is still mounted',
            (tester) async {
          final outcome = await mount(tester, show, awaitRemoval: false);
          await tester.tap(find.text('choose'));
          await tester.pump();
          expect(outcome.done, isTrue);
          expect(outcome.value, 7);
          expect(find.text('choose'), findsOneWidget);
          await tester.pumpAndSettle();
          await unmount(tester);
        });

        testWidgets('awaitRemoval resolves with the value after content leaves',
            (tester) async {
          final outcome = await mount(tester, show, awaitRemoval: true);
          await tester.tap(find.text('choose'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));
          // The exit transition is running: the content is still mounted.
          expect(find.text('choose'), findsOneWidget);
          expect(outcome.done, isFalse);

          await tester.pumpAndSettle();
          expect(find.text('choose'), findsNothing);
          expect(outcome.done, isTrue);
          expect(outcome.value, 7);
          await unmount(tester);
        });

        testWidgets('awaitRemoval resolves with null after a barrier dismissal',
            (tester) async {
          final outcome = await mount(tester, show, awaitRemoval: true);
          await tester.tapAt(const Offset(5, 5));
          await tester.pump();
          expect(outcome.done, isFalse);
          await tester.pumpAndSettle();
          expect(find.text('choose'), findsNothing);
          expect(outcome.done, isTrue);
          expect(outcome.value, isNull);
          await unmount(tester);
        });

        testWidgets('awaitRemoval resolves with null after a back navigation',
            (tester) async {
          final outcome = await mount(tester, show, awaitRemoval: true);
          final navigator = tester.state<NavigatorState>(
            find.byType(Navigator).last,
          );
          navigator.maybePop();
          await tester.pump();
          expect(outcome.done, isFalse);
          await tester.pumpAndSettle();
          expect(outcome.done, isTrue);
          expect(outcome.value, isNull);
          await unmount(tester);
        });

        testWidgets('awaitRemoval works on a nested navigator', (tester) async {
          final outcome = await mount(
            tester,
            show,
            awaitRemoval: true,
            nested: true,
          );
          await tester.tap(find.text('choose'));
          await tester.pump();
          expect(outcome.done, isFalse);
          await tester.pumpAndSettle();
          expect(outcome.done, isTrue);
          expect(outcome.value, 7);
          await unmount(tester);
        });

        testWidgets('awaitRemoval does not keep the owning scope alive',
            (tester) async {
          final outcome = await mount(tester, show, awaitRemoval: true);
          final scope = lifecycle.scope;
          expect(scope, isNotNull);
          // Unmount the whole app while the overlay is open.
          await unmount(tester);
          expect(scope?.isDisposed, isTrue);
          expect(find.text('choose'), findsNothing);
          // As with Flutter's own overlays, a route torn down with its navigator
          // never pops, so the wait stays pending instead of holding the scope.
          expect(outcome.done, isFalse);
        });
      });
    }

    testWidgets('awaitRemoval resolves after a sheet is dragged down',
        (tester) async {
      final outcome = await mount(tester, _sheet, awaitRemoval: true);
      // Cross the dismissal threshold even if the last move has zero velocity.
      final height = tester.getSize(find.byType(BottomSheet)).height;
      await tester.drag(find.text('choose'), Offset(0, height));
      await tester.pumpAndSettle();
      expect(find.text('choose'), findsNothing);
      expect(outcome.done, isTrue);
      expect(outcome.value, isNull);
      await unmount(tester);
    });

    testWidgets('awaitRemoval resolves with a zero-duration sheet transition',
        (tester) async {
      final outcome = _Outcome();
      lifecycle = LScopeController();
      final instant = AnimationController(
        vsync: const TestVSync(),
        duration: Duration.zero,
        reverseDuration: Duration.zero,
      );
      addTearDown(instant.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: LScope(
            lifecycle: lifecycle,
            configure: (scope) => scope.put<_Workspace>(_Workspace.new),
            child: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () async {
                    final value = await showLevitModalBottomSheet<int>(
                      context: context,
                      awaitRemoval: true,
                      transitionAnimationController: instant,
                      builder: (inner) => ElevatedButton(
                        onPressed: () => Navigator.of(inner).pop(3),
                        child: const Text('choose'),
                      ),
                    );
                    outcome
                      ..value = value
                      ..done = true;
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('choose'));
      await tester.pumpAndSettle();
      expect(find.text('choose'), findsNothing);
      expect(outcome.done, isTrue);
      expect(outcome.value, 3);
      await unmount(tester);
    });
  });
}
