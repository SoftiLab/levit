## 0.3.1

- Add `emitWaitingOnRecompute` to `LxAsyncComputed`, `LxComputed.async` and
  `LxComputed.deferred`. The default remains `false`. A non-null value takes
  precedence over `showWaiting`, deprecated for removal in 0.4.0.
- Preserve normal notification order and coalescing for writes inside
  listeners while an unrelated `batchAsync` is open.

## 0.3.0

- Match repeated passes over computed inputs by identity while preserving
  dynamic subscription changes.
- Add the internal `LxSpi.wrapStandardMap` hook for framework-owned maps
  that use ordinary Dart key equality.

## 0.2.0

- Reuse computed subscriptions when a calculation reads many dependencies
  repeatedly. Dynamic reads still follow changes in dependency order and membership.
- Notify the affected index directly when a list edit changes one position.
  Length and membership observers still receive relevant changes.
- Reuse listener and middleware snapshots until registrations change.

## 0.1.1

- Apply names and diagnostic sensitivity before initialization in stream, future and computed constructors. Add `lxVarNullable` for nullable scalars with optional names and sensitivity.
- Copy entries in `LxMap.from` before the first observer sees the map.

## 0.1.0

- **Breaking** Use `isSuccess` or a typed `LxSuccess` check for current success and `hasLastValue` for retained data. Boolean workers use `LxWorker.watchValue`.
- **Breaking:** Requires Dart 3.2+.
- **Breaking:** Reactive `close()` now returns `Future<void>`, drains admitted work and subscriptions, and aggregates cleanup failures in `LxCleanupException`.
- **Breaking:** Replace `LxFamily` with borrowing map/list entries (`entry(...)`); keyed async caching lives in `LevitAsyncMap` (`levit_dart` / `levit`).
- Add `LxWorker.withContext` for cooperative cancellation (`isCancelled`, `cancelled`, `throwIfCancelled`).
- Add `LxReadable<T>` observation-only interface and `asReadable` across reactive values (`LxBase<T>`), replacing `LxState<T>`.
- Define `LxBool`, `LxInt`, and `LxDouble` as type aliases of `LxVar<bool|int|double>` with typed helper extensions (`LxBoolOperations`, `LxIntOperations`, `LxDoubleOperations`), and standardize named `{initial, name, isSensitive}` parameters on `LxList`, `LxMap`, and `LxSet` (and `.from(...)` factories).
- Add `LxStatus.hasLastValue`, `.fromPrevious(...)`, `.retained(...)`, `when(...)`, and `maybeWhen(...)` (on both `LxStatus<T>` and `LxReadable<LxStatus<T>>`) to preserve nullable retained values and pattern-match async states cleanly.
- **Behavior change:** An `LxComputed` without listeners reuses its last value when read outside a reactive observer, as long as none of the reactive values it read has changed. Building a chain of computed values now computes each link once instead of re-running the whole upstream chain for every new link, so construction time grows linearly with chain length. Values that read collection entries recompute on each read. Call `refresh()` after changing non-reactive inputs.
- Notify dependents in graph-depth order without rescanning the pending queue. Updating a value with many derived dependents, or flushing a batch that changes many derived values, now costs the same per dependent at any size instead of growing with the number of dependents.
- A pull-only `LxComputed` whose inputs change before almost every read skips dependency capture for a run of reads, so its read cost stays close to running the computation directly.
- **Behavior change:** A listener that throws no longer stops the rest of the update. Without reactive-error middleware, the remaining listeners and queued dependents are still notified, the first error is rethrown to the writer, and later errors from the same update go to the current zone. Previously, computed values queued behind the failing listener stayed marked as changed and their listeners stopped receiving updates until something read them.
- Reconnect static computed dependencies, including asynchronous reads, when observation resumes.
- Default `Lx.enableWatchMonitoring` off and add optional `LevitReactiveMetadataObserver` for name, owner, and sensitivity changes.

## 0.0.12

- **Breaking:** reactive `call()` only reads; assign through `.value`.
- Isolate asynchronous batch notification queues by execution context, including nested batches and history middleware.
- Updated internal runtime constraints to `^0.0.12`.

## 0.0.11

- Add `LxStreamCompletionPolicy.close` and `.retain`; `close` remains the
  compatibility default, while `retain` permits explicit source rebinding.
- Add `LxAsyncConcurrency.latest` and `.exhaustLatest` to async computed values
  and workers. `exhaustLatest` runs at most one trailing recomputation.
- Add `LxFamily<K, R>` for lazy keyed reactive resources, explicit
  invalidation, safe diagnostic key formatting, and optional inactivity
  eviction.

## 0.0.10
- Coordinated release version bump.

## 0.0.9
- Coordinated release version bump.

## 0.0.8
- Preserved original stack traces when synchronous `LxComputed` evaluations fail.
- Deprecated the legacy `LevitReactiveBatch.fromChanges` factory.
- Coordinated release version bump.

## 0.0.7
- Bumped version to 0.0.7

## 0.0.6

### Breaking Changes
- **Renamed** `LevitStateMiddlewareChain` to `LevitReactiveMiddlewareChain`.
- Added `isSensitive` property to `LxReactive` interface.

### New Features
- Added `isSensitive` parameter to `lxVar` and `LxReactive` to mark sensitive data (e.g., passwords/tokens) for obfuscation in DevTools/Monitor.

## 0.0.5
- Production-ready documentation (Effective Dart compliance)
- Added `topics` to pubspec for improved discoverability
- Performance and stability improvements

## 0.0.4

- Unified `LevitReactiveMiddleware` architecture.
- Optimized `LxComputed` with batching and smarter dependency tracking.
- Added `LxLxStatus` and improved asynchronous types.
- Fixed memory leaks in deep reactive graphs.
- Performance improvements for large-scale state mutations.

## 0.0.3

- Linting fixes and strict analysis compliance.
- Refactored test coverage for `LxAsyncComputed`.

## 0.0.2

- Added documentation for `LxError`, `LxAsyncComputed`, `LevitReactiveHistoryMiddleware`, `LevitReactiveMiddleware`, and `LevitReactiveNotifier`.
- Fixed lint issues in `core.dart`.
- Added example project.

## 0.0.1

- Initial release.
