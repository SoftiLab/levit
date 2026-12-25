# levit_lints

[![Pub Version](https://img.shields.io/pub/v/levit_lints)](https://pub.dev/packages/levit_lints)
[![Platforms](https://img.shields.io/badge/platforms-dart-blue)](https://pub.dev/packages/levit_lints)
[![License: MIT](https://img.shields.io/badge/license-MIT-purple.svg)](https://opensource.org/licenses/MIT)
[![codecov](https://codecov.io/gh/softilab/levit/graph/badge.svg?token=O8WLU54V7O&flags=levit_lints)](https://codecov.io/gh/softilab/levit)

Native Dart analyzer rules for safe Levit lifecycles, reactive ownership, and widget scoping — with **zero runtime dependency** and **no separate lint runner**.

Designed for both human developers and AI coding agents so lifecycle and scoping mistakes surface immediately during `dart analyze` / `flutter analyze` and in the IDE.

Requires **Dart 3.10+** (Flutter 3.38.1+) for analysis. The analysis server resolves the plugin separately from your app dependencies, so your application can keep its own `analyzer` constraint and lower target SDK.

---

## Enable

Add `levit_lints` to the **root** `analysis_options.yaml` of your package or workspace:

```yaml
plugins:
  levit_lints:
    version: ^0.4.0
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

When developing inside a local checkout of the Levit monorepo, replace `version: ^0.4.0` with `path: /absolute/path/to/levit/packages/tools/levit_lints`.

Restart the Dart analysis server after editing `analysis_options.yaml`, and run `dart analyze --fatal-infos` or `flutter analyze` in CI. Uses Dart's [supported native analyzer plugin mechanism](https://dart.dev/tools/analyzer-plugins).

---

## Rule Catalog (12 Rules)

| Rule | Catches |
| :-- | :-- |
| `must_call_super_levit_lifecycle` | Missing `super.onInit()`, `super.onBeforeClose()`, or `super.onClose()` in `LevitController` overrides. |
| `await_levit_lifecycle` | Async `super.onInit` / `onBeforeClose` / `onClose` calls that are neither awaited nor directly returned (`unawaited(...)` is not accepted). |
| `discarded_levit_future` | Directly discarded futures from Levit disposal, scope (`delete`, `reset`, `runInScope`), reactive/worker cleanup, `LevitAsyncMap`, `LevitLoopEngine`/`LevitLoopService`, and `LevitTaskEngine`/`LevitTaskGroup` APIs. |
| `unowned_levit_resource` | Discarded subscriptions/timers and unowned `late` reactive, `LevitDisposable`, `LevitAsyncMap`, or `LevitValueListenable` fields outside `own(...)` or `lx*` shorthands (and non-`late` / `LxWorker` allocations in `State` classes using `LevitStateMixin`). |
| `avoid_late_lx_worker` | `late` `LxWorker` fields with inline initializers (which never start observing until first read); create workers in `onInit()` instead. |
| `avoid_plain_lx_status_fields` | Mutable plain `LxStatus` fields or retained `.status` snapshots on resource owners. |
| `avoid_preconstructed_levit_put` | `Levit.put(() => existingOwner)` returning an already constructed controller/owner. |
| `avoid_void_levit_put` | A Levit `put` inferred as `void` inside an arrow-bodied `void` callback (`configure: (scope) => scope.put(C.new)`). Use a block body or explicit `put<C>(...)`. |
| `avoid_global_levit_in_widgets` | Global `Levit.find*` calls inside Flutter `Widget` or `State` classes instead of `context.levit.find*`. |
| `avoid_redundant_outer_lwatch` | Returning a root `LWatch` from an `autoWatch: true` `LView`, `LScopedView`, or `LAsyncView`. |
| `avoid_unscoped_overlay` | Raw `showDialog` / `showModalBottomSheet` in Levit Flutter widgets without `LScope.capture` (use `showLevitDialog` / `showLevitModalBottomSheet`). |
| `avoid_inline_reactive_in_builder` | An `LBuilder` / `LStatusBuilder` source allocated inline (`LBuilder(false.lx, ...)`), which resets on every rebuild and leaks; use `LStateBuilder` or an owner field. |

### Scope & Suppression

- The rules are local static checks (not whole-program control-flow or IO cancellation analysis). `unowned_levit_resource` treats direct field references like `widget.controller.count` as borrowed, while allocating getters like `.lx` / `.lxNullable` still require an owner.
- Suppress an intentional exception with a namespaced ignore comment:
  `// ignore: levit_lints/avoid_global_levit_in_widgets`.

---

## Verify Activation in Flutter CI

A passing `dart analyze` alone does not prove the plugin loaded. To verify activation in CI, enable `must_call_super_levit_lifecycle`, copy [scripts/check_flutter_lints.dart](https://github.com/softilab/levit/blob/main/scripts/check_flutter_lints.dart) to `tool/check_flutter_lints.dart`, and run it from your workspace root with Flutter's bundled Dart:

```bash
flutter pub get
dart tool/check_flutter_lints.dart apps/guardian apps/teacher packages/shared
```

*(For a single package, pass `.`.)*

The script writes a temporary probe controller missing `super.onInit()` under each listed member's `lib/`, runs `dart analyze --fatal-infos --format=machine .`, asserts the exact `MUST_CALL_SUPER_LEVIT_LIFECYCLE` diagnostic at each probe path (distinguishing it from Dart's built-in `MUST_CALL_SUPER`), cleans up the probes in `finally`, and then verifies clean analysis. Run it independently from other analysis jobs sharing the checkout.
