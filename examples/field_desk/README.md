# Field Desk

An offline field-service workspace for macOS and Chrome. Open a work order, enter an inspection result, attach evidence, and close the job. Reports prepare a portable JSON file from the selected orders. Private technician notes stay in the local database. The three fictional orders are seeded once.

## Run

Bootstrap the repository with `melos bootstrap`, then run these commands from this directory. Use a stable web port so Chrome reopens the same IndexedDB database.

```sh
flutter run -d macos
flutter run -d chrome --web-port 8380
```

## Add inspection photos

Open a work order and choose **Add photos** to select JPEGs and PNGs together. Two photos can be prepared at once. You can leave the inspection and use the activity count on Work orders to return to unfinished items. Cancel a queued or processing photo, retry an individual failure, or dismiss it. A completed photo keeps its place in picker order. Tap its thumbnail to view the saved image.

Field Desk saves an oriented JPEG at quality 85, up to 2048 pixels on its longest edge, with transparency flattened onto white. Reports carry that optimized copy. **Add attachment** keeps the bytes of other files. Saved evidence survives restart. Pending selections and retry handles last for the workspace session.

**Prepare report** captures the selected orders and the attachment IDs that belong to them at that moment. It waits for those photos to finish. A missing or failed photo is identified in Reports. Retry or dismiss the item in its inspection, then prepare a new report. Cancelling a report leaves the photo jobs running.

## Inspect photos and an export

Build the extension from the repository root with `melos run build:devtools`. Launch the debug app and open Flutter’s DevTools link. Choose **levit_devtools**. The app attaches the monitor only in debug builds.

1. Add two photos to an inspection. In **Tasks**, choose the group with the two running uploads and select a `photo-…` execution. Its read, optimize, and save progress stays open as the other upload finishes. On macOS the same execution shows resize progress between the read and save stages. In **State Explorer**, search for `thumbnail[`, choose a thumbnail state variable, and check **Active listeners** while its tile is mounted. Leaving the inspection releases the entry. The async map marks its internal state sensitive, so the monitor exposes the count and redacts the listener identity. Edit the inspection result. In **State Explorer**, select **autosaveWorker** and follow **Triggered by** to **draftRevision**. Enter a private technician note and inspect its redacted reactive.
2. Open **Debug lab**, choose **Retry next export**, **Hold export after first order**, and **Record redacted diagnostic**. Close the dialog. Inspect **Diagnostics** and filter **Timeline** to **Logs**.
3. Open **Reports**, select two orders, and find **WorkspaceController → progress** in the explorer. Arm `== 0.5` and `> 1`. Choose **Prepare report**. Change the selection while the job is paused. The explorer shows **ReportProgress** subscribed to the progress value.
4. Use **Release export** in the lab. The prepared file contains the original two orders. **Tasks** shows both attempts for one execution. **Watches** shows one halfway hit and zero overshoots. Use **Save report** to save locally or download in the browser. **Import report** skips identical records and identifies conflicts by ID.

To check route cleanup, choose **Diagnostics → Capture baseline** on Work orders. Open an inspection, edit its draft and leave after autosave. Choose **Compare**. Repeat with the same baseline and check for listener growth on the same reactive. Reopening the inspection creates fresh IDs. Photo jobs belong to the workspace and can continue after the route closes.

For agent inspection, run the read-only [Levit MCP relay](../../packages/tools/levit_mcp/README.md) and pass the same token to the debug app with `--dart-define=LEVIT_MCP_TOKEN=...`. The default loopback port is 9200. Override it with `LEVIT_MCP_PORT`.

## Verification

From the repository root run `bash examples/field_desk/tool/inspect.sh` on macOS with Chrome, Node 22+, npm, Xcode and the workspace Flutter SDK. The command builds the extension, launches an isolated app workspace, and checks the rendered extension and a separate MCP client against it. It exercises the UI, validates the prepared report, then reconnects both inspectors. The driver pauses two uploads first while reading and then inside their macOS resize workers. MCP checks zero and then two active workers. DevTools selects one upload while both are live. The driver releases the other upload first and checks the selected execution ID after each completion. Both inspectors check their parent executions and completed durations after the workers exit. Each inspector owns its watches.

On Flutter 3.44.9 both inspectors recorded one halfway hit and zero overshoots. The report contained FD-1042 and FD-1043 after FD-1044 was selected mid-export. Reconnecting showed the same seven task events under one execution ID, including both progress updates. The walkthrough then emits 550 unrelated logs, verifies that the report has left Timeline, and checks that Tasks still shows its seven transitions after refresh and page reload.

From this package run `flutter test` for repository and lifecycle tests. Use `bash tool/restart.sh` for the two-process native persistence check. Run `npm ci --prefix tool`, then `flutter build web --release --no-web-resources-cdn && node tool/browser_check.cjs` to edit offline in Chrome, reload at the same origin, and exercise file import and download in release mode.

## Levit feature guide

