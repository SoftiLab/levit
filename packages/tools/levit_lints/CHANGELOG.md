## 0.5.0

See the [0.5.0 upgrade guide](https://github.com/softilab/levit/blob/main/docs/using/UPGRADING.md#upgrading-to-levit-050) for migration notes.

### Changed

- Update `avoid_inline_reactive_in_builder` to inspect `LWatch.value` and
  `LWatch.status` static calls and recommend `LLocalState`.
- Update `unowned_levit_resource` and `discarded_levit_future` for `LxAsyncMap`,
  `LScopeController`, and `dispose()`.
- Update `avoid_redundant_outer_lwatch` and setup examples for Levit `0.5.0`.

## 0.4.0

Neither 0.3.1 nor 0.4.0 was published to pub.dev. Their changes ship in 0.5.0.

- Update plugin setup examples for Levit 0.4.0. The lint rules are unchanged.

## 0.3.0

- Add `avoid_inline_reactive_in_builder`, which flags an `LBuilder` or
  `LStatusBuilder` whose source is created inline (`LBuilder(false.lx, ...)`).
  Such a reactive is recreated on every parent rebuild and never closed; use
  `LStateBuilder` or an owner field instead.
- `unowned_levit_resource` now checks Flutter `State` classes that apply
  `LevitStateMixin`. Because a `State` is never auto-linked, it reports
  unowned Levit fields there whether or not they are `late`, including
  `LxWorker` fields, plus discarded timers and subscriptions. Direct references
  to existing fields and variables count as borrowed.
- Add `avoid_void_levit_put`, which flags a Levit `put` whose type was
  inferred as `void` from an arrow-bodied `void` callback, such as
  `configure: (scope) => scope.put(CounterController.new)`. The instance was
  registered under `void` and every lookup of its real type failed.

## 0.2.0

- Align the plugin and installation examples with Levit 0.2.0. The lint
  rules and minimum SDK requirements are unchanged.

## 0.1.1

- Align the plugin version and setup examples with the coordinated release. No lint rules changed.

## 0.1.0

- Publish the native analyzer plugin with supported root-level configuration.
- Support Dart 3.10+ with analyzer 12.1 through 14.x.
- Add awaited lifecycle delegation, scoped widget lookup, and discarded known
  lifecycle/worker future diagnostics, with valid-pattern regression tests.
- Retain ownership, registration and reactive-status rules; remove obsolete
  ownership spellings and correct fixtures.
