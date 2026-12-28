# Getting Started with Levit

Levit gives Flutter and Dart apps one readable, lifecycle-safe model for **state, dependency lifetimes, and async work** — with zero code generation.

For new apps using all Levit tools (including native analyzer lints), use **Flutter 3.38.1+ / Dart 3.10.0+**. Runtime kits also support **Flutter 3.16.0+ / Dart 3.2.0+**. See [SDK Compatibility](SDK_COMPATIBILITY.md).

---

## The 30-Second Mental Model

Four building blocks cover almost every feature you will write:

1. **Reactive values (`.lx`)** — wrap mutable state (`0.lx`, `''.lx`, `<Item>[].lx`) so only widgets reading it rebuild inside `LWatch` or `LWatch.status`.
2. **Controllers (`LevitController`)** — own feature state, derived values (`lxComputed`), async queries (`lxAsyncComputed`), tasks, and external resources (`own(...)`). Reactive fields created in a controller constructor or `onInit()` are tracked and closed automatically.
3. **Scopes (`LScope`, `LScopedView`, `LRouteScope`)** — define how long controllers and services live. When a scope unmounts, Levit cancels active work and disposes owned resources in reverse dependency order.
4. **Edit-time & runtime guardrails** — [`levit_lints`](../../packages/tools/levit_lints/README.md), `LevitTestScope`, [`levit_devtools`](../../packages/tools/levit_devtools/README.md), and [`levit_mcp`](../../packages/tools/levit_mcp/README.md) catch ownership mistakes early and make live state inspectable.

---

## Step 1: Install & Compose Your Root Scope

```bash
# Flutter app
flutter pub add levit_flutter

# Pure Dart (CLI, server, or shared domain package)
dart pub add levit
```

### Kit Entry Points

Both `levit_flutter` and `levit` expose the same four entry points (substitute `levit` for `levit_flutter` in pure Dart):

| Entry point | Provides |
| :-- | :-- |
| `package:levit_flutter/levit_flutter.dart` | Scopes, controllers, stores, reactive state, `lx*` shorthands, `LevitTasksMixin`, `LevitRetryPolicy`, task outcome/exception types, and Flutter widgets/overlays. |
| `package:levit_flutter/utilities.dart` | Keyed queries (`lxAsyncMap`, `LxAsyncMap`), managed loops (`LevitLoopMixin`, `LevitLoopEngine`, plus `LevitLoopLifecycleMixin` in Flutter), and timers (`LevitTimeMixin`, `LevitCountdown`). |
| `package:levit_flutter/tasks.dart` | Standalone `LevitTaskEngine`, `LevitTaskGroup`, isolate workers (`LevitIsolateTaskContext`), caching, `LevitTaskMiddleware`, `LevitTaskTelemetry`, and `LevitTaskTracker`. |
| `package:levit_flutter/testing.dart` | Default kit plus `LevitTestScope` (and `closeScopeLifecycleInTest` in Flutter) for isolated overrides and awaited teardown. |

### Root Scope Setup

Wrap your app in a root `LScope` so services and app-wide controllers resolve cleanly through `context.levit.find<T>()`:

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

