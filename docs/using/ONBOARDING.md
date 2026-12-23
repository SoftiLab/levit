# Getting Started with Levit

Levit gives Dart and Flutter apps one simple mental model for **state,
dependencies, and cleanup**.

For new apps, use **Dart 3.10.0+** or **Flutter 3.38.1+** to use all Levit tools from day one. The runtime kits also support Dart 3.2.0+ and Flutter 3.16.0+. [Minimum SDK by package](SDK_COMPATIBILITY.md)

## The 30-Second Mental Model

Four ideas cover 90% of day-to-day Levit code:

1. **Reactive values (`.lx`)** — wrap state so only widgets reading it rebuild
   (`LWatch`, `LStatusBuilder`).
2. **Controllers & stores (`LevitController`, `LevitStore`)** — hold logic,
   derived values (`lxComputed`), and external resources (`own(...)`).
3. **Scopes (`LScope`, `LScopedView`)** — own app, feature, and screen
   lifetimes; closing a scope drains work and disposes everything it created.
4. **Zero-bootstrap auto-linking** — reactive fields on controllers and stores
   are linked and disposed automatically by default in Flutter and pure Dart.

---

## Step 1: Install & App Setup

Add the kit for your target:

```bash
# Flutter app
flutter pub add levit_flutter

# Pure Dart (CLI, server, or shared domain package)
dart pub add levit
```

> **Why `levit` instead of `levit_dart`?** `levit` is the recommended pure-Dart
> single-import kit; `levit_dart` is the underlying pure-Dart utility layer
> re-exported by both `levit` and `levit_flutter`.

### Kit Entry Points

Both `levit_flutter` and `levit` expose the same four entry points (substitute
`levit` for `levit_flutter` in pure Dart):

| Entry point | Provides |
| :-- | :-- |
| `package:levit_flutter/levit_flutter.dart` | Scopes, controllers, stores, reactive state, `lx*` shorthands, `LevitTasksMixin`, `LevitReactiveTasksMixin`, `LevitRetryPolicy`, task outcome/exception types, and Flutter widgets/overlays. |
| `package:levit_flutter/utilities.dart` | Keyed queries (`lxAsyncMap`, `LevitAsyncMap`), managed loops (`LevitLoopMixin`, `LevitLoopEngine`, plus `LevitLoopLifecycleMixin` in Flutter), and timers (`LevitTimeMixin`, `LevitCountdown`). |
| `package:levit_flutter/tasks.dart` | Standalone `LevitTaskEngine`, `LevitTaskGroup`, isolate worker types (`LevitIsolateTaskContext`), caching, `LevitTaskMiddleware`, `LevitTaskTelemetry`, and `LevitTaskTracker`. |
| `package:levit_flutter/levit_testing.dart` | Default kit plus `LevitTestScope` (and `closeScopeLifecycleInTest` in Flutter) for isolated overrides and awaited teardown. |

### Compose your root scope

Wrap your app in a root `LScope` so long-lived services and app-wide controllers
are resolved via `context.levit.find<T>()`. Reactive fields created during a
controller's constructor or `onInit()`—and inside `LevitStore` builders—are
auto-linked and disposed automatically by default:

```dart
import 'package:flutter/material.dart';
import 'package:levit_flutter/levit_flutter.dart';

void main() {
  runApp(
    LScope(
      configure: (scope) {
        // Lazy services are created on first use:
        scope.lazyPut(ApiClient.new);
        scope.lazyPut(() => CatalogRepository(scope.find<ApiClient>()));

        // Eager app-wide controllers initialize immediately:
        scope.put(() => AuthController(scope.find<ApiClient>()));
      },
      child: const MaterialApp(home: HomePage()),
    ),
  );
}
```

