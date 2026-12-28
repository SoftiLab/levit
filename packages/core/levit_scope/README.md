# levit_scope

[![Pub Version](https://img.shields.io/pub/v/levit_scope)](https://pub.dev/packages/levit_scope)
[![Platforms](https://img.shields.io/badge/platforms-dart-blue)](https://pub.dev/packages/levit_scope)
[![License: MIT](https://img.shields.io/badge/license-MIT-purple.svg)](https://opensource.org/licenses/MIT)
[![codecov](https://codecov.io/gh/softilab/levit/graph/badge.svg?token=O8WLU54V7O&flags=levit_scope)](https://codecov.io/gh/softilab/levit)

`levit_scope` is Levit's zero-dependency, pure-Dart hierarchical dependency injection and lifecycle runtime.

Building an application? Start with [`levit`](https://pub.dev/packages/levit) (pure Dart) or [`levit_flutter`](https://pub.dev/packages/levit_flutter) (Flutter) unless you want scoped DI standalone.

---

## Quick Start

```yaml
dependencies:
  levit_scope: ^0.5.0
```

```dart
import 'package:levit_scope/levit_scope.dart';

class ApiClient {}

Future<void> main() async {
  final appScope = LevitScope.root('app');
  final featureScope = appScope.createScope('feature');

  featureScope.put(ApiClient.new);

  featureScope.run(() {
    final client = Ls.find<ApiClient>();
    assert(client is ApiClient);
  });

  await featureScope.dispose();
  await appScope.dispose();
}
```

Use an explicit `LevitScope` reference directly, or `Ls.currentScope` / `Ls.find` inside `scope.run(...)`.

---

## Ownership & Teardown Contracts

- **Registration-scoped ambient lookups:** Builders, factories, and setup hooks resolve ambient dependencies from their registering scope across awaits.
- **Deterministic awaited disposal:** `LevitScopeDisposable.onClose()` and `LevitDisposable.dispose()` may be asynchronous. Always await `delete`, `reset`, and `dispose`.
- **Dependency-aware LIFO order:** Owned child scopes (`ownedByParent: true`, default) close before parent dependencies, pending initialization drains first, and any dependency looked up while another was being built closes *after* its consumer. Multiple cleanup failures aggregate into `LevitDisposalException`.
- **Bounded teardown:** Teardown caps each unfinished step at `scope.drainTimeout` (inherited from ancestors, defaulting to `LevitScope.defaultDrainTimeout` of 30 seconds; set `null` to wait without a limit). Pending initialization shares one wait per scope. Later cleanup has its own budget. Exceeding the limit records a `TimeoutException` and continues closing remaining resources.
- **Cycle & self-disposal guards:** Circular construction throws `StateError` naming the dependency path (`A -> B -> A`). A disposer cannot return or await its own scope's disposal future. Calling `dispose`, `delete`, `reset`, or `releaseFactoryInstance` from inside an active initialization that would wait on itself throws `StateError`. Wrap external setup work with `await scope.runInitialization(...)` to share the same guard.
- **Duplicate & optional lookup rules:** `put` throws `StateError` if a binding or alias already exists (`await delete` first). Non-factory `lazyPut` / `lazyPutAsync` no-op if already instantiated and replace uninstantiated non-permanent bindings in place. `findOrNull` / `findOrNullAsync` return `null` only for missing registrations; builder and type errors propagate.

---

## Aliases, Factories & Failed Setup

### Non-owning singleton aliases (`alias`)

```dart
abstract interface class Reader {}
abstract interface class Writer {}
final class Repository implements Reader, Writer {}

scope.put(Repository.new);
scope.alias<Reader, Repository>();
scope.alias<Writer, Repository>();

assert(identical(scope.find<Reader>(), scope.find<Writer>()));
```

Deleting an alias leaves the canonical singleton alive; deleting the canonical registration removes its aliases (notifying alias observers) and disposes the instance once.

### Scoped factory ownership (`putFactory` / `putFactoryAsync`)

Disposable factory results belong to the registering scope (even when resolved through a child) and close in reverse creation order on removal or disposal. Call `await scope.releaseFactoryInstance(instance)` to release one early. Pass `permanent: true` only when a registration should survive a non-forced `reset()`.

### Setup failure recovery

- **Singletons:** If `onInit` or `didAttachToScope` throws, a lazy registration evicts its cached value and keeps its builder and aliases for retry; a failed `put` removes the binding and its aliases before notifying deletion observers.
- **Factories:** If a synchronous hook throws, the lookup rethrows the original error while the registering scope cancels, drains, and closes the aborted instance. This also applies to resolution middleware failures on both lookup paths. Only newly admitted results are rolled back. The factory stays ready for subsequent calls; await `scope.waitForInitialization()` from outside rollback callbacks to wait for cleanup, or await removal to observe cleanup errors.

---

## Inspection & Middleware

- **Value-free inspection:** Call `scope.describe()` (and `.toJson()`) to inspect ancestry, registrations, pending work, and closing state without exposing dependency values or raw tags.
- **Token-based middleware:** Register `LevitScopeMiddleware` with one stable token per concern for idempotent replacement and clean removal:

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