Use a block body `{ ... }` in `configure:` callbacks so Dart always infers the concrete type in `scope.put(...)` rather than `void`. Need async startup (such as migrations or restoring a session)? Swap `LScope` for `LScope.async` — see [Real-World App Startup](#real-world-app-startup) below.

---

## Step 2: Build Your First Screen

For screen-local state, use `LScopedView.put`. Levit creates the controller on mount, links its reactive fields automatically, and disposes both when the screen leaves the tree:

```dart
import 'package:flutter/material.dart';
import 'package:levit_flutter/levit_flutter.dart';

class CounterController extends LevitController {
  final count = 0.lx;
  late final doubled = lxComputed(() => count() * 2);

  void increment() => count.value++;
}

class CounterPage extends StatelessWidget {
  const CounterPage({super.key});

  @override
  Widget build(BuildContext context) {
    return LScopedView.put(
      CounterController.new,
      autoWatch: false,
      builder: (context, controller) => Scaffold(
        appBar: AppBar(title: const Text('Counter')),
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
  }
}
```

**Canonical read/write style:**
- Read reactive values with `count()` (`.value` also reads explicitly).
- Write reactive values with `count.value = next` (or `count.value++`).

**How rebuilds stay fast and predictable:**
- `LScopedView` defaults to `autoWatch: true` (convenient for compact widgets). On full pages, set `autoWatch: false` and wrap only the dynamic leaves in `LWatch`.
- A computed value caches its result even while unobserved. A read of
  `DateTime.now()` alone gives it no reactive input to follow. Drive a clock
  from a reactive timer or call `refresh()` when the value needs updating.
- `LWatch` skips rebuilding when a computed value re-evaluates to an equal result. For example, `isFull = lxComputed(() => count() >= 10)` only rebuilds its reader when the boolean flips.
- Keep stream wrappers on their owner (`late final orders = lxStream(() => repo.watchOrders());`) rather than returning a fresh `LxStream` from a getter on every build.

### Reactions & external resources (`onInit` and `own`)

Use `own(...)` for external disposables (Flutter `ChangeNotifier` controllers, stream subscriptions, timers, third-party clients) and create reactive side-effect workers (`LxWorker`) inside `onInit()`:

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

> Always create `LxWorker` instances in `onInit()`, never as `late final` fields (a `late` field does not start observing until first read).

---

## Step 3: Share State Across Widgets and Features

Always resolve dependencies in Flutter widgets with `context.levit.find<T>()`. It checks the nearest `LScope`, walks up ancestor scopes, and falls back to the root scope — keeping scoped overrides and widget tests isolated:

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

- **Feature flows:** Wrap a multi-screen flow (such as checkout or onboarding) in an `LScope` so its dependencies are shared inside the flow and disposed when it exits.
- **Route lifetimes:** Use `LRouteScope` / `LRouteScope.async` when a `Navigator` route owns the scope and you want reactive `LRouteVisibility` (`current`, `covered`, `inactive`).
- **Dialogs & bottom sheets:** Use `showLevitDialog` or `showLevitModalBottomSheet` so overlays inherit the caller's `LScope`. Pass `awaitRemoval: true` when you need to wait until the exit animation finishes before replacing a scope.
- **Local widget-only state:** For ephemeral UI state (hover, expanded, animations), use `LLocalState` or `LevitStateMixin` on a regular `StatefulWidget` instead of creating a controller.

### Lightweight shared or overridable recipes (`LevitStore`)

When you want a small reusable piece of state (or an easily overridden test/subtree token) without writing a full `LevitController`, define a `LevitStore`:

```dart
final themeModeStore = LevitStore((_) => ThemeMode.system.lx);

// Resolve from any widget under an LScope:
final mode = context.levit.findStore(themeModeStore);
```

Stores inherit ancestor instances by default; pass `localOnly: true` for an isolated copy in a child scope, or install typed overrides via `scope.applyOverrides([themeModeStore.overrideWith(...)])`.

---

## Step 4: Load Async Data Cleanly

Use `lxAsyncComputed(...)` on a controller and `LWatch.status` (or `.when(...)` inside `LWatch`) in the UI. When a reactive dependency like `query()` changes, `results` re-evaluates automatically and exposes `LxIdle`, `LxWaiting`, `LxSuccess`, and `LxError`:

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
    return LWatch.status<List<Product>>(
      controller.results,
      onWaiting: (status) => status.hasLastValue
          ? ProductList(items: status.lastValue!) // Stale-while-revalidate
          : const CircularProgressIndicator(),
      onError: (status) => Text('Could not load: ${status.error}'),
      onSuccess: (items) => ProductList(items: items),
    );
  }
}
```

First activation always enters `LxWaiting`. Setting `emitWaitingOnRecompute: true` enters `LxWaiting` on later runs while keeping the previous result in `status.lastValue`; omit it to keep showing the previous status until the next result arrives.

For inline matching without stale-while-revalidate:

```dart
LWatch(
  () => controller.results.when(
    onWaiting: () => const CircularProgressIndicator(),
    onError: (error, _) => Text('Could not load: $error'),
    onSuccess: (items) => ProductList(items: items),
  ),
)
```

For keyed caching, pagination, and cooperative transport cancellation, see [`LxAsyncMap`](ADVANCED.md#2-caching-queries-refreshing-data-and-reconnecting-streams).

---

## Step 5: Test & Guard Early (`LevitTestScope` + `levit_lints`)

### Isolated unit & widget tests

Import `testing.dart` (`package:levit_flutter/testing.dart` or `package:levit/testing.dart`) for `LevitTestScope`. Every test gets its own isolated root scope, typed overrides, and awaited cleanup that fails the test on disposal errors:

```dart
import 'package:levit/testing.dart';
import 'package:test/test.dart';

final counterStore = LevitStore((_) => 0.lx);

void main() {
  test('counter starts from overridden value', () {
    final harness = LevitTestScope(
      overrides: [counterStore.overrideWith((_) => 10.lx)],
    );
    addTearDown(harness.dispose);

    final count = harness.findStore(counterStore);
    expect(count(), 10);
    count.value++;
    expect(count(), 11);
  });
}
```

> In non-widget Flutter tests where controllers own Flutter `ChangeNotifier`s (such as `TextEditingController`), import `LevitTestScope` from `package:levit_flutter/testing.dart` so Flutter disposal adapters initialize automatically.

To verify async unmount teardown in `testWidgets`, attach a `LScopeController` to `LScope` and close it after unmounting (use `closeScopeLifecycleInTest` when controllers own broadcast stream subscriptions inside `FakeAsync`):

```dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter/testing.dart';

