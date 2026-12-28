# Testing & `levit_lints`

## Pure Dart Tests

Prefer isolated scopes (`LevitTestScope` or `Levit.runInScope`) over mutating the global root scope:

```dart
import 'package:levit/testing.dart';
import 'package:test/test.dart';

void main() {
  test('uses overridden store and verifies cleanup', () async {
    final harness = LevitTestScope(
      overrides: [
        userStore.overrideWith((ref) => FakeUser(name: 'Test')),
      ],
    );
    addTearDown(harness.dispose);

    final controller = harness.put(CounterController.new);
    controller.increment();
    expect(controller.count(), 1);
    expect(harness.findStore(userStore).name, 'Test');
  });
}
```

Use `harness.track(future)` and `await harness.settle()` when asserting on async work; `addTearDown(harness.dispose)` fails the test if any tracked work or teardown throws.

## Flutter Widget Tests

Attach a `LScopeController` to `LScope` (with a block body in `configure:`) and close it with `closeScopeLifecycleInTest` from `package:levit_flutter/testing.dart`:

```dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter/testing.dart';

void main() {
  testWidgets('updates counter text and disposes cleanly', (tester) async {
    final lifecycle = LScopeController();

    await tester.pumpWidget(
      MaterialApp(
        home: LScope(
          lifecycle: lifecycle,
          configure: (scope) {
            scope.put(CounterController.new);
          },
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

Use a block body `{ scope.put(CounterController.new); }` (or explicit `scope.put<CounterController>(...)`) inside `void` callbacks like `configure:` so Dart never infers `put<void>`.

## Enabling `levit_lints`

`levit_lints` is a native Dart 3.10+ analyzer plugin (`analysis_server_plugin`) with zero runtime dependency. Add it to your root `analysis_options.yaml`:

```yaml
plugins:
  levit_lints:
    version: ^0.5.0
    diagnostics:
      await_levit_lifecycle: true
      avoid_global_levit_in_widgets: true
      discarded_levit_future: true
      must_call_super_levit_lifecycle: true
      unowned_levit_resource: true
      avoid_late_lx_worker: true
      avoid_plain_lx_status_fields: true
      avoid_preconstructed_levit_put: true
      avoid_void_levit_put: true
      avoid_redundant_outer_lwatch: true
      avoid_unscoped_overlay: true
      avoid_inline_reactive_in_builder: true
```

In Flutter CI, use the [workspace activation check](../../../packages/tools/levit_lints/README.md#verify-activation-in-flutter-ci) to verify the plugin is active at every probe path.

### Quick Reference of All 12 Rules

- `must_call_super_levit_lifecycle` — Missing `super.onInit/onBeforeClose/onClose` in `LevitController`.
- `await_levit_lifecycle` — Unawaited async `super.onInit/onBeforeClose/onClose`.
- `discarded_levit_future` — Directly discarded futures from Levit disposal, scope, reactive/worker, async map, loop, and task APIs.
- `unowned_levit_resource` — Discarded subscriptions/timers and unowned reactive/`LevitDisposable`/`LxAsyncMap`/`LevitValueListenable` fields (including eager allocations in `LevitStateMixin` states).
- `avoid_late_lx_worker` — Lazy `late` `LxWorker` fields with inline initializers; create workers in `onInit()`.
- `avoid_plain_lx_status_fields` — Mutable plain `LxStatus` fields or retained `.status` snapshots.
- `avoid_preconstructed_levit_put` — `Levit.put(() => existingOwner)` returning an already constructed owner.
- `avoid_void_levit_put` — `put` inferred as `void` from an arrow-bodied `void` callback; use a block body or `put<C>(...)`.
- `avoid_global_levit_in_widgets` — Global `Levit.find*` inside Flutter `Widget`/`State` classes instead of `context.levit.find*`.
- `avoid_redundant_outer_lwatch` — Returning a root `LWatch` from an `autoWatch: true` `LView` / `LScopedView` / `LView.async`.
- `avoid_unscoped_overlay` — Raw `showDialog` / `showModalBottomSheet` without `LScope.capture` (use `showLevitDialog` / `showLevitModalBottomSheet`).
- `avoid_inline_reactive_in_builder` — Inline reactive allocated inside `LWatch.value` / `LWatch.status` (`LWatch.value(false.lx, ...)`); use `LLocalState` or an owner field.
