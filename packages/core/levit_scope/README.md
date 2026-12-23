# levit_scope

[![Pub Version](https://img.shields.io/pub/v/levit_scope)](https://pub.dev/packages/levit_scope)
[![Platforms](https://img.shields.io/badge/platforms-dart-blue)](https://pub.dev/packages/levit_scope)
[![License: MIT](https://img.shields.io/badge/license-MIT-purple.svg)](https://opensource.org/licenses/MIT)
[![codecov](https://codecov.io/gh/softilab/levit/graph/badge.svg?token=O8WLU54V7O&flags=levit_scope)](https://codecov.io/gh/softilab/levit)

## Purpose & Scope

`levit_scope` is Levit's pure Dart dependency injection and lifecycle runtime.

Building an application? Start with [`levit`](https://pub.dev/packages/levit)
(pure Dart) or [`levit_flutter`](https://pub.dev/packages/levit_flutter)
(Flutter) unless you specifically want scoped DI standalone.

This package owns:

- Builder-based dependency registration (`put`, `lazyPut`, `lazyPutAsync`).
- Hierarchical parent/child scope resolution and local overrides.
- Deterministic, awaited LIFO cleanup (`dispose`, `delete`, `reset`).
- Non-owning singleton aliases (`bindExisting`) and scoped factory ownership.
- DI middleware interception and immutable scope inspection (`scope.describe()`).

Reactive state lives in `levit_reactive`; Flutter bindings live in
`levit_flutter_core` and `levit_flutter`.

## Getting Started

```yaml
dependencies:
  levit_scope: ^0.4.0
```

```dart
import 'package:levit_scope/levit_scope.dart';

class ApiClient {}

Future<void> main() async {
  final appScope = LevitScope.root('app');
  final featureScope = appScope.createScope('feature');

  featureScope.put(() => ApiClient());

  featureScope.run(() {
    final client = Ls.find<ApiClient>();
    assert(client is ApiClient);
  });

  await featureScope.dispose();
  await appScope.dispose();
}
```

Use an explicit `LevitScope` reference directly, or `Ls.currentScope` /
`Ls.find` inside `scope.run(...)`.

## Awaited Disposal & Ownership Contracts

Builders, factories and initialization hooks resolve ambient dependencies
from the registering scope, including after an await. Register per-session
services in the session scope. During deletion or reset, Levit requests
cancellation from admitted owners before waiting for initialization.
A cooperative initializer can await its cancellation signal.
`LevitScopeDisposable.onClose()` and `LevitDisposable.dispose()` may be
asynchronous. Always await `delete`, `reset`, and `dispose`:

```dart
final scope = LevitScope.root('app');
scope.put(() => DatabaseConnection());

await scope.delete<DatabaseConnection>();
await scope.dispose();
```

- **LIFO & failure-aggregating:** Pending construction and initialization finish
  before registered resources close in reverse order. A dependency closes after
  everything that looked it up while being built, even if it was registered
  later. All cleanup attempts run;
  failures (including deletion/disposal middleware failures) are reported
  together in `LevitDisposalException`.
- **Owned children by default:** Child scopes created via `createScope` are
  owned by their parent (`ownedByParent: true`) and close before parent
  dependencies. Pass `ownedByParent: false` only for borrowed relationships.
- **Explicit duplicate handling:** `put` throws `StateError` if a registration
  or alias already exists for that key (`await delete` first). `lazyPut` and
  `lazyPutAsync` (`isFactory: false`) are idempotent no-ops if already
  instantiated, and replace uninstantiated non-permanent registrations in place.
- **Self-disposal guard:** `dispose`, `delete`, `reset`, and
  `releaseFactoryInstance` throw `StateError` if called from inside an active
  initialization that would wait on itself. Wrap external setup work with
  `await scope.runInitialization(...)` to admit, drain, and guard it under the
  same contract.
- **Bounded teardown:** Teardown waits up to 30 seconds for each unfinished step.
  It then records a `TimeoutException`, closes everything else, and closes a
  service that a late builder still delivers. Abandoned work is not stopped. Set
  `scope.drainTimeout` for a scope and its children (`null` waits without a
  limit), or `LevitScope.defaultDrainTimeout` for the whole app.
- **Circular dependencies:** A builder that waits for itself, directly or through
  others, fails with a `StateError` that lists the path (`A -> B -> A`).
- **Disposal observation:** `scope.disposed` stays pending while active and
  completes after cleanup; await `dispose()` to observe cleanup errors.

## Existing-Instance Aliases & Factories

Use `bindExisting` when one owned singleton implements multiple ports:

```dart
abstract interface class Reader {}
abstract interface class Writer {}
final class Repository implements Reader, Writer {}

scope.put(() => Repository());
scope.bindExisting<Reader, Repository>();
scope.bindExisting<Writer, Repository>();

assert(identical(scope.find<Reader>(), scope.find<Writer>()));
```

- **Aliases:** Local, non-owning, and singleton-only. Deleting an alias leaves
  the canonical instance alive; deleting the canonical registration removes its
  aliases and disposes the instance once.
- **Failed singleton setup.** If `onInit` or `didAttachToScope` throws, a lazy
  registration keeps its builder and aliases. The next lookup builds a fresh
  instance even if the hook read the rejected instance through an alias.
  A failed `put` removes the registration and all its aliases before notifying
  deletion observers. The caller receives the hook error. Alias observer
  failures are reported when the scope is disposed.
- **Factory ownership (`isFactory: true`):** Disposable factory results belong
  to the registering scope (even when resolved through a child scope) and close
  in reverse creation order on removal or disposal. Factories are not implicitly
  permanent—pass `permanent: true` to survive non-forced `reset`, and await
  `releaseFactoryInstance(instance)` for early release.
- **Failed factory setup.** If `onInit` or `didAttachToScope` throws synchronously,
  the lookup reports the original error immediately. The registering scope
  cancels, drains and closes the new instance once. The factory remains
  available for retry. Await `scope.waitForInitialization()` to wait for cleanup.
  Await removal through `delete`, `reset` or `dispose` to observe cleanup failures.
  Make these calls from outside the rollback. The failed instance's drain and
  close callbacks get a `StateError` if they try to wait for their own
  registration or scope. A synchronous `requestCancel()` can still start deletion.

## Overrides, Middleware & Inspection

- **Child-scope overrides & optional lookups:** Override an ancestor dependency
  by registering a shadowing binding in a child scope (`child.put(...)` /
  `child.lazyPut(...)`); the child scope owns its local override. (Declarative
  store overrides via `scope.applyOverrides([...])` live in `levit_dart_core`
  and the `levit` / `levit_flutter` kits.) Optional lookups (`findOrNull`,
  `findOrNullAsync`) return `null` only for missing registrations, while
  builder, type, and `StateError` failures propagate.
- **Immutable inspection:** `scope.describe()` (and `.toJson()`) returns
  ancestry, registration, pending initialization, ownership, and closing state
  without exposing dependency values or raw tags. Implement
  `LevitScopeProgressObserver` (imported from `package:levit_scope/spi.dart`)
  to receive progress notifications during initialization and cleanup.
  Middleware can also implement `LevitDependencyInitObserver` from the same
  internal SPI to distinguish successful attachment from synchronous setup
  failure. Async initialization settles separately.
- **Middleware (token-based):** Use one stable token per concern for idempotent
  updates and explicit teardown:

```dart
import 'package:levit_scope/levit_scope.dart';

const auditToken = #di_audit;

class AuditMiddleware extends LevitScopeMiddleware {}

void configure() {
  LevitScope.addMiddleware(AuditMiddleware(), token: auditToken);
}

void teardown() {
  LevitScope.removeMiddlewareByToken(auditToken);
}
```

## Design Principles

- **Deterministic teardown:** disposal is awaited, LIFO, and failure-aggregating.
- **Scope isolation:** child scope overrides never mutate parent state.
- **Reflection-free contracts:** explicit type/tag keying with predictable middleware hooks.

## Alias removal

Deleting a service, resetting a scope or disposing it publishes a deletion
for each removed alias. Only the service registration disposes the instance.
Observer errors are aggregated after cleanup.
