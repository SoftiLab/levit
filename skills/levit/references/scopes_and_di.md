# Scopes, Dependency Injection & Stores

## Scope Registration & Resolution

Construct dependencies inside registration builders so scopes own construction, initialization, and disposal:

```dart
// Pure Dart / root scope
Levit.put(ApiClient.new);
Levit.lazyPut(AuthService.new);
Levit.lazyPutAsync(() async => await Database.open());
Levit.alias<AuthPort, AuthService>(); // non-owning alias

// Resolve in pure Dart
final api = Levit.find<ApiClient>();
final db = await Levit.findAsync<Database>();

// Resolve in Flutter widgets (always respects nearest LScope)
final api = context.levit.find<ApiClient>();
final maybeAuth = context.levit.findOrNull<AuthService>();
```

### Lifetime & Disposal Rules

- **Scope lookup order:** Current scope first, then ancestors. A child scope borrows ancestor instances and never disposes them. Ambient lookups inside builders and setup hooks resolve from the registering scope across awaits.
- **Direct reactive ownership:** Using the kit facade initializes reactive disposal so directly registered reactives close on removal.
- **`permanent: true`:** Survives a regular `reset()`, while `scope.dispose()` always force-clears all owned registrations.
- **Factories (`putFactory` / `putFactoryAsync`):** Non-permanent by default. Disposable results are owned by the registering scope; release early with `await scope.releaseFactoryInstance(instance)`.
- **Failed setup:**
  - *Singletons:* A failed lazy registration keeps its builder and aliases for retry; a failed `put` removes the binding and aliases.
  - *Factories:* A synchronous hook failure rethrows the lookup error while starting rollback of the failed result. From outside rollback callbacks, await `scope.waitForInitialization()` for settlement and await removal for cleanup errors.
- **Replacement & lookup:** Always `await scope.delete<T>()` before replacing an instantiated key. `findOrNull<T>()` returns `null` only on absence; builder and type errors propagate.
- **External async init:** Wrap external setup in `scope.runInitialization(() async { ... })` so disposal waits cleanly and prevents self-disposal.
- **Cycles & bounded teardown:** Circular builders throw `StateError` listing the path. Teardown caps each unfinished step at `scope.drainTimeout` (default 30s; `null` waits without a limit). Cleanup runs LIFO (closing a dependency after anything that looked it up during construction) and aggregates failures in `LevitDisposalException`.

## Flutter Scope Widgets

- **`LScopedView.put(MyController.new, builder: ...)`**: Owns a child scope and one primary controller.
- **`LScope` / `LScope.async`**: Provides a scope to a subtree. Synchronous `LScope(configure: (scope) => scope.put(MyController.new))` infers `MyController` directly; use a block body in `LScope.async` / `LRouteScope.async` (`configure: (scope) async { scope.put(MyController.new); }`) to avoid `void` inference.
- **`LView<T>` / `LView<T>.async`**: Consumes an existing dependency from the nearest scope (pass captured inputs in `args: [id]` to re-resolve).
- **`LRouteScope` / `LRouteScope.async`**: Binds scope lifetime to `ModalRoute` identity and exposes reactive `LRouteVisibility`.
- **Overlays:** Use `showLevitDialog` / `showLevitModalBottomSheet` (or `LScope.capture`) so dialogs/sheets inherit the caller's scope. Pass `awaitRemoval: true` to complete after the exit animation removes the overlay from the tree.
- **Scope replacement** — changing `args` waits for the previous scope by default. A finite `replacementTimeout` permits overlap. For exclusive resources, also set `scope.drainTimeout = null` to disable the 30-second limit on each cleanup step. Cleanup failures are reported and the next scope opens. Setup and resolution errors reach `FlutterError.reportError` (use `tester.takeException()` in widget tests).

## Portable State Recipes (`LevitStore`)

Keep store definitions stable (typically top-level `final`). Identity is definition object + optional variant tag:

```dart
final counterStore = LevitStore<LxVar<int>>(
  (ref) => ref.own(0.lx.named('counter')),
);

// Flutter widget resolution (inherits ancestor instance by default)
final counter = context.levit.findStore(counterStore);

// Force a local instance in the current scope
final localCounter = context.levit.findStore(counterStore, localOnly: true);

// Async store
final profileStore = LevitAsyncStore<UserProfile>(
  (ref) async => await ref.find<UserApi>().loadProfile(),
);
final profile = await context.levit.findStoreAsync(profileStore);
```

Install typed overrides via `scope.applyOverrides([counterStore.overrideWith((ref) => ref.own(99.lx))])` before first local resolution. Circular store lookups throw `StateError`, and failed async store builders retry on the next lookup.

## Controller Ownership

```dart
class SearchController extends LevitController {
  // Auto-linked by default in constructors and onInit().
  final query = ''.lx.named('query');
  late final input = own(TextEditingController());

  @override
  void onInit() {
    super.onInit();
    // Created in onInit(), so default auto-linking closes this worker.
    LxWorker(query, (q) async => await runSearch(q));
  }

  @override
  Future<void> onBeforeClose() async {
    await super.onBeforeClose();
  }

  @override
  Future<void> onClose() async {
    await super.onClose();
  }
}
```

- Auto-linking owns reactives and workers created in a controller constructor, `onInit()`, or `LevitStore` builder by default. Use `lx*` helpers for `late final` Levit fields.
- `own(resource)` adapts Levit reactives, scopes, disposables, `StreamSubscription`, `Timer`, `Sink`, cleanup callbacks, and Flutter `ChangeNotifier`s (`TextEditingController`, `FocusNode`, `ScrollController`, `AnimationController`). Pass `dispose:` for unknown third-party types.
