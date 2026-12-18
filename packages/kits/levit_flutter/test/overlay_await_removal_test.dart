// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter/levit_testing.dart';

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
  late LevitScopeLifecycleController lifecycle;

  /// Mounts a scope owning [_Workspace] and a launcher that shows the overlay
  /// through [show]. Tapping 'open' records the result in the returned outcome.
  Future<_Outcome> mount(
    WidgetTester tester,
    _Show show, {
    required bool awaitRemoval,
    bool nested = false,
  }) async {
    final outcome = _Outcome();
    lifecycle = LevitScopeLifecycleController();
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
    await tester.fling(find.text('choose'), const Offset(0, 120), 2000);
    await tester.pumpAndSettle();
    expect(find.text('choose'), findsNothing);
    expect(outcome.done, isTrue);
    expect(outcome.value, isNull);
    await unmount(tester);
  });

  testWidgets('awaitRemoval resolves with a zero-duration sheet transition',
      (tester) async {
    final outcome = _Outcome();
    lifecycle = LevitScopeLifecycleController();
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
}
