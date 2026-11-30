// Run from any directory after building the DevTools bundle. See the Field Desk README.
// cspell:words swiftshader requestfailed pageerror textbox
const assert = require("node:assert/strict");
const { spawn } = require("node:child_process");
const { randomBytes } = require("node:crypto");
const { createServer } = require("node:http");
const { createInterface } = require("node:readline");
const path = require("node:path");
const { setTimeout: delay } = require("node:timers/promises");
const { chromium } = require("playwright");

const root = path.resolve(__dirname, "../../..");
const sdk = process.env.FLUTTER_ROOT || path.join(root, ".fvm/flutter_sdk");
const token = randomBytes(24).toString("hex");
const children = [];
const gates = new Map();
let failure, browser, appId, app, diagnosticFrame;
const gate = createServer((req, res) => {
  const [, key, stage] = req.url.split("/");
  const knownStage = ["reading", "editor", "armed", "midway", "timeline", "timelineRolled"].includes(stage)
    || /^worker-photo-[a-f0-9-]+$/.test(stage);
  if (key !== token || !knownStage)
    return res.writeHead(404).end();
  console.log("App reached " + stage);
  gates.set(stage, res);
});

function launch(command, args, cwd, stdout, stderr) {
  const child = spawn(command, args, {
    cwd,
    env: { ...process.env, LEVIT_MCP_TOKEN: token },
  });
  children.push(child);
  child.on("error", (e) => {
    failure = e;
  });
  child.on("exit", (code) => {
    if (!child.killed)
      failure = Error(path.basename(command) + " exited (" + code + ")");
  });
  createInterface({ input: child.stdout }).on("line", stdout);
  createInterface({ input: child.stderr }).on("line", stderr);
  return child;
}

async function until(label, read, timeout = 30000) {
  const deadline = Date.now() + timeout;
  while (Date.now() < deadline) {
    if (failure) throw failure;
    const value = await read();
    if (value) return value;
    await delay(35);
  }
  throw Error("Timed out waiting for " + label);
}