> **Need async startup** (like Firebase, crash reporting, migrations, or
> restoring a session before showing the home screen)? Swap `LScope` for
> `LAsyncScope` with an `async` `configure` callback and `loading`/`error`
> builders—see [What a Real-World App Startup Looks Like](#what-a-real-world-app-startup-looks-like)
> below. You can also register pre-boot services directly in `main()` via
> `Levit.put` / `Levit.lazyPut`; widgets still resolve them through
> `context.levit.find<T>()`.

---

## Step 2: Build Your First Screen

For screen-local state, wrap your page in `LScopedView.put`. Levit creates the
controller when the page mounts, links its reactive fields automatically, and
disposes it when the page pops:

```dart
import 'package:flutter/material.dart';
import 'package:levit_flutter/levit_flutter.dart';

class CounterController extends LevitController {
  final count = 0.lx;

  void increment() => count.value++;
}

class CounterPage extends StatelessWidget {
  const CounterPage({super.key});

  @override
  Widget build(BuildContext context) {
    return LScopedView.put(
      CounterController.new,
      builder: (context, controller) => Scaffold(
        appBar: AppBar(title: const Text('Counter')),
        body: Center(
          // Reading controller.count() subscribes this view automatically.
          child: Text('Count: ${controller.count()}'),
        ),
        floatingActionButton: FloatingActionButton(
          onPressed: controller.increment,
          child: const Icon(Icons.add),
        ),
      ),
    );
  }
}
```

**How reading and writing work:**
- Read with `count()` or `count.value`.
- Write with `count.value = next` (or `count.value++`).

### Derived state & focused rebuilds on larger screens

`LScopedView` has `autoWatch: true` by default, which is convenient for compact
screens. On larger screens, set `autoWatch: false` and wrap only the widgets
that should rebuild in `LWatch`. Use `lxComputed(...)` to declare owned derived
fields without an `onInit()` override:

```dart
class CounterController extends LevitController {
  final count = 0.lx;
  late final doubled = lxComputed(() => count() * 2);

  void increment() => count.value++;
}

// Inside build():
LScopedView.put(
  CounterController.new,
  autoWatch: false,
  builder: (context, controller) => Scaffold(
    appBar: AppBar(title: const Text('Counter')), // Never rebuilds on count change
    body: Center(
      child: LWatch(
        () => Text('${controller.count()} × 2 = ${controller.doubled()}'),
      ),
    ),
    floatingActionButton: FloatingActionButton(
      onPressed: controller.increment,
      child: const Icon(Icons.add),
    ),
  ),
);
```

A widget that reads only computed values rebuilds when one of their results
changes, not whenever a source does. `LWatch(() => Text('${isFull()}'))` with
`isFull = lxComputed(() => count() >= 10)` builds once more at 10, not on each
increment.

Keep stream wrappers on their owner with a field such as
`late final count = lxStream(() => repository.counts);`. Each new wrapper
returned by a getter creates a new observation. Treat names as diagnostic
labels and keep the same object when you want to preserve a subscription.

### Reactions & external resources (`onInit()` and `own(...)`)

When a controller needs a Flutter resource (like `TextEditingController`), a
stream subscription, or a reactive side effect at startup, use `own(...)` for
external disposables and override `onInit()` for reactions:

```dart
class SearchController extends LevitController {
  final query = ''.lx;
  late final input = own(TextEditingController());

  @override
  void onInit() {
    super.onInit();
    // Auto-linked: closes automatically when SearchController closes.
    LxWorker.debounce(query, const Duration(milliseconds: 300), (text) {
      debugPrint('Searching for: $text');
    });
  }
}
```

> Always create `LxWorker` instances in `onInit()` rather than as `late final`
> fields—a `late` field only runs when first read (`levit_lints/avoid_late_lx_worker`
> catches this statically).

---

## Step 3: Share State Across Widgets and Features

Always resolve dependencies from widgets with `context.levit.find<T>()`—even
for app-scoped services registered in `main()`. It searches the nearest `LScope`,
walks up parent scopes, and falls back to the root scope automatically, so
widget tests and scoped overrides keep working without touching global state:

```dart
class ProfileBadge extends StatelessWidget {
  const ProfileBadge({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = context.levit.find<AuthController>();
    return LWatch(() => Text(auth.userName()));
  }
}
```

- **Feature subtrees:** Wrap a multi-screen flow (like checkout or onboarding)
  in its own `LScope` so its dependencies are shared inside the flow and
  automatically disposed when the flow exits.
- **Dialogs & bottom sheets:** Use `showLevitDialog` or
  `showLevitModalBottomSheet`—they automatically carry the caller's `LScope`
  into the overlay. Pass `awaitRemoval: true` to resume only after the
  overlay's exit animation, for example before switching workspaces.

### Lightweight state recipes with `LevitStore`

When you want reusable state without writing a full controller class, define a
top-level `LevitStore` and resolve it in any scope:

```dart
final themeModeStore = LevitStore((_) => ThemeMode.system.lx);

// Read from any widget under an LScope:
final mode = context.levit.findStore(themeModeStore);
```

Stores inherit from ancestor scopes by default. Pass `localOnly: true` when a
child subtree needs its own isolated copy.

---

## Step 4: Load Async Data Cleanly

Use `lxAsyncComputed(...)` on your controller and `LStatusBuilder` (or
`results.when(...)` inside `LWatch`) in the UI. Whenever an observed reactive
input (like `query`) changes, `results` re-fetches automatically and publishes
loading, error, and success states:

```dart
class CatalogController extends LevitController {
  CatalogController(this.repository);
  final CatalogRepository repository;

  final query = ''.lx;
  late final results = lxAsyncComputed(
    () => repository.search(query()),
    emitWaitingOnRecompute: true,
  );

  void setQuery(String value) => query.value = value;
}

class CatalogResults extends StatelessWidget {
  const CatalogResults({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = context.levit.find<CatalogController>();
    return LStatusBuilder<List<Product>>(
      controller.results,
      onWaiting: (status) => status.hasLastValue
          ? ProductList(items: status.lastValue!) // Keep old data while refreshing
          : const CircularProgressIndicator(),
      onError: (status) => Text('Could not load: ${status.error}'),
      onSuccess: (items) => ProductList(items: items),
    );
  }
}
```

First activation always enters `LxWaiting`. With `emitWaitingOnRecompute: true`,
each new search enters `LxWaiting` again and keeps the last successful result
in `status.lastValue`. If the search finishes before the next frame,
`LStatusBuilder` can render the result without calling `onWaiting`.
Omit the option to keep the previous status until the next search settles.

For quick inline status matching inside an `LWatch` (when you don't need
stale-while-revalidate `status.lastValue`), you can also use `.when(...)`:

```dart
LWatch(
  () => controller.results.when(
    onWaiting: () => const CircularProgressIndicator(),
    onError: (error, _) => Text('Could not load: $error'),
    onSuccess: (items) => ProductList(items: items),
  ),
)
```

Need keyed caching, pagination, or cooperative cancellation? See
`LevitAsyncMap` from your kit’s `utilities.dart` in [Advanced Recipes](ADVANCED.md#2-caching-queries-refreshing-data-and-reconnecting-streams)
and [examples/async_catalog](../../examples/async_catalog).

---

## Step 5: Test Your Feature

Both kits export `levit_testing.dart` with `LevitTestScope` so every test runs
in an isolated scope and fails if teardown throws:

```dart
import 'package:levit/levit_testing.dart';
import 'package:test/test.dart';

final counterStore = LevitStore((_) => 0.lx);

void main() {
  test('counter starts from overridden value', () {
    final harness = LevitTestScope(
      overrides: [counterStore.overrideWith((_) => 10.lx)],
    );
    addTearDown(harness.close);

    final count = harness.findStore(counterStore);
    expect(count.value, 10);
    count.value++;
    expect(count.value, 11);
  });
}
```

> In non-widget Flutter unit tests where a controller owns Flutter
> `ChangeNotifier` resources (such as `TextEditingController` or `FocusNode`),
> import `LevitTestScope` from `package:levit_flutter/levit_testing.dart` (it
> calls `LevitFlutter.ensureInitialized()` automatically).

For Flutter widget tests where you want to verify async unmount cleanup, pass a
`LevitScopeLifecycleController` to `LScope` and `await lifecycle.close()` after
unmounting (if any controller owns a broadcast `StreamSubscription`, use
`closeScopeLifecycleInTest(lifecycle, pump: tester.pump, runAsync: tester.runAsync)`
so Dart's subscription cancellation flushes cleanly inside `FakeAsync`):

```dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter/levit_testing.dart';

testWidgets('unmounting disposes the session scope cleanly', (tester) async {
  final lifecycle = LevitScopeLifecycleController();

  await tester.pumpWidget(
    MaterialApp(
      home: LScope(
        lifecycle: lifecycle,
        // The explicit type stops Dart from inferring put<void> from the
        // void callback, which would register under the wrong key.
        configure: (scope) => scope.put<SessionController>(() => SessionController()),
        child: const SessionView(),
      ),
    ),
  );

  await tester.pumpWidget(const SizedBox());
  await lifecycle.close();
});
```

---

## Using Levit in Pure Dart (CLI, Server, Shared Packages)

Outside Flutter, manage scope boundaries with `Levit.runInScope` (short-lived
jobs/requests) or `Levit.createScope` (long-lived processes)—auto-linking is
already enabled by default:

```dart
import 'package:levit/levit.dart';

Future<void> main() async {
  // Short-lived scope (automatically disposed when the callback finishes):
  final greeting = await Levit.runInScope(() {
    Levit.put(() => GreetingService());
    return Levit.find<GreetingService>().hello('Levit');
  });

  // Long-lived scope (explicit awaited disposal):
  final appScope = Levit.createScope('server');
  try {
    appScope.put(() => DatabasePool());
    await startServer(appScope);
  } finally {
    await appScope.dispose();
  }
}
```

---

## What a Real-World App Startup Looks Like

Production Flutter apps rarely stop at one `ApiClient`. They typically combine
platform setup (flavors, Firebase, Crashlytics, screen orientation), multiple
tagged services, lazy repositories, eager startup controllers, and async
migrations.

Keep platform initialization in `main()` so Crashlytics is active before the
first frame, and put your dependency graph and async bootstrap in a root
`LAsyncScope`:

```dart
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:levit_flutter/levit_flutter.dart';

final class AppConfig {
  const AppConfig({required this.isDev, this.localImageCache = true});

  final bool isDev;
  final bool localImageCache;
}

enum ServiceTag { database, mediaStorage }

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final packageInfo = PackageInfoService();
  final isDev = (await packageInfo.env()) == EnvironmentType.dev;

  await Firebase.initializeApp(
    options: isDev
        ? DefaultFirebaseOptionsDev.currentPlatform
        : DefaultFirebaseOptionsProd.currentPlatform,
  );
  FlutterError.onError = FirebaseCrashlytics.instance.recordFlutterFatalError;

  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);

  final config = AppConfig(isDev: isDev);

  runApp(
    LAsyncScope(
      name: 'app',
      configure: (scope) async {
        configureAppScope(scope, config, packageInfo);
        await migrateLocalData(scope);
      },
      loading: (_) => const SplashScreen(),
      error: (_, error) => StartupErrorScreen(error: error),
      child: const App(),
    ),
  );
}

void configureAppScope(
  LevitScope scope,
  AppConfig config,
  PackageInfoService packageInfo,
) {
  // Config and already-initialized platform services:
  scope.put<AppConfig>(() => config);
  scope.put<PackageInfoService>(() => packageInfo);

  // Lazy services (created on first use; typed enum tags prevent string typos):
  scope.lazyPut<ILocalStore>(LocalStore.new);
  scope.lazyPut<IAuthService>(
    () => FirebaseAuthService(FirebaseAuth.instance),
  );
  scope.lazyPut<IDataSource>(
    () => FirestoreDataSource(FirebaseFirestore.instance),
    tag: ServiceTag.database,
  );
  scope.lazyPut<IMediaStorage>(
    () => CloudMediaStorage(
      folder: config.isDev ? '/app_dev' : '/app',
      signRequest: (payload) => signUploadPayload(payload),
    ),
    tag: ServiceTag.mediaStorage,
  );
  // Uses the `AppScopeDeps` extension defined right below.
  scope.lazyPut<OrdersRepository>(
    () => OrdersRepository(scope.database, scope.find<ILocalStore>()),
  );

  // Eager app-wide controllers (live as long as the root scope—no `permanent` flag needed):
  scope.put(AppController.new);
  scope.put(() => AuthController(scope.find<IAuthService>()));
  scope.put(() => StartupController(scope.find<AuthController>()));
}
```

To get autocomplete for tagged services without creating a global singleton
locator, add thin extensions on `LevitScope` and `LevitContext`:

```dart
extension AppScopeDeps on LevitScope {
  AppConfig get config => find<AppConfig>();
  IDataSource get database => find<IDataSource>(tag: ServiceTag.database);
  IMediaStorage get mediaStorage =>
      find<IMediaStorage>(tag: ServiceTag.mediaStorage);
}

extension AppContextDeps on LevitContext {
  AppConfig get config => find<AppConfig>();
  IDataSource get database => find<IDataSource>(tag: ServiceTag.database);
  IMediaStorage get mediaStorage =>
      find<IMediaStorage>(tag: ServiceTag.mediaStorage);
}
```

**Why this scales cleanly:**
- **Testable by default:** Because wiring lives in a plain `configureAppScope`
  function and a root `LAsyncScope` rather than a global singleton, widget tests
  can mount `App()` (or any screen) with mock overrides for `IAuthService` or
  `IDataSource` without resetting process-wide state.
- **Fast cold start with safe recovery:** Services registered with `lazyPut`
  wait until first use, while `LAsyncScope` renders `loading` until async
  migrations finish and surfaces startup failures cleanly in `error`.
- **Natural session boundaries:** Keep truly app-wide infrastructure in the root
  scope, and move signed-in caches or user repositories into a child
  `LScope(name: 'session', args: [userId])` under your auth gate—signing out or
  switching accounts automatically cancels in-flight tasks and disposes all
  session state.

---

## Everyday Cheat Sheet

| What you want to do | Reach for |
| :-- | :-- |
| Register app-wide services at startup | Root `LScope` / `LAsyncScope(configure: ...)` |
| Create a controller owned by one screen | `LScopedView.put` |
| Share controllers/services across a feature | `LScope` + `context.levit.find<T>()` |
| Lightweight reusable/overridable state atom | `LevitStore` + `context.levit.findStore(...)` |
| Feature logic with methods, tasks, or external resources | `LevitController` (+ `lx*` shorthands & `own(...)`) |
| Read an already-registered controller in a view | `LView` / `LAsyncView` |
| Rebuild only a small region on state changes | `LWatch` (implicit) or `LBuilder` (single reactive) |
| Render loading / error / success async state | `LStatusBuilder` |
| Show a dialog/sheet that needs page state | `showLevitDialog` / `showLevitModalBottomSheet` |
| Write isolated unit/widget tests | `LevitTestScope` (`levit_testing.dart`) |

---

## Where to Go Next

- **[Migrating from Riverpod, Bloc, or GetX](MIGRATING.md):** Side-by-side
  concept mapping, code translations, gotchas, and incremental adoption.
- **[Advanced Recipes](ADVANCED.md):** Explicit resource ownership with
  `own(...)` (Flutter controllers, timers, stream subscriptions, and third-party
  clients), multi-step cancellable workflows (`LevitTaskGroup`), isolate
  offloading (`ctx.offload`), keyed caching (`lxAsyncMap`), session/route scope
  switching, aliases, `lxValueListenable` interop, and diagnostics.
- **[Runnable Examples](../../examples):** Complete reference apps
  (`field_desk`, `nexus_studio`, `task_board`, `async_catalog`, `pocket_player`,
  `route_scopes`, `scope_playground`). Try [GoRouter deep links](../../examples/route_scopes/lib/academic_deep_link.dart) and [A → B → A cancellation](../../examples/scope_playground/lib/session_requests.dart).
- **Optional Diagnostics & Developer Tooling:**
  - [levit_monitor](../../packages/core/levit_monitor) — opt-in runtime telemetry and redaction.
  - [levit_devtools](../../packages/tools/levit_devtools) — read-only Flutter DevTools extension (Scopes, Reactives, Tasks, Timeline, Diagnostics) over Dart VM Service.
  - [levit_lints](../../packages/tools/levit_lints) — native Dart analyzer plugin (Dart 3.10+, 12 rules) catching lifecycle, ownership, lazy `LxWorker`, `void` registration, redundant `LWatch`, unscoped overlay, and inline builder-source mistakes in your IDE and CI.
  - [levit_mcp](../../packages/tools/levit_mcp) — app-read-only MCP server (plus inspector-local conditional watches) for live runtime inspection by AI coding agents (Dart 3.7+).
- **Reference & Compatibility:**
  - [Upgrading Levit](UPGRADING.md) · [API Stability](STABILITY.md) · [SDK Compatibility](SDK_COMPATIBILITY.md)
  - API Reference on pub.dev: [`levit_flutter`](https://pub.dev/documentation/levit_flutter/latest/) · [`levit`](https://pub.dev/documentation/levit/latest/)
