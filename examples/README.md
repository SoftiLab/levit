# Levit Examples

Runnable reference applications showing readable, lifecycle-safe Levit patterns across complex Flutter apps, pure Dart servers, and live DevTools/MCP inspection.

Examples complement the user guides ([Getting Started](../docs/using/ONBOARDING.md), [AI-Assisted Workflow](../docs/using/AI_WORKFLOW.md), [Advanced Recipes](../docs/using/ADVANCED.md)); inline DartDoc and package READMEs remain the API reference.

## Available Examples

| Example | What It Demonstrates |
| :-- | :-- |
| [**Field Desk**](./field_desk/README.md) | Offline-first macOS & Web app with Sembast persistence, isolate photo processing (`ctx.offload`), route vs. workspace lifetimes, and a full DevTools + `levit_mcp` baseline-diff walkthrough. |
| [**Nexus Studio**](./nexus_studio/README.md) | Multi-package Flutter client + Dart server sharing pure-Dart reactive domain logic, undo/redo batches, and dual-session live `levit_mcp` inspection. |
| [**Task Board**](./task_board/README.md) | Feature-scoped controllers, reactive collections, and cancellable save/upload task groups that drain `finally` cleanup before repositories close. |
| [**Async Catalog**](./async_catalog/README.md) | Keyed query caching (`lxAsyncMap`), retained stale-while-revalidate rows, optimistic rollback, and cursor-based append pagination. |
| [**Pocket Player**](./pocket_player/README.md) | Levit working alongside Flutter `StatefulWidget`s: `LevitStateMixin` with tickers, keep-alive, and `didUpdateWidget`, plus `LStateBuilder` for inline local UI state. |
| [**Route Scopes**](./route_scopes/README.md) | `LRouteScope`, `LAsyncRouteScope`, reactive `LRouteVisibility`, and cold-start `GoRouter` deep links through sign-in. |
| [**Scope Playground**](./scope_playground/README.md) | Nested scope isolation, serialized session replacement during async cleanup, revision-guarded late I/O, and typed store overrides in tests. |

## Running an Example

```bash
cd examples/task_board
flutter pub get
flutter run
```
