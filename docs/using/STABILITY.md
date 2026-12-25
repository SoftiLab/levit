# API Stability

Levit 0.4 is in public beta. This page lists which APIs you can build on, which may
still change, and how changes are announced.

## Versioning

Levit packages follow [Dart's semantic versioning for 0.x releases](https://dart.dev/tools/pub/versioning#semantic-versions):

- Patch releases in the `0.4.x` series preserve stable APIs.
- A minor release, such as `0.1.x` to `0.2.0`, can contain breaking changes.
  Each one is listed under **Breaking** in the package's `CHANGELOG.md` with
  migration notes.

All public Levit packages share version `0.4.0`. Each package still has its
own tag and pub.dev listing. Use a caret constraint such as
`levit_flutter: ^0.4.0` and update your direct Levit dependencies together.

**Changes in 0.4.0** — This minor release changes the behavior of some stable
APIs, mainly how errors are reported, the order of teardown and where tasks can
be submitted. Calls to `lxAsyncComputed` still work, but custom implementations
of `LevitRef.lxAsyncComputed` and overrides of the helper on `LevitController`
or `LevitStateMixin` must accept the new optional named parameter
`bool? emitWaitingOnRecompute`. Keep accepting `showWaiting` through `0.4.x`. It
is deprecated and scheduled for removal in `0.5.0`. See the
[0.4.0 upgrade instructions](UPGRADING.md#upgrading-to-levit-040).

**Compatibility exception in 0.1.1** — Custom implementations of `LevitRef`
and overrides of the affected `LevitController` helpers must accept the new
optional `isSensitive` parameter. See the
[0.1.1 upgrade instructions](UPGRADING.md#upgrading-to-levit-011).

## Stable APIs

Levit `0.2.0` changes how `LWatch` treats recreated wrappers.
See [upgrading to Levit 0.2.0](UPGRADING.md#upgrading-to-levit-020) for the
owner-managed stream pattern.

These APIs keep their names, signatures and behavior throughout `0.4.x`.

| Area | Entry points |
| --- | --- |
| Scopes and dependency injection | `LevitScope`, `Levit.put`, `lazyPut`, `lazyPutAsync`, `find`, `findOrNull`, `findAsync`, `delete`, `reset`, `createScope`, `runInScope`, `bindExisting` |
| Owners and cleanup | `LevitController` and its lifecycle (`onInit`, `onBeforeClose`, `onClose`, `own`, `lxComputed`, `lxAsyncComputed`, `lxStream`, `lxFuture`), `LevitDisposable`, `LevitStore`, `LevitAsyncStore`, `Levit.isAutoLinkingEnabled`, `Levit.disableAutoLinking`, `Levit.enableAutoLinking` |
| Reactive state | `LxVar` (`.lx`, `.lxVar(...)`, `.lxNullable`, `.lxVarNullable(...)`), `LxComputed`, `LxAsyncComputed`, `LxFuture`, `LxStream`, `LxList`, `LxMap`, `LxSet`, `LxWorker`, `LxStatus`, `LxReadable`, `Levit.batch`, `Levit.batchAsync`, `Levit.untracked` |
| Flutter widgets | `LScope`, `LAsyncScope`, `LevitScopeLifecycleController`, `LScopedView`, `LView`, `LAsyncView`, `LRouteScope`, `LAsyncRouteScope`, `LWatch`, `LBuilder`, `LSelectorBuilder`, `LStatusBuilder`, `context.levit`, `showLevitDialog`, `showLevitModalBottomSheet`, `lxValueListenable`, `asValueListenable` (`LevitValueListenable`) |
| Controller tasks | `LevitTasksMixin` and `LevitReactiveTasksMixin` shared methods (`runTask`, `runLatest`, `runLatestOrNull`, `runDrop`, `runQueued`, `runJoin`, `runCoalesceLatest`), `LevitReactiveTasksMixin` task controls (`cancelTask`, `cancelAllTasks`, `tasks`, `isBusy`, `totalProgress`, `hasBlockingTasks`), `LevitTaskContext`, `LevitTaskConflictPolicy`, `LevitRetryPolicy` |
| Testing | `LevitTestScope` from each kit's `levit_testing.dart` |

## Experimental APIs

These APIs work and are tested, but their shape may change in a minor release
while we collect feedback.

| Area | Entry points | What may change |
| --- | --- | --- |
| Advanced tasks | `LevitTaskContext.offload` and each kit's `tasks.dart`: `LevitTaskEngine`, `LevitTaskGroup`, isolate scheduling, task caching, `LevitTaskMiddleware`, `LevitTaskTelemetry`, `LevitTaskTracker` | Group policies, isolate worker APIs, event fields and telemetry attributes |
| Local widget state | `LStateBuilder`, `LevitStateMixin` | Constructor parameters, the set of `lx*` shorthands on the mixin and disposal-order details |
| Utilities | Each kit's `utilities.dart`: `LevitAsyncMap`, `lxAsyncMap`, loops, timers and countdowns | Eviction and freshness options |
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
