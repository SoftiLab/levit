# Adopting Levit Incrementally

Levit does not require a rewrite of your application shell, navigation stack, or existing data layer. Because scopes attach directly to standard Flutter widget subtrees and routes, you can introduce Levit in **one new screen or feature** while the host app keeps owning its existing repositories and services.

New to Levit? Start with [Getting Started](ONBOARDING.md) alongside this guide.

---

## 1. Start in One Feature with Borrowed Host Services

Keep existing app-level repositories or clients owned by your host app, pass them into the new feature via constructor injection, and let `LScopedView.put` own only the new feature's controller and reactive state:

```dart
import 'package:flutter/material.dart';
import 'package:levit_flutter/levit_flutter.dart';

class OrdersRepository implements LevitDisposable {
  final _orders = ['Inspect the pump'];

  String get nextOrder => _orders.first;

  @override
  void dispose() => _orders.clear();
}

class OrdersController extends LevitController {
  OrdersController(this.repository);
  final OrdersRepository repository;

  final filter = ''.lx;
  String get nextOrder => repository.nextOrder;
}

class OrdersFeature extends StatelessWidget {
  const OrdersFeature(this.repository, {super.key});
  final OrdersRepository repository;

  @override
  Widget build(BuildContext context) {
    return LScopedView<OrdersController>.put(
      () => OrdersController(repository),
      builder: (_, controller) => Scaffold(
        appBar: AppBar(title: const Text('Next order')),
        body: Center(child: Text(controller.nextOrder)),
      ),
    );
  }
}
```

**Ownership rule when mixing host and Levit code:**
- **Borrowed host services:** Pass them into your `LevitController` constructor and do **not** register them with `scope.put(...)` or `own(...)`. When the Levit route closes, the controller disposes cleanly while the host repository stays alive.
- **Feature-owned services:** When a feature creates its own disposable repository or client, register its builder in that feature's `LScope` (or call `own(...)` in the controller) so Levit disposes it when the feature exits.

Run the complete example from [`packages/kits/levit_flutter/example`](../../packages/kits/levit_flutter/example/lib/borrowed_repository.dart):

```bash
cd packages/kits/levit_flutter/example
flutter run -d chrome -t lib/borrowed_repository.dart
```

---

## 2. Interoperate with Existing Flutter Widgets & Routers

### Expose reactive state as `ValueListenable<T>`

When existing widgets, animations, or routers (such as `GoRouter.refreshListenable`) expect a Flutter `ValueListenable<T>`, create a borrowing adapter once on your controller with `lxValueListenable(...)`:

```dart
class SessionController extends LevitController {
  final signedIn = false.lx;
  late final signedInListenable = lxValueListenable(signedIn);
}

// Existing Flutter widget or GoRouter:
ValueListenableBuilder<bool>(
  valueListenable: controller.signedInListenable,
  builder: (_, isSignedIn, __) => Text(isSignedIn ? 'Signed in' : 'Guest'),
);
```

The adapter subscribes lazily only while Flutter widgets are listening, and disposing the adapter never closes `signedIn`. See [`packages/kits/levit_flutter/example/lib/countdown_interop.dart`](../../packages/kits/levit_flutter/example/lib/countdown_interop.dart) and [GoRouter deep links through sign-in](ADVANCED.md#gorouter-deep-links-through-sign-in).

### Keep ordinary `StatefulWidget`s where Flutter shines

You never have to convert widgets that need `SingleTickerProviderStateMixin`, `AutomaticKeepAliveClientMixin`, `RestorationMixin`, or `didUpdateWidget`. Add `LevitStateMixin` (after ticker mixins) for automatic `own(...)` / `lx*` disposal, or use `LStateBuilder` for tiny inline state. See [`examples/pocket_player`](../../examples/pocket_player/README.md).

### Use standard navigation and scoped overlays

Levit works directly with `Navigator`, `MaterialApp`, and `GoRouter`:
- Wrap a route's content in `LRouteScope` when route identity or route visibility (`LRouteVisibility.current` / `covered`) is the ownership boundary.
- Use `showLevitDialog` and `showLevitModalBottomSheet` (or `LScope.capture`) when an overlay needs access to the caller's feature scope.

---

## 3. Expand Scope by Scope

Once one feature is running cleanly in production:

1. **Add [`levit_lints`](../../packages/tools/levit_lints/README.md) to your root `analysis_options.yaml`** (and [verify activation in Flutter CI](../../packages/tools/levit_lints/README.md#verify-activation-in-flutter-ci)) so new Levit code stays guarded without affecting the rest of your codebase.
2. **Add [`skills/levit`](../../skills/levit/SKILL.md) and [`levit_mcp`](../../packages/tools/levit_mcp/README.md)** so AI coding assistants write idiomatic Levit code for new features and inspect live scope lifetimes during development (see [AI-Assisted Workflow](AI_WORKFLOW.md)).
3. **Promote shared dependencies upward** into a feature `LScope`, a session `LScope(name: 'session', args: [userId])`, and eventually a root `LScope` / `LAsyncScope` at your own pace.
4. **Use `bindExisting`** when one concrete repository implements multiple domain interfaces so consumers depend only on narrow ports.

---

## Related Docs

- [Getting Started](ONBOARDING.md)
- [AI-Assisted Workflow](AI_WORKFLOW.md)
- [Advanced Recipes](ADVANCED.md)
- [Upgrading Levit](UPGRADING.md)
- [API Stability](STABILITY.md) · [SDK Compatibility](SDK_COMPATIBILITY.md)
