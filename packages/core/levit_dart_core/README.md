# levit_dart_core

[![Pub Version](https://img.shields.io/pub/v/levit_dart_core)](https://pub.dev/packages/levit_dart_core)
[![Platforms](https://img.shields.io/badge/platforms-dart-blue)](https://pub.dev/packages/levit_dart_core)
[![License: MIT](https://img.shields.io/badge/license-MIT-purple.svg)](https://opensource.org/licenses/MIT)
[![codecov](https://codecov.io/gh/softilab/levit/graph/badge.svg?token=O8WLU54V7O&flags=levit_dart_core)](https://codecov.io/gh/softilab/levit)

`levit_dart_core` composes `levit_scope` and `levit_reactive` into Levit's unified Dart ownership and lifecycle runtime.

Building an application? Start with [`levit`](https://pub.dev/packages/levit) (pure Dart) or [`levit_flutter`](https://pub.dev/packages/levit_flutter) (Flutter) unless you want core composition APIs without the task, query, loop, and timer utilities in `levit_dart`.

---

## Quick Start

```yaml
dependencies:
  levit_dart_core: ^0.4.0
```

```dart
import 'package:levit_dart_core/levit_dart_core.dart';

class CounterController extends LevitController {
  final count = 0.lx;

  void increment() => count.value++;
}

Future<void> main() async {
  final scope = Levit.createScope('app');

  scope.run(() {
    Levit.put(CounterController.new);
    Levit.find<CounterController>().increment();
  });

  await scope.dispose();
}
```

---

## Resource Ownership & `LevitController`

Extend `LevitController` for feature logic or services that own reactive state, timers, subscriptions, or custom disposables (implement `LevitDisposable` for plain services needing only one `dispose()` method):

```dart
final class SessionService extends LevitController {
  SessionService(Stream<Event> events) {
    own(events.listen(handleEvent));
    own(Timer.periodic(const Duration(minutes: 1), (_) => refresh()));
  }

  void handleEvent(Event event) {}
  void refresh() {}
}
```

- **Auto-linking (enabled by default):** Reactives created in a controller constructor, `onInit()`, or `LevitStore` builder link to their owner automatically. Use `lxComputed`, `lxAsyncComputed`, `lxStream`, and `lxFuture` for `late final` Levit fields (all accept construction-time `name:` and `isSensitive:`). Call `Levit.disableAutoLinking()` only when opting into fully manual ownership.
- **Typed `own(...)`:** Built-in adapters handle Levit reactives, scopes, disposables, `StreamSubscription`, `Timer`, `Sink`, and cleanup callbacks. For third-party types, supply an explicit disposer: `own(client, dispose: (c) => c.close())`.
- **Two-phase ordered teardown (`onBeforeClose` → LIFO `onClose`):** Override `onBeforeClose()` to flush work while owned resources remain open. Always delegate to `super.onInit()`, `await super.onBeforeClose()`, and `await super.onClose()`.
- **Error & re-entrancy safety:** Unawaited async `onInit` failures reach the current `Zone` immediately (or join disposal errors if teardown has already started). Active initializers and rollback callbacks cannot dispose their own owner or scope (`StateError`).
- **Directly registered reactives:** Using `Levit` / `Levit.createScope` initializes reactive disposal so directly registered reactives and factory results close automatically on removal.
- **Debug ownership check:** In debug mode (`assert`), set `LevitController.onRedundantOwnership` to capture stack traces for repeated plain `own()` calls.

---

## Portable State Recipes (`LevitStore` & `LevitAsyncStore`)

`LevitStore` and `LevitAsyncStore` define reusable state recipes identified by definition object plus optional variant `tag`. Child scopes inherit ancestor instances unless `localOnly: true` is passed or a local override is installed via `scope.applyOverrides([...])`:

```dart
final counterStore = LevitStore((_) => 0.lx, name: 'counter');

Future<void> main() async {
  final parent = Levit.createScope('parent');
  try {
    final base = parent.findStore(counterStore);
    final child = parent.createScope('child');
    child.applyOverrides([counterStore.overrideWith((_) => 10.lx)]);

    final local = child.findStore(counterStore);
    print('${base()}, ${local()}'); // 0, 10
  } finally {
    await parent.dispose();
  }
}
```

- Compose stores inside builders with `ref.findStore` / `ref.findAsyncStore` and register cleanup callbacks with `ref.onDispose`.
- Circular store lookups (sync or async) throw `StateError`. Failed builders roll back partially owned resources and retry cleanly on the next lookup.

---

## Testing (`levit_testing.dart`)

Import `package:levit_dart_core/levit_testing.dart` (re-exported by `levit` and `levit_flutter`) for `LevitTestScope`: isolated root scope, typed `overrides:`, explicit `track` / `settle`, and awaited `close()` in `addTearDown` so cleanup failures fail the test.
