# Testing & `levit_lints` (Levit 0.1.0)

## Pure Dart Tests

Prefer isolated scopes over mutating and resetting the global root scope:

```dart
import 'package:levit/levit.dart';
import 'package:test/test.dart';

void main() {
  test('increments counter inside an isolated scope', () async {
    await Levit.runInScope(() async {
      final ctrl = Levit.put(() => CounterController());
      ctrl.increment();
      expect(ctrl.count.value, 1);
    });
  });
}
```

For `LevitStore` overrides in unit tests, prefer `LevitTestScope` from `levit_testing.dart` (or create an isolated scope via `Levit.createScope('test')`):

```dart
import 'package:levit/levit_testing.dart';
import 'package:test/test.dart';

void main() {
  test('uses overridden user store', () async {
    final testScope = LevitTestScope(
      overrides: [
        userStore.overrideWith((ref) => FakeUser(name: 'Test')),
      ],
    );
    addTearDown(testScope.close);

    expect(testScope.findStore(userStore).name, 'Test');
  });
}
```

Or with a manual scope:

```dart
final scope = Levit.createScope('test');
addTearDown(scope.dispose);

scope.applyOverrides([
  userStore.overrideWith((ref) => FakeUser(name: 'Test')),
]);
```

## Flutter Widget Tests

Mount an `LScope` with `configure:` and a `LevitScopeLifecycleController`, and close it cleanly with `closeScopeLifecycleInTest` from `package:levit_flutter/levit_testing.dart`:

```dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter/levit_testing.dart';

void main() {
  testWidgets('updates counter text on tap', (tester) async {
    final lifecycle = LevitScopeLifecycleController();

    await tester.pumpWidget(
      MaterialApp(
        home: LScope(
          lifecycle: lifecycle,
          configure: (scope) => scope.put(CounterController.new),
          child: const CounterPage(),
        ),
      ),
    );

    await tester.tap(find.byIcon(Icons.add));
    await tester.pump();
    expect(find.text('1'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await closeScopeLifecycleInTest(
      lifecycle,
      pump: tester.pump,
      runAsync: tester.runAsync,
    );
  });
}
```

## Enabling `levit_lints`

`levit_lints` is a native Dart 3.10+ analyzer plugin (`analysis_server_plugin`) that flags lifecycle, ownership, registration, Flutter scoping, and reactive-status issues directly in the IDE and `dart analyze`.

In your root `analysis_options.yaml`:

```yaml
plugins:
  levit_lints:
    version: ^0.1.0
    diagnostics:
      await_levit_lifecycle: true
      avoid_global_levit_in_widgets: true
      discarded_levit_future: true
      must_call_super_levit_lifecycle: true
      unowned_levit_resource: true
      avoid_late_lx_worker: true
      avoid_plain_lx_status_fields: true
      avoid_preconstructed_levit_put: true
      avoid_redundant_outer_lwatch: true
      avoid_unscoped_overlay: true
```

In Flutter CI, use the [workspace activation check](../../../packages/tools/levit_lints/README.md#verify-activation-in-flutter-ci) to require the Levit lifecycle code at every probe path. An analyzer exit code alone cannot prove activation.

All 10 diagnostics enforced by `levit_lints`:
- `must_call_super_levit_lifecycle` — Missing `super.onInit()` / `super.onBeforeClose()` / `super.onClose()` calls in `LevitController` subclasses.
- `await_levit_lifecycle` — Unawaited async `super.onInit()` / `super.onBeforeClose()` / `super.onClose()` calls.
- `discarded_levit_future` — Directly discarded futures from Levit disposal, scope, reactive/worker cleanup, `LevitAsyncMap`, loop, and task APIs.
- `unowned_levit_resource` — Discarded subscriptions/timers and unowned `late` reactive, `LevitDisposable`, `LevitAsyncMap`, or `LevitValueListenable` fields.
- `avoid_late_lx_worker` — Lazy `late` `LxWorker` fields with an inline initializer that never start observing until read.
- `avoid_plain_lx_status_fields` — Mutable plain `LxStatus` fields or retained `.status` snapshots.
- `avoid_preconstructed_levit_put` — `Levit.put(() => existingOwner)` returning a preconstructed owner.
- `avoid_global_levit_in_widgets` — Global `Levit.find*` inside Flutter `Widget`/`State` classes instead of `context.levit.find*`.
- `avoid_redundant_outer_lwatch` — Returning a root `LWatch` from an `autoWatch: true` `LView` / `LScopedView` / `LAsyncView`.
- `avoid_unscoped_overlay` — Raw `showDialog` / `showModalBottomSheet` inside Levit Flutter widgets without `LScope.capture` (prefer `showLevitDialog` / `showLevitModalBottomSheet`).
