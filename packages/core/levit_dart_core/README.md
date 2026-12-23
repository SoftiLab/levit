# levit_dart_core

[![Pub Version](https://img.shields.io/pub/v/levit_dart_core)](https://pub.dev/packages/levit_dart_core)
[![Platforms](https://img.shields.io/badge/platforms-dart-blue)](https://pub.dev/packages/levit_dart_core)
[![License: MIT](https://img.shields.io/badge/license-MIT-purple.svg)](https://opensource.org/licenses/MIT)
[![codecov](https://codecov.io/gh/softilab/levit/graph/badge.svg?token=O8WLU54V7O&flags=levit_dart_core)](https://codecov.io/gh/softilab/levit)

## Purpose & Scope

`levit_dart_core` composes `levit_scope` and `levit_reactive` into Levit's
unified Dart lifecycle and ownership layer.

Building an application? Start with [`levit`](https://pub.dev/packages/levit)
(pure Dart) or [`levit_flutter`](https://pub.dev/packages/levit_flutter)
(Flutter) unless you want core composition APIs without the task/query/timer
utilities in `levit_dart`. `levit_flutter_core` also re-exports this package for
Flutter convenience.

This package owns:

- `Levit`: unified facade over scoped DI, reactive batching, and middleware.
- `LevitController`: lifecycle-aware ownership unit with `own(...)`,
  `lx*` shorthands (`lxComputed`, `lxAsyncComputed`, `lxStream`, `lxFuture`),
  `onInit`, `onBeforeClose`, and `onClose`.
- `LevitStore` and `LevitAsyncStore`: portable, typed per-scope state recipes.
- `package:levit_dart_core/levit_testing.dart`: `LevitTestScope` for isolated
  override testing and awaited teardown.

## Getting Started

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
    Levit.put(() => CounterController());
    Levit.find<CounterController>().increment();
  });

  await scope.dispose();
}
```

## Resource Ownership & Lifecycle Hooks

Use `Levit.createScope` or the `Levit` facade to initialize the kit's
reactive disposal adapter. A directly registered reactive then closes on
removal, even with auto-linking disabled. The same rule applies to factory
results. Keep borrowed reactives with their existing owner. The standalone
`levit_scope` package has no dependency on the reactive runtime.
Extend `LevitController` whenever a controller or service owns reactives,
timers, subscriptions, or custom disposables (or implement `LevitDisposable`
for simple 1-method `dispose()` services):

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

- **Typed `own(...)`:** Built-in reactives, Levit disposables, `StreamSubscription`,
  `Timer`, `Sink`, and cleanup callbacks are adapted automatically. For
  third-party types, pass an explicit disposer:
  `own(resource, dispose: (r) => r.dispose())` (no reflective method-name
  guessing).
- **Auto-linking (enabled by default):** Reactives created during
  construction/init of any returned `LevitController` (and inside `LevitStore`
  builders) link to their owner automatically, while nested dependency lookups
  keep their own registration's lifetime. A pending async factory or `onInit`
  captures only its own work. Creating a reactive in an unrelated context
  leaves its ownership unchanged and emits no capture warning.
  Use `lxComputed`, `lxAsyncComputed`,
  `lxStream`, and `lxFuture` for `late final` fields. A field owned this way
  stays with the controller even when a Flutter widget's local state builder
  initializes it on first read. Call
  `Levit.disableAutoLinking()` only if opting into fully manual ownership.
- **Ordered cleanup (`onBeforeClose` → LIFO `onClose`):** Override
  `onBeforeClose` for async preparation that must complete before owned
  resources close (closing is already active; new resources cannot be owned).
  Always delegate to `super.onInit()`, `await super.onBeforeClose()`, and
  `await super.onClose()`.
- **Asynchronous `onInit`:** Nobody awaits it, so an error reaches the current
  `Zone` when it happens. If teardown has already started, the error is part of
  the disposal failure instead.
- **Self-disposal guard:** Captured async initializers cannot dispose their own
  owner or containing scope (`StateError`). Request cancellation inside the
  initializer and await disposal externally. During failed factory cleanup,
  drain and close callbacks also get a `StateError` if they await their own
  registration's removal or the registering scope's initialization or disposal.
- **Aliases:** Use `Levit.bindExisting<Port, Implementation>()` to bind multiple
  interfaces to one owned singleton. If a setup hook throws, lazy bindings
  retain their aliases and retry with a fresh instance. A failed `put` removes
  the binding and its aliases together.

## Waiting during recomputation

Controller and store `lxAsyncComputed` helpers enter `LxWaiting` on first
activation. Pass `emitWaitingOnRecompute: true` to enter it again on each
recomputation with the previous value retained. The default keeps the
previous status. Custom overrides and `LevitRef` implementations must accept
`bool? emitWaitingOnRecompute` in 0.4.0 and forward
`emitWaitingOnRecompute ?? showWaiting`. The deprecated `showWaiting` alias
remains available until 0.5.0.

## Stores & Scoped Overrides

Circular store lookups raise `StateError`, including cycles between pending
async builds. When a synchronous builder throws, the caller gets that error
immediately. Await scope disposal to finish rollback in reverse ownership
order and observe any cleanup failures in `LevitDisposalException`.
When an asynchronous builder fails, every waiting caller gets the error and the
next lookup builds again.
`LevitStore` and `LevitAsyncStore` define reusable state recipes identified by
the definition object plus optional variant tag. Child scopes inherit an
ancestor store by default unless `localOnly: true` or a local override is
installed via `scope.applyOverrides([...])`:

```dart
final counterStore = LevitStore((_) => 0.lx, name: 'counter');

Future<void> main() async {
  final parent = Levit.createScope('parent');
  try {
    final base = parent.findStore(counterStore);
    final child = parent.createScope('child');
    child.applyOverrides([counterStore.overrideWith((_) => 10.lx)]);

    final local = child.findStore(counterStore);
    print('${base.value}, ${local.value}'); // 0, 10
  } finally {
    await parent.dispose();
  }
}
```

Compose stores inside builders with `ref.findStore` / `ref.findAsyncStore` and
register async teardown callbacks with `ref.onDispose`.

## Testing

Import `package:levit_dart_core/levit_testing.dart` (re-exported by `levit` and
`levit_flutter`) for `LevitTestScope(overrides: [...])` (with direct `put`,
`lazyPut`, `find`, and `findStore` helpers), explicit future tracking
(`track` / `settle`), and awaited `close()` in `addTearDown` so cleanup
failures fail the test.

## Design Principles

- **Explicit ownership:** scopes own registrations; controllers and stores own cleanup.
- **Deterministic lifecycle:** awaited `onBeforeClose` → LIFO disposal with aggregated errors.
- **Pure Dart portability:** usable in shared domain logic, servers, and CLIs.

Runtime inspectors can use `LevitAutoLinkSpi.isStoreInstance` from
`package:levit_dart_core/spi.dart` to recognize the holder registered by
`LevitStore` and `LevitAsyncStore` before classifying controllers.

## Ownership diagnostics

Controller and store `lxComputed`, `lxAsyncComputed`, `lxStream` and
`lxFuture` accept `name` and `isSensitive` before the first initialization
event. Custom implementations of the store interface must accept the new
optional parameter. Use a single owned registry for children created after
initialization that need early eviction.

With assertions enabled, set `LevitController.onRedundantOwnership` to a
callback that records a stack trace to investigate repeated plain `own()`
calls. Set it back to null to disable it. The diagnostic skips custom
disposers and internal capture. It cannot determine whether a call preceding
auto-link capture is safe to remove or how removal would affect cleanup order.