| Owning lifetime | Pattern and where to try it | What to observe |
| --- | --- | --- |
| Workspace | [Photo queue](lib/photos/queue.dart) | Select several photos. `LevitReactiveTasksMixin` admits two uploads. The [native resizer](lib/photos/native_images.dart) uses `ctx.offload` for optimized copies and thumbnails. Both share two CPU slots, and a waiting resize releases its place on cancellation. Cancelling an upload also cancels its resize. Chrome uses the browser image decoder and canvas. |
| Inspection route | [Thumbnail reads](lib/inspection/editor.dart), [gallery](lib/photos/gallery.dart) | `LStatusBuilder` renders the waiting, error, and image states of each mounted `LevitAsyncMap` entry. Repeated reads share a load and leaving the inspection releases the cache. |
| Workspace and inspection route | [Live work orders](lib/workspace/workspace.dart), [live evidence](lib/inspection/editor.dart) | `LxStream.defer` wraps each Sembast query. The workspace keeps its order index current across tabs. The gallery subscribes while mounted and retains its last list through a stream error. |
| App | [Async scope and repository DI](lib/main.dart), [Sembast storage](lib/data/repository.dart) | The navigator shares one repository. Loading and open failures have distinct states. Closing the app scope closes the database. |
| Workspace | [Store, scalar, list, map, set, computed and batched writes](lib/workspace/workspace.dart), [borrowed map entries](lib/workspace/home.dart) | Search changes the filtered list. Closing an order updates the count. Selection remains available across tabs. |
| Inspection route | [Async route creation, private reactive, async query and owned worker](lib/inspection/editor.dart), [scoped dialog and reactive view](lib/inspection/page.dart) | Refresh retains the visible draft. Leaving the page drains autosave. Reopening creates new reactive IDs. |
| Workspace task group | [Report export](lib/workspace/workspace.dart), [progress view](lib/reports/page.dart) | Navigation leaves the job running. Cancelling the group keeps the previous completed report. |
| Debug workspace | [Diagnostic controls](lib/lab/lab.dart) | Follow a pending initialization, watch a batched threshold crossing, or recreate the probe and see the old watch end. |
| DI scope in tests | [Aliases and async disposal](../../packages/core/levit_scope/test/core/async_disposal_and_alias_test.dart), [factories and early release](../../packages/core/levit_scope/test/core/factory_ownership_contract_test.dart), [store overrides](../../packages/core/levit_dart_core/test/store/store_identity_override_test.dart), [async stores](../../packages/core/levit_dart_core/test/store/levit_async_store_contract_test.dart) | Compare instance identity, overrides inherited by children, and exactly-once cleanup. |
| Reactive owner | [Async computed](../../packages/core/levit_reactive/test/computed/async_computed_wait_test.dart), [stream completion](../../packages/core/levit_reactive/test/async_types/lx_stream_completion_policy_test.dart), [keyed async queries](../../packages/kits/levit_dart/test/utilities/async_map_retention_test.dart) | Observe settled errors, retained values, and when cached queries are released. |
| Task engine | [Conflict policies](../../packages/kits/levit_dart/test/utilities/task_conflict_policy_test.dart), [group deadlines](../../packages/kits/levit_dart/test/utilities/task_group_acceptance_test.dart), [native isolate work](../../packages/kits/levit_dart/test/mixins/tasks_mixin_isolate_behavior_test.dart) | Submit overlapping logical IDs, cancel descendants, and wait for native worker cleanup. |
| Controller | [workspace selection](lib/workspace/workspace.dart), [elapsed-time helpers](../../packages/kits/levit_dart/test/mixins/time_mixin_test.dart), [loop and app lifecycle](../../packages/kits/levit_flutter/test/mixins/levit_loop_lifecycle_mixin_behavior_test.dart) | Observe selection, countdown, and foreground/background behavior across disposal. |
| Widget subtree | [Selector builders](../../packages/core/levit_flutter_core/test/widgets/l_select_builder_test.dart), [route visibility](../route_scopes/README.md), [scope replacement and testing harness](../scope_playground/README.md) | Rebuild a selected projection, cover a route, or replace a scope during async cleanup. |
| Debug isolate | [Middleware and transports](../../packages/core/levit_monitor/README.md), [task bridge](../../packages/kits/levit_dart/test/utilities/task_telemetry_test.dart), [lints](../../packages/tools/levit_lints/README.md) | Inspect bounded, redacted telemetry across transports. Run the analyzer against the same code the app uses. |
| Reactive owner | [Read-only projections](../../packages/core/levit_reactive/test/base_types/lx_readable_and_named_metadata_test.dart), [async concurrency](../../packages/core/levit_reactive/test/async/lx_async_concurrency_test.dart), [Flutter listenable adapter](../../packages/core/levit_flutter_core/test/value_listenable_test.dart) | Borrow a value, replace an in-flight request, and detach a Flutter listener while the source remains usable. |
| Scope and isolate | [Dependency middleware ordering](../../packages/core/levit_scope/test/core/middleware_ordering_contract_test.dart), [batched state middleware](../../packages/core/levit_reactive/test/core/batch_middleware_test.dart), [task tracker](../../packages/kits/levit_dart/test/utilities/task_middleware_tracker_test.dart) | Follow a registration through middleware, inspect the contents of a batch, and see task statistics after completion. |
| Test-owned scope | [Test harness and owned listeners](../../packages/kits/levit_flutter/test/flutter_test_scope_change_notifier_test.dart), [async view resolution](../../packages/core/levit_flutter_core/test/view/test_async_view_behavior.dart) | Close the test scope and check that its controller releases both change notifiers. Watch an async view resolve. |
