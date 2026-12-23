# Scopes, Dependency Injection & Stores (Levit 0.4.0)

## Scope Registration & Resolution

Construct dependencies inside registration builders so scopes own construction, initialization, and disposal.

```dart
// Root or current active scope (pure Dart / app bootstrap)
Levit.put(() => ApiClient());
Levit.lazyPut(() => AuthService());
Levit.lazyPutAsync(() async => await Database.open());
Levit.bindExisting<AuthPort, AuthService>(); // non-owning alias

// Resolve in pure Dart
final api = Levit.find<ApiClient>();
final db = await Levit.findAsync<Database>();

// Resolve in Flutter widgets (always respects nearest LScope)
final api = context.levit.find<ApiClient>();
final maybeAuth = context.levit.findOrNull<AuthService>();
```

### Lifetime & Disposal Rules

Use the kit facade to initialize reactive ownership. Directly registered
reactives close on removal. Builders and initialization hooks inherit their
registration scope across awaits. Keep store dependencies acyclic and await
scope disposal to observe failed-build cleanup errors.
- **Scope lookup order:** Current scope first, then ancestors. A child scope borrows ancestor instances and never disposes them.
- **`permanent: true`:** Survives a regular `reset()`, but `scope.dispose()` always force-clears all owned registrations.
- **Factories (`isFactory: true`):** Non-permanent by default. Disposable factory instances are owned by the registering scope; release early with `await scope.releaseFactoryInstance(instance)`.
- **Failed factory setup.** A synchronous hook failure starts cleanup of the failed result and preserves the lookup error. Outside the failed result's drain and close callbacks, await `scope.waitForInitialization()` on the registering scope for settlement. Await removal for cleanup failures. Waiting on the same registration or scope inside those callbacks fails with `StateError`.
- **Failed singleton setup.** Retry a lazy binding through its key or an alias to build a fresh instance. Register an eager binding and its aliases again after a failed `put`.
- **Replacement:** Always `await scope.delete<T>()` before re-registering an already-instantiated key.
- **Optional lookup:** `findOrNull<T>()` returns `null` only when absent; construction/type errors propagate.
- **External async init:** Wrap external setup in `scope.runInitialization(() async { ... })` so disposal waits cleanly and self-disposal is prevented.

## Flutter Scope Widgets

- **`LScopedView<C>.put(() => C(), builder: ...)`**: Owns a child scope and one primary controller.
- **`LScope` / `LAsyncScope`**: Provides a scope to a subtree (`configure:` / `LScope.put(...)`).
- **`LView<T>` / `LAsyncView<T>`**: Consumes an existing dependency from the nearest scope. Pass captured inputs in `args: [id]` — a new resolver closure alone does not trigger re-resolution.
- **`LRouteScope` / `LAsyncRouteScope`**: Binds scope lifetime to route identity (works with Navigator and GoRouter).
- **Overlays:** Use `showLevitDialog` / `showLevitModalBottomSheet` (from `levit_flutter`) or `LScope.capture(context, child: ...)` so dialogs/sheets inherit the caller's scope. Their future completes at pop, while the exit transition still shows the content. Pass `awaitRemoval: true` to complete only after the overlay has left the tree, for example before replacing a scope the overlay still reads. Waiting never keeps the borrowed scope alive.
- **Scope replacement:** Changing ownership args drains and disposes the previous scope generation before creating the next. It waits for at most `replacementTimeout` (5 seconds; `null` waits forever) and opens the next scope even if the previous one failed to close. `LevitScopeLifecycleController` exposes loading/failure/retry state.
- **Failure reporting:** Failed `configure` calls and `LAsyncView` resolutions reach `FlutterError.reportError` as well as the `error:` builder. In widget tests that provoke one, call `tester.takeException()`. A failed async `onInit` reaches the current `Zone`.

## Portable State Recipes (`LevitStore`)

Keep store definitions stable (typically top-level `final`). Identity is definition object + optional variant tag.

```dart
final counterStore = LevitStore<LxVar<int>>(
  (ref) => ref.own(0.lx.named('counter')),
);

// Flutter widget resolution (inherits ancestor instance by default)
final counter = context.levit.findStore(counterStore);

// Force a local instance in the current scope
final localCounter = context.levit.findStore(counterStore, localOnly: true);

// Pure Dart scope resolution
final scopedCounter = counterStore.findIn(scope);

// Async store
final profileStore = LevitAsyncStore<UserProfile>(
  (ref) async => await ref.find<UserApi>().loadProfile(),
);
final profile = await context.levit.findAsyncStore(profileStore);
```

### Overrides (Testing & Feature Customization)

Install typed overrides via `scope.applyOverrides(...)` before first local resolution:

```dart
scope.applyOverrides([
  counterStore.overrideWith((ref) => ref.own(99.lx)),
]);
```

## Controller Ownership

```dart
class SearchController extends LevitController {
  // Auto-linked by default in constructors and onInit().
  final query = ''.lx.named('query');
  late final TextEditingController textController;

  @override
  void onInit() {
    super.onInit();
    // Flutter ChangeNotifier subclasses dispose automatically via own(...).
    textController = own(TextEditingController());
    // Created in onInit(), so default auto-linking owns and closes the worker.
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

- Auto-linking is enabled by default for reactives and workers created in a controller constructor or `onInit()` (and inside `LevitStore` builders). Use `lx*` shorthands (`lxComputed`, `lxAsyncComputed`, `lxStream`, `lxFuture`, `lxAsyncMap`, `lxValueListenable`) for `late final` Levit fields.
- `own(resource)` has built-in adapters for Levit reactives, scopes, disposables, `StreamSubscription`, `Timer`, `Sink`, cleanup functions, and (in Flutter via `levit_flutter` / `LevitFlutter.ensureInitialized()`) `ChangeNotifier` subclasses such as `TextEditingController`, `FocusNode`, and `ScrollController`.
- Unknown third-party resource types require an explicit `dispose:` callback (`own(res, dispose: (r) => r.close())`).
- Teardown gives up on each unfinished step after 30 seconds, reports a `TimeoutException`, and closes the rest. Raise `scope.drainTimeout` on a scope whose cleanup takes longer (`null` waits without a limit; child scopes inherit it), or change `LevitScope.defaultDrainTimeout` app-wide.
- A builder that waits for itself fails with a `StateError` that lists the path. Break the cycle instead of catching it.
- Cleanup runs LIFO, awaited, and idempotent, and closes a dependency after whatever looked it up while being built. Disposal failures aggregate into `LevitDisposalException`.
