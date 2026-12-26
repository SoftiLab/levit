# API Stability

Levit 0.5 is in public beta. This page lists which APIs you can build on, which may
still change, and how changes are announced.

## Versioning

Levit packages follow [Dart's semantic versioning for 0.x releases](https://dart.dev/tools/pub/versioning#semantic-versions):

- Patch releases in the `0.5.x` series preserve stable APIs.
- A minor release, such as `0.4.x` to `0.5.0`, can contain breaking changes.
  Each one is listed under **Breaking** in the package's `CHANGELOG.md` with
  migration notes.

All public Levit packages share version `0.5.0`. Each package still has its
own tag and pub.dev listing. Use a caret constraint such as
`levit_flutter: ^0.5.0` and update your direct Levit dependencies together.

See the [upgrade guide](UPGRADING.md) for breaking changes and migration steps.

### Lifetime defaults

Cancelled tasks retain their worker slots until exit. Scope replacement waits
for initialization and teardown. Both policies support explicit overlap.
Individual cleanup steps have a separate 30-second timeout, inherited from the
parent scope unless configured locally. See [lifecycle guarantees](ADVANCED.md#lifecycle-guarantees)
for exclusive resources and failure reporting.

## Stable APIs

These APIs keep their names, signatures and behavior throughout `0.5.x`.

| Area | Entry points |
| --- | --- |
| Scopes and dependency injection | `LevitScope`, `Levit.put`, `lazyPut`, `lazyPutAsync`, `putFactory`, `putFactoryAsync`, `find`, `findOrNull`, `findAsync`, `delete`, `reset`, `createScope`, `runInScope`, `alias` |
| Owners and cleanup | `LevitController` and its lifecycle (`onInit`, `onBeforeClose`, `onClose`, `own`, `lxComputed`, `lxAsyncComputed`, `lxStream`, `lxFuture`), `LevitDisposable`, `LevitStore`, `LevitAsyncStore`, `Levit.isAutoLinkingEnabled`, `Levit.disableAutoLinking`, `Levit.enableAutoLinking` |
| Reactive state | `LxVar` (`.lx`, `.lxVar(...)`, `.lxNullable`, `.lxVarNullable(...)`), `LxComputed`, `LxAsyncComputed`, `LxFuture`, `LxStream`, `LxList`, `LxMap`, `LxSet`, `LxWorker`, `LxStatus`, `LxReadable`, `Levit.batch`, `Levit.batchAsync`, `Levit.untracked` |
| Flutter widgets | `LScope`, `LScope.async`, `LScopeController`, `LScopedView`, `LView`, `LView.async`, `LRouteScope`, `LRouteScope.async`, `LWatch`, `LWatch.value`, `LWatch.select`, `LWatch.status`, `context.levit`, `isAsyncStoreRegistered`, `isAsyncStoreInstantiated`, `showLevitDialog`, `showLevitModalBottomSheet`, `lxValueListenable`, `asValueListenable` (`LevitValueListenable`) |
| Controller tasks | `LevitTasksMixin` methods (`runTask`, `runLatest`, `runLatestOrNull`, `runDrop`, `runQueued`, `runJoin`, `runCoalesceLatest`), task controls (`cancelTask`, `cancelAllTasks`, `tasks`, `isBusy`, `totalProgress`, `hasBlockingTasks`), `LevitTaskContext`, `LevitTaskPolicy`, `LevitRetryPolicy` |
| Testing | `LevitTestScope` from each kit's `testing.dart` |

## Experimental APIs

These APIs work and are tested, but their shape may change in a minor release
while we collect feedback.

| Area | Entry points | What may change |
| --- | --- | --- |
| Advanced tasks | `LevitTaskContext.offload` and each kit's `tasks.dart`: `LevitTaskEngine`, `LevitTaskGroup`, isolate scheduling, task caching, `LevitTaskMiddleware`, `LevitTaskTelemetry`, `LevitTaskTracker` | Group policies, isolate worker APIs, event fields and telemetry attributes |
| Local widget state | `LLocalState`, `LevitStateMixin` | Constructor parameters, the set of `lx*` shorthands on the mixin and disposal-order details |
| Utilities | Each kit's `utilities.dart`: `LxAsyncMap`, `lxAsyncMap`, loops, timers and countdowns | Eviction and freshness options |
| Middleware | `Levit.addDependencyMiddleware`, `Levit.addStateMiddleware` and the middleware classes | Callback signatures and event payloads |
| Runtime telemetry | `levit_monitor`, including its event schema and `levit_monitor_protocol.dart` | Event names, payload fields and transport options |
| Developer tools | `levit_devtools`, `levit_mcp` and their snapshot comparison tools | Tool names, arguments, lifecycle findings and output fields |
| Analyzer rules | `levit_lints` | New rules can be added in any release. A rule's diagnostics can become stricter in a minor release |

## Internal APIs

Libraries named `spi.dart` are for Levit's own packages. They can change in any
release. Don't import them from application code.

## Reporting a problem

If a patch release breaks code that uses a stable API, please
[open an issue](https://github.com/softilab/levit/issues/new). We treat it as a
bug.

## Related Docs

- [Getting Started](ONBOARDING.md)
- [AI-Assisted Workflow](AI_WORKFLOW.md)
- [Advanced Recipes](ADVANCED.md)
- [Adopting Levit Incrementally](ADOPTING.md)
- [SDK Compatibility](SDK_COMPATIBILITY.md)