testWidgets('unmounting disposes the session scope cleanly', (tester) async {
  final lifecycle = LScopeController();

  await tester.pumpWidget(
    MaterialApp(
      home: LScope(
        lifecycle: lifecycle,
        configure: (scope) {
          scope.put(SessionController.new);
        },
        child: const SessionView(),
      ),
    ),
  );

  await tester.pumpWidget(const SizedBox());
  await closeScopeLifecycleInTest(
    lifecycle,
    pump: tester.pump,
    runAsync: tester.runAsync,
  );
});
```

### Enable native edit-time lints (`levit_lints`)

On Dart 3.10+ (Flutter 3.38.1+), enable [`levit_lints`](../../packages/tools/levit_lints/README.md) in your root `analysis_options.yaml` right from day one. It catches missing `super` lifecycle calls, unowned resources, discarded teardown futures, global widget lookups, and unscoped dialogs directly in your IDE and CI — with zero runtime dependency.

---

## Pure Dart Usage (CLI, Server, Shared Domain)

Outside Flutter, define scope boundaries with `Levit.runInScope` (short-lived jobs/requests) or `Levit.createScope` (long-lived services):

```dart
import 'package:levit/levit.dart';

Future<void> main() async {
  // Short-lived scope (automatically drained and disposed on exit):
  final greeting = await Levit.runInScope(() {
    Levit.put(GreetingService.new);
    return Levit.find<GreetingService>().hello('Levit');
  });

  // Long-lived scope (explicit awaited disposal):
  final appScope = Levit.createScope('server');
  try {
    appScope.put(DatabasePool.new);
    await startServer(appScope);
  } finally {
    await appScope.dispose();
  }
}
```

---

## Real-World App Startup

Production Flutter apps typically combine platform setup (flavors, crash reporting, orientation) with tagged services, lazy repositories, eager startup controllers, and async local migrations.

Keep platform setup in `main()` so crash reporting is active before the first frame, and place your dependency graph and async bootstrap in a root `LScope.async`:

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
    LScope.async(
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
  scope.put<AppConfig>(() => config);
  scope.put<PackageInfoService>(() => packageInfo);

  // Lazy infrastructure (typed enum tags prevent string typos):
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
      signRequest: signUploadPayload,
    ),
    tag: ServiceTag.mediaStorage,
  );
  scope.lazyPut<OrdersRepository>(
    () => OrdersRepository(scope.database, scope.find<ILocalStore>()),
  );

  // Eager app-wide controllers:
  scope.put(AppController.new);
  scope.put(() => AuthController(scope.find<IAuthService>()));
  scope.put(() => StartupController(scope.find<AuthController>()));
}
```

Add thin typed extensions on `LevitScope` and `LevitContext` for autocomplete without introducing global singletons:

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

Move signed-in caches and user repositories into a child `LScope(name: 'session', args: [userId])` under your auth gate — signing out or switching accounts automatically drains tasks and disposes all session state.

---

## Everyday Cheat Sheet

| What you want to do | Reach for |
| :-- | :-- |
| Register app-wide services at startup | Root `LScope` / `LScope.async(configure: ...)` |
| Own a controller for one screen | `LScopedView.put` |
| Share controllers/services across a feature | `LScope` + `context.levit.find<T>()` |
| Bind scope lifetime to a route + visibility | `LRouteScope` / `LRouteScope.async` |
| Ephemeral UI state for one widget | `LLocalState` or `LevitStateMixin` |
| Lightweight shared/overridable state recipe | `LevitStore` + `context.levit.findStore(...)` |
| Feature logic with actions, tasks, or `own(...)` | `LevitController` |
| Focused reactive rebuilds | `LWatch` (implicit) or `LWatch.value` (single source) |
| Render loading / error / success async state | `LWatch.status` or `.when(...)` |
| Scoped dialogs & bottom sheets | `showLevitDialog` / `showLevitModalBottomSheet` |
| Isolated unit & widget tests | `LevitTestScope` (`testing.dart`) |

---

## Where to Go Next

- **[AI-Assisted Flutter Workflow](AI_WORKFLOW.md):** Connect `skills/levit`, `levit_lints`, `LevitTestScope`, `levit_mcp`, and `levit_devtools` into one loop.
- **[Advanced Recipes](ADVANCED.md):** Structured task groups, isolate offloading, keyed query caches (`lxAsyncMap`), session switching, `own(...)`, local widget state, and observability.
- **[Adopting Levit Incrementally](ADOPTING.md):** Introduce Levit in one new feature or route inside an existing Flutter app without rewriting the host.
- **[Runnable Examples](../../examples/README.md):** `field_desk`, `nexus_studio`, `task_board`, `async_catalog`, `pocket_player`, `route_scopes`, and `scope_playground`.
- **Reference:** [Upgrading Levit](UPGRADING.md) · [API Stability](STABILITY.md) · [SDK Compatibility](SDK_COMPATIBILITY.md) · API Docs ([`levit_flutter`](https://pub.dev/documentation/levit_flutter/latest/) · [`levit`](https://pub.dev/documentation/levit/latest/))