async function main() {
  await new Promise((resolve) => gate.listen(0, "127.0.0.1", resolve));
  let port, vm, devtools, finished, mountedThumbnails;
  const responses = new Map();
  const startRelay = (bindPort) =>
    launch(
      path.join(sdk, "bin/cache/dart-sdk/bin/dart"),
      ["run", "bin/levit_mcp.dart", "--port", String(bindPort)],
      path.join(root, "packages/tools/levit_mcp"),
      (line) => {
        const msg = JSON.parse(line);
        if (msg.id) responses.set(msg.id, msg);
      },
      (line) => {
        const match = line.match(/listening on ws:\/\/127\.0\.0\.1:(\d+)/);
        if (match) port = match[1];
      },
    );
  let relay = startRelay(0);
  let nextId = 1;
  const send = (msg) =>
    relay.stdin.write(JSON.stringify({ jsonrpc: "2.0", ...msg }) + "\n");
  async function rpc(method, params) {
    const id = nextId++;
    send({ id, method, params });
    const msg = await until(method, () => responses.get(id));
    responses.delete(id);
    if (msg.error) throw Error(JSON.stringify(msg.error));
    return msg.result;
  }
  async function tool(name, args = {}) {
    const result = await rpc("tools/call", { name, arguments: args });
    assert.ok(!result.isError, result.content[0].text);
    return JSON.parse(result.content[0].text);
  }
  async function initializeRelay() {
    await until("MCP relay", () => port);
    await rpc("initialize", {
      protocolVersion: "2025-11-25",
      capabilities: {},
      clientInfo: { name: "field-desk-smoke", version: "1" },
    });
    send({ method: "notifications/initialized", params: {} });
  }
  await initializeRelay();
  function driverMessage(line) {
    const mounted = line.match(/MOUNTED_THUMBNAILS ([0-9,]+)/);
    if (mounted) mountedThumbnails = mounted[1].split(",").map(Number);
    if (line.includes("INSPECTION_DRIVER_FAILED"))
      failure = Error(
        "Field Desk driver: " + line.replaceAll(token, "[redacted]"),
      );
    if (line.includes("INSPECTION_RUN_FINISHED")) finished = true;
  }
  app = launch(
    path.join(sdk, "bin/flutter"),
    [
      "run",
      "--machine",
      "--no-pub",
      "-d",
      "macos",
      "--debug",
      "--target=integration_test/inspection.dart",
      "--dart-define=FIELD_DESK_WORKSPACE=smoke-" + token,
      "--dart-define=LEVIT_MCP_TOKEN=" + token,
      "--dart-define=LEVIT_MCP_PORT=" + port,
      "--dart-define=INSPECTION_GATE=http://127.0.0.1:" +
        gate.address().port +
        "/" +
        token,
    ],
    path.join(root, "examples/field_desk"),
    (line) => {
      driverMessage(line);
      if (!line.startsWith("[{")) {
        if (process.env.INSPECTION_VERBOSE)
          console.log(
            line
              .replaceAll(token, "[redacted]")
              .replace(/(?:https?|ws):\/\/\S+/g, "[local URI]"),
          );
        return;
      }
      for (const msg of JSON.parse(line)) {
        if (process.env.INSPECTION_VERBOSE && msg.event !== "app.log")
          console.log(msg.event ?? "response", msg.params?.progressId ?? "");
        if (msg.event === "app.start") appId = msg.params.appId;
        if (msg.event === "app.debugPort") vm = msg.params.wsUri;
        if (msg.event === "app.devTools") devtools = msg.params.uri;
        if (msg.event === "app.log") {
          if (process.env.INSPECTION_VERBOSE)
            console.log(
              msg.params.log
                .replaceAll(token, "[redacted]")
                .replace(/(?:https?|ws):\/\/\S+/g, "[local URI]"),
            );
          if (msg.params.log.includes("INSPECTION_DRIVER_FAILED"))
            failure = Error(msg.params.log);
          if (msg.params.log.includes("INSPECTION_RUN_FINISHED"))
            finished = true;
          if (msg.params.log.includes("Error:"))
            console.error(msg.params.log.replaceAll(token, "[redacted]"));
        }
      }
    },
    (line) => {
      driverMessage(line);
      if (process.env.INSPECTION_VERBOSE || /error:/i.test(line))
        console.error(
          line
            .replaceAll(token, "[redacted]")
            .replace(/(?:https?|ws):\/\/\S+/g, "[local URI]"),
        );
    },
  );
  await until(
    "Field Desk and VM Service",
    () => vm && devtools && gates.has("reading"),
    180000,
  );
  const activity = async () => (await tool("inspect_task_tree")).activeIsolates;
  await until("task telemetry while reading", async () => Array.isArray(await activity()));
  assert.deepEqual(await activity(), []);
  gates.get("reading").end("ready");
  const workers = await until("two confirmed upload isolates", async () => {
    const live = await activity();
    if (live?.length === 2 && live.every(w => gates.has("worker-" + w.taskId)))
      return live;
  });
  const url = new URL(devtools);
  url.pathname = url.pathname.replace(/\/?$/, "/levit_devtools_ext");
  url.searchParams.set("uri", vm);
  browser = await chromium.launch({
    channel: "chrome",
    args: ["--enable-unsafe-swiftshader", "--force-renderer-accessibility"],
  });
  const page = await browser.newPage({
    viewport: { width: 1500, height: 1000 },
  });
  page.setDefaultTimeout(10000);
  page.on("requestfailed", (req) =>
    console.warn(
      "Request failed",
      new URL(req.url()).pathname.split("/").pop(),
      req.failure()?.errorText,
    ),
  );
  if (process.env.INSPECTION_VERBOSE)
    page.on("response", (r) => {
      const file = new URL(r.url()).pathname.split("/").pop();
      if (/\.(js|wasm|html)$/.test(file)) console.log(r.status(), file);
    });
  page.on("pageerror", (e) =>
    console.warn("Browser error", e.message.slice(0, 240)),
  );
  await page.goto(url.href, { waitUntil: "commit" });
  console.log("Field Desk mounted and DevTools host opened.");
  const snapshots = new Map();
  const findInspector = () =>
    until(
      "rendered State Explorer",
      async () => {
        for (const f of page.frames()) {
          await f
            .locator("flt-semantics-placeholder")
            .first()
            .evaluate(
              (e) =>
                e.dispatchEvent(new MouseEvent("click", { bubbles: true })),
              undefined,
              { timeout: 150 },
            )
            .catch(() => {});
          const snapshot = await f
            .locator("body")
            .ariaSnapshot({ timeout: 500 })
            .catch(() => "");
          if (snapshot && snapshots.get(f) !== snapshot) {
            snapshots.set(f, snapshot);
            if (process.env.INSPECTION_VERBOSE)
              console.log("DevTools", snapshot.slice(-850));
          }
          if (
            await f
              .getByRole("button", { name: "State Explorer", exact: true })
              .isVisible()
          )
            return f;
        }
      },
      90000,
    );
  let frame = await findInspector();
  diagnosticFrame = frame;
  const button = (re) => frame.getByRole("button", { name: re, exact: typeof re === "string" });
  const inspect = (args) => tool("inspect_dependencies", args);

  const body = () => frame.locator("body").ariaSnapshot();
  async function searchObjects(text, result) {
    const input = frame.getByRole("textbox", { name: "Search objects" });
    await until("explorer results for " + text, async () => {
      await input.click();
      // Flutter transfers focus from the semantics input to its editing host.
      // Send the edit to the focused control for the whole sequence.
      await page.keyboard.press("End");
      await page.keyboard.press("Shift+Home");
      await page.keyboard.insertText(text);
      await page.keyboard.press("Tab");
      return result.isVisible();
    });
  }
  async function select(name) {
    const item = button(new RegExp("^Inspect " + name + ","));
    await searchObjects(name, item);
    await item.click();
    await frame.getByRole("heading", { name, exact: true }).waitFor();
  }
  const link = (rel, name) => button(new RegExp("^" + rel + " " + name + ","));
  const graph = async () => tool("inspect_reactive_graph");
  const neighbors = async (id) => (await inspect({ anchor: id })).nodes;
  const groupRow = id => button(new RegExp("(?:^|\\s)" + id + "(?:\\s|$)"));
  const executionRow = (id, state) => button(new RegExp("^" + id + "\\s+.*" + state, "s"));
  const [selectedUpload, siblingUpload] = workers;
  assert.equal(selectedUpload.groupId, siblingUpload.groupId);
  await button("Tasks").click();
  await groupRow(selectedUpload.groupId).click();
  for (const w of [siblingUpload, selectedUpload]) {
    assert.equal(w.isolateStep, 1);
    await executionRow(w.taskId, "Isolate active").click();
    await until("live worker on its parent execution", async () => {
      const view = await body();
      return view.includes(w.executionId) && view.includes("Active · step 1");
    });
  }
  async function assertPinnedUpload() {
    assert.ok(await frame.getByRole("heading", {name: selectedUpload.taskId, exact: true}).isVisible());
    assert.ok((await body()).includes(selectedUpload.executionId));
  }
  gates.get("worker-" + siblingUpload.taskId).end("ready");
  await until("sibling upload finished", () => executionRow(siblingUpload.taskId, "succeeded").isVisible());
  await assertPinnedUpload();
  assert.ok((await body()).includes("Active · step 1"));
  gates.get("worker-" + selectedUpload.taskId).end("ready");
  await until("selected upload finished", () => executionRow(selectedUpload.taskId, "succeeded").isVisible());
  await assertPinnedUpload();
  assert.ok((await body()).includes("Inactive"));
  console.log("Tasks kept the same photo execution selected through both completions.");
  await until("mounted evidence gallery", () => gates.has("editor"));
  await until("all offloads exited", async () => (await activity()).length === 0);
  await button("State Explorer").click();
  const editor = await graph();
  const get = (g, name) => g.variables.find((v) => v.name === name);
  const routeSignal = get(editor, "routeVisibility");
  const routeView = (await neighbors("reactive:" + routeSignal.id))
    .find(n => n.relation === "owns" && n.direction === "incoming");
  assert.equal(routeView.name, "LAsyncRouteScope");
  assert.ok((await neighbors(routeView.id)).some(n =>
    n.kind === "scope" && n.name === "Inspection FD-1042"));
  await select("routeVisibility");
  await button("LAsyncRouteScope").click();
  await frame.getByRole("heading", { name: "LAsyncRouteScope", exact: true }).waitFor();
  const orders = get(editor, "orders");
  assert.equal(orders.reactiveKind, "map");
  await select("orders");
  const orderKey = "FD-1042";
  const orderItem = button(new RegExp("^Inspect " + orderKey + ", .*reactive:" + orders.id + "/key:" + orderKey + "$"));
  await orderItem.click();
  await frame.getByRole("heading", { name: orderKey, exact: true }).waitFor();
  assert.ok((await body()).includes("Collection events"));
  await button("orders").click();
  await frame.getByRole("heading", { name: "orders", exact: true }).waitFor();
  console.log("State Explorer verified the orders map, its work-order entry and breadcrumb navigation.");
  for (const name of ["workOrderSnapshots", "evidenceFiles"]) {
    const stream = get(editor, name);
    assert.equal(stream?.reactiveKind, "stream", name);
    assert.ok(stream.listenerCount > 0, name);
  }
  const worker = get(editor, "autosaveWorker"),
    source = get(editor, "draftRevision");
  assert.equal(worker.workerSourceId, source.id);
  assert.ok(worker.structuredValue.value.runCount > 0);
  assert.equal(get(editor, "privateNote").isSensitive, true);
  assert.ok(!JSON.stringify(editor).includes("field-desk-private-note"));
  assert.ok(
    (await neighbors("reactive:" + source.id)).some(
      (n) => n.id === "reactive:" + worker.id,
    ),
  );
  assert.equal(mountedThumbnails.length, 2);
  await searchObjects("thumbnail", button(new RegExp(", reactive:" + mountedThumbnails[0] + "$")));
  for (const thumbId of mountedThumbnails) {
    const thumb = editor.variables.find(v => v.id === thumbId);
    assert.ok(thumb?.name.startsWith("thumbnail["));
    assert.equal(thumb.listenerCount, 1);
    await button(new RegExp(", reactive:" + thumb.id + "$")).click();
    await until("one mounted thumbnail listener", async () =>
      /Active listeners[^\n]*1|Active listeners[^\n]*\n[^\n]*\b1\b/.test(await body()));
  }
  const taskEvents = (await tool("query_timeline", { category:"custom", limit:200 })).events
    .filter(e => e.namespace === "levit.tasks");
  const photoEvents = taskEvents.filter(e => e.attributes.taskId?.startsWith("photo-"));
  const photoIds = [...new Set(photoEvents.map(e => e.attributes.taskId))];
  assert.equal(photoIds.length, 2);
  await button("Tasks").click();
  for (const id of photoIds) {
    const steps = photoEvents.filter(e => e.attributes.taskId === id);
    assert.deepEqual(steps.map(e => e.attributes.transition), ["queued", "started", "progress", "isolateStarted", "progress", "progress", "isolateFinished", "progress", "progress", "finished"]);
    assert.equal(new Set(steps.map(e => e.attributes.executionId)).size, 1);
    const progress = steps.filter(e => e.attributes.transition === "progress").map(e => e.attributes.progress);
    [1 / 3, 4 / 9, 5 / 9, 2 / 3, 1].forEach((expected, i) => assert.ok(Math.abs(progress[i] - expected) < 1e-9));
    const exit = steps.find(e => e.attributes.transition === "isolateFinished").attributes;
    assert.ok(exit.isolateDurationUs > 0);
    assert.equal(exit.isolateOutcome, "succeeded");
    assert.equal(exit.isolateStep, 1);
    assert.equal(steps.at(-1).attributes.outcome, "succeeded");
    await button(new RegExp("^" + id + "(?:\\s|$)")).first().click();
    await until("completed resize on " + id, async () => {
      const view = await body();
      return view.includes(id + " · finished")
        && view.includes("Isolate step 1 · succeeded")
        && view.includes("Inactive")
        && view.includes(workers.find(w => w.taskId === id).executionId);
    });
  }
  console.log("DevTools and MCP verified two live upload isolates, their exits and durations, and the mounted thumbnails.");
  await button("State Explorer").click();
  await select("autosaveWorker");
  await link("Triggered by", "draftRevision").click();
  await link("Triggers", "autosaveWorker").click();
  await button("Diagnostics").click();
  await until("redacted log finding", async () =>
    (await body()).toLowerCase().includes("recent errors"),
  );
  const diagnostic = await tool("diagnose_runtime");
  assert.ok(JSON.stringify(diagnostic).includes("recent_errors"));
  const logs = (await tool("query_timeline", { category: "log", limit: 100 }))
    .events;
  const hidden = logs.find((e) => e.isSensitive && e.level === "error");
  assert.ok(
    hidden && !JSON.stringify(logs).includes("field-desk-private-diagnostic"),
  );
  await button("Timeline").click();
  await button("All events").click();
  await frame.getByRole("menuitem", { name: "Logs", exact: true }).click();
  await button(new RegExp("#" + hidden.seq + "(?![0-9])")).click();
  const logView = await body();
  assert.ok(!logView.includes("field-desk-private-diagnostic"));
  gates.get("editor").end("ready");
  await until("reports view", () => gates.has("armed"));
  const state = await graph();
  assert.ok(!state.variables.some(v => v.id === routeSignal.id));
  assert.ok(mountedThumbnails.every(id => !state.variables.some(v => v.id === id)));
  await button("State Explorer").click();
  for (const id of mountedThumbnails) assert.equal(await button(new RegExp(", reactive:" + id + "$")).count(), 0);
  const progress = get(state, "progress"),
    id = "reactive:" + progress.id;
  const watches = [];
  await button("State Explorer").click();
  await select("progress");
  await button("WorkspaceController").waitFor();
  const subscriber = async () =>
    (await neighbors(id)).find((n) => n.name === "ReportProgress");
  assert.ok(!(await subscriber()));
  for (const [op, value] of [
    ["==", 0.5],
    [">", 1],
  ]) {
    watches.push(
      await tool("create_watch", {
        reactiveId: progress.id,
        operator: op,
        value,
      }),
    );
    await button("Add watch").click();
    if (op !== "==") {
      await button("==").click();
      await frame.getByRole("menuitem", { name: op, exact: true }).click();
    }
    const operand = frame.getByRole("textbox", { name: "JSON scalar" });
    const arm = button("Arm watch");
    await arm.waitFor();
    await until("watch dialog accepted operand", async () => {
      await operand.click();
      await operand.press("ControlOrMeta+a");
      await operand.press("Backspace");
      await operand.pressSequentially(String(value), { delay: 45 });
      if ((await operand.inputValue()) !== String(value)) return false;
      await operand.press("Tab");
      await arm.click();
      return button("Add watch").waitFor({ timeout: 2000 }).then(() => true, () => false);
    });
  }
  gates.get("armed").end("ready");
  await until("held halfway after changing selection", () =>
    gates.has("midway"),
  );
  const view = await until("live report subscriber", subscriber);
  assert.ok((await neighbors(view.id)).some((n) => n.id === id));
  await link("Observed by", "ReportProgress").click();
  await link("Observes", "progress").click();
  gates.get("midway").end("ready");
  await until("report contents verified by app", () => finished);
  await link("Observed by", "ReportProgress").waitFor({ state: "hidden" });
  assert.ok(!(await subscriber()));
  await button(/^Watches/).click();
  await button("Remove watch 2").waitFor();
  const history = await body();
  assert.match(history, /progress == 0\.5[^\n]*?1 hit\b/);
  assert.match(history, /progress > 1[^\n]*?0 hits/);
  await button("Remove watch 1").click();
  await button("Close watches").click();
  for (const [i, watch] of watches.entries()) {
    const hits = await tool("get_watch_hits", { watchId: watch.watchId });
    assert.equal(hits.hitCount, i ? 0 : 1);
    assert.equal(hits.droppedHits, 0);
    if (!i) {
      assert.equal(hits.hits[0].change.value, 0.5);
      assert.equal(hits.hits[0].context.length, 5);
    }
  }
  assert.equal((await tool("list_watches")).watches.length, 2);
  const transitions = async () =>
    (
      await tool("query_timeline", { category: "custom", limit: 200 })
    ).events.filter(
      (e) =>
        e.namespace === "levit.tasks" &&
        e.name === "transition" &&
        e.attributes.taskId === "prepare-report",
    );
  const events = await transitions();
  assert.deepEqual(
    events.map((e) => e.attributes.transition),
    [
      "queued",
      "started",
      "retryScheduled",
      "started",
      "progress",
      "progress",
      "finished",
    ],
  );
  assert.equal(new Set(events.map((e) => e.attributes.executionId)).size, 1);
  assert.deepEqual(
    events
      .filter((e) => e.attributes.transition === "started")
      .map((e) => e.attributes.attempt),
    [1, 2],
  );
  assert.equal(events.at(-1).attributes.outcome, "succeeded");
  async function assertTaskDetails() {
    await until("one rendered history for this execution", async () => {
      const text = await body();
      return (
        text.includes(events[0].attributes.executionId) &&
        events.every((e) =>
          text.includes(
            "prepare-report · " +
              e.attributes.transition +
              " · attempt " +
              e.attributes.attempt,
          ),
        )
      );
    });
    for (const e of events)
      assert.equal(
        await button(new RegExp("#" + e.seq + "(?![0-9])")).count(),
        1,
      );
  }
  async function taskHistory() {
    await button("Tasks").click();
    await groupRow(events[0].attributes.groupId).click();
    await button(/^prepare-report(?:\s|$)/).first().click();
    await assertTaskDetails();
  }
  await taskHistory();
  await button("Refresh").click();
  await taskHistory();
  await page.reload({ waitUntil: "commit" });
  frame = await findInspector();
  diagnosticFrame = frame;
  await taskHistory();
  const oldPort = port;
  port = undefined;
  relay.stdin.end();
  relay.kill("SIGTERM");
  await until(
    "relay shutdown",
    () => relay.exitCode !== null || relay.signalCode,
  );
  relay = startRelay(oldPort);
  await initializeRelay();
  await until("reconnected app", async () =>
    (await tool("list_sessions")).sessions.some(
      (s) => s.sessionId === state.sessionId && s.connected && s.eventCount > 0,
    ),
  );
  assert.deepEqual(
    (await transitions()).map((e) => e.seq),
    events.map((e) => e.seq),
  );
  assert.equal(get(await graph(), "progress").id, progress.id);
  await until("timeline rollover gate", () => gates.has("timeline"));
  gates.get("timeline").end("ready");
  await until("unrelated log traffic", () => gates.has("timelineRolled"));
  await until("final marker in the live timeline", async () =>
    (await tool("query_timeline", { category: "log", limit: 5 })).events.some(e => e.data === "Field Desk retention check 549"));
  assert.equal((await transitions()).length, 0);
  await assertTaskDetails();
  await button("Refresh").click();
  await assertTaskDetails();
  await page.reload({ waitUntil: "commit" });
  frame = await findInspector();
  diagnosticFrame = frame;
  await taskHistory();
  gates.get("timelineRolled").end("ready");
  console.log("All seven report transitions survived 550 unrelated logs, inspector refresh and page reload.");
  console.log(
    "PASS Field Desk · four tabs · autosave dependency · redaction · export retry · frozen selection · scoped subscription · independent watches · reconnect replay",
  );
}

main()
  .catch(async (error) => {
    console.error(String(error).replaceAll(token, "[redacted]"));
    if (diagnosticFrame)
      console.error(
        await diagnosticFrame
          .locator("body")
          .ariaSnapshot({ timeout: 2000 })
          .catch(() => ""),
      );
    process.exitCode = 1;
  })
  .finally(async () => {
    if (browser) await browser.close();
    gate.closeAllConnections();
    gate.close();
    if (appId && app && app.exitCode === null && !app.signalCode) {
      app.stdin.write(
        JSON.stringify([{ id: 1, method: "app.stop", params: { appId } }]) +
          "\n",
      );
      for (let i = 0; i < 50 && app.exitCode === null && !app.signalCode; i++)
        await delay(100);
    }
    for (const child of children.reverse()) {
      child.stdin.end();
      child.kill("SIGTERM");
    }
  });
