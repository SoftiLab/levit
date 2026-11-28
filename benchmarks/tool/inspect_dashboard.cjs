// Run from any directory after building the DevTools bundle. See benchmarks/README.md.
const assert = require('node:assert/strict');
const { spawn } = require('node:child_process');
const { randomBytes } = require('node:crypto');
const { createServer } = require('node:http');
const { createInterface } = require('node:readline');
const path = require('node:path');
const { setTimeout: delay } = require('node:timers/promises');
const { chromium } = require('playwright');

const root = path.resolve(__dirname, '../..');
const sdk = process.env.FLUTTER_ROOT || path.join(root, '.fvm/flutter_sdk');
const token = randomBytes(24).toString('hex');
const children = [];
let failure, browser, release, appId, app, diagnosticFrame;
const gate = createServer((req, res) => {
  if (req.url !== '/' + token) return res.writeHead(404).end();
  release = () => res.end('ready');
});

function launch(command, args, cwd, stdout, stderr) {
  const child = spawn(command, args, {
    cwd,
    env: { ...process.env, LEVIT_MCP_TOKEN: token },
  });
  children.push(child);
  child.on('error', (e) => {
    failure = e;
  });
  child.on('exit', (code) => {
    failure = Error(path.basename(command) + ' exited (' + code + ')');
  });
  createInterface({ input: child.stdout }).on('line', stdout);
  createInterface({ input: child.stderr }).on('line', stderr);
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
  throw Error('Timed out waiting for ' + label);
}

async function main() {
  await new Promise((resolve) => gate.listen(0, '127.0.0.1', resolve));
  let port, vm, devtools, finished;
  const responses = new Map();
  const relay = launch(
    path.join(sdk, 'bin/cache/dart-sdk/bin/dart'),
    ['run', 'bin/levit_mcp.dart', '--port', '0'],
    path.join(root, 'packages/tools/levit_mcp'),
    (line) => {
      const msg = JSON.parse(line);
      if (msg.id) responses.set(msg.id, msg);
    },
    (line) => {
      const match = line.match(/listening on ws:\/\/127\.0\.0\.1:(\d+)/);
      if (match) port = match[1];
    },
  );
  let nextId = 1;
  const send = (msg) =>
    relay.stdin.write(JSON.stringify({ jsonrpc: '2.0', ...msg }) + '\n');
  async function rpc(method, params) {
    const id = nextId++;
    send({ id, method, params });
    const msg = await until(method, () => responses.get(id));
    responses.delete(id);
    if (msg.error) throw Error(JSON.stringify(msg.error));
    return msg.result;
  }
  async function tool(name, args = {}) {
    const result = await rpc('tools/call', { name, arguments: args });
    assert.ok(!result.isError, result.content[0].text);
    return JSON.parse(result.content[0].text);
  }
  await until('MCP relay', () => port);
  await rpc('initialize', {
    protocolVersion: '2025-11-25',
    capabilities: {},
    clientInfo: { name: 'dashboard-smoke', version: '1' },
  });
  send({ method: 'notifications/initialized', params: {} });
  app = launch(
    path.join(sdk, 'bin/flutter'),
    [
      'run',
      '--machine',
      '--no-pub',
      '-d',
      'macos',
      '--debug',
      '--target=integration_test/inspection_dashboard.dart',
      '--dart-define=LEVIT_MCP_TOKEN=' + token,
      '--dart-define=LEVIT_MCP_PORT=' + port,
      '--dart-define=INSPECTION_GATE=http://127.0.0.1:' +
        gate.address().port +
        '/' +
        token,
    ],
    path.join(root, 'benchmarks'),
    (line) => {
      if (!line.startsWith('[{')) return;
      for (const msg of JSON.parse(line)) {
        if (msg.event === 'app.start') appId = msg.params.appId;
        if (msg.event === 'app.debugPort') vm = msg.params.wsUri;
        if (msg.event === 'app.devTools') devtools = msg.params.uri;
        if (msg.event === 'app.log') {
          if (process.env.INSPECTION_VERBOSE)
            console.log(
              msg.params.log
                .replaceAll(token, '[redacted]')
                .replace(/(?:https?|ws):\/\/\S+/g, '[local URI]'),
            );
          if (msg.params.log.includes('INSPECTION_DRIVER_FAILED'))
            failure = Error(msg.params.log);
          if (msg.params.log.includes('INSPECTION_RUN_FINISHED'))
            finished = true;
          if (msg.params.log.includes('Error:'))
            console.error(msg.params.log.replaceAll(token, '[redacted]'));
        }
      }
    },
    (line) => {
      if (/error:/i.test(line))
        console.error(line.replaceAll(token, '[redacted]'));
    },
  );
  await until(
    'dashboard and VM Service',
    () => vm && devtools && release,
    180000,
  );
  const url = new URL(devtools);
  url.pathname = url.pathname.replace(/\/?$/, '/levit_devtools_ext');
  url.searchParams.set('uri', vm);
  browser = await chromium.launch({
    channel: 'chrome',
    args: ['--enable-unsafe-swiftshader', '--force-renderer-accessibility'],
  });
  const page = await browser.newPage({
    viewport: { width: 1500, height: 1000 },
  });
  page.setDefaultTimeout(10000);
  page.on('requestfailed', (req) =>
    console.warn(
      'Request failed',
      new URL(req.url()).pathname.split('/').pop(),
      req.failure()?.errorText,
    ),
  );
  if (process.env.INSPECTION_VERBOSE)
    page.on('response', (r) => {
      const file = new URL(r.url()).pathname.split('/').pop();
      if (/\.(js|wasm|html)$/.test(file)) console.log(r.status(), file);
    });
  page.on('pageerror', (e) =>
    console.warn('Browser error', e.message.slice(0, 240)),
  );
  await page.goto(url.href, { waitUntil: 'commit' });
  console.log('Dashboard mounted and DevTools host opened.');
  const snapshots = new Map();
  const frame = await until(
    'rendered Dependencies tab',
    async () => {
      for (const f of page.frames()) {
        await f
          .locator('flt-semantics-placeholder')
          .first()
          .evaluate(
            (e) => e.dispatchEvent(new MouseEvent('click', { bubbles: true })),
            undefined,
            { timeout: 150 },
          )
          .catch(() => {});
        const snapshot = await f
          .locator('body')
          .ariaSnapshot({ timeout: 500 })
          .catch(() => '');
        if (snapshot && snapshots.get(f) !== snapshot) {
          snapshots.set(f, snapshot);
          if (process.env.INSPECTION_VERBOSE)
            console.log('DevTools', snapshot.slice(-850));
        }
        if (
          await f
            .getByRole('button', { name: 'Dependencies', exact: true })
            .isVisible()
        )
          return f;
      }
    },
    90000,
  );
  diagnosticFrame = frame;
  const button = (re) => frame.getByRole('button', { name: re });
  const inspect = (args) => tool('inspect_dependencies', args);
  const owner = (await inspect({ query: 'AppBenchmarkController' })).nodes.find(
    (n) => n.kind === 'controller',
  );
  assert.ok(owner);
  const progress = (await inspect({ anchor: owner.id })).nodes.find(
    (n) => n.name === 'progress',
  );
  assert.equal(progress.relation, 'owns');
  const neighbors = async () => (await inspect({ anchor: progress.id })).nodes;
  const subscriber = (nodes) =>
    nodes.find((n) => n.name === '_RunButton' && n.relation === 'observes');
  assert.ok(!subscriber(await neighbors()));

  await button('Dependencies').click();
  await button(/^AppBenchmarkController\b/).click();
  await button(/^progress\b/).click();
  assert.equal(await button(/^_RunButton\b/).count(), 0);
  const watches = [];
  for (const [op, value] of [
    ['==', 0.5],
    ['>', 1],
  ]) {
    watches.push(
      await tool('create_watch', {
        reactiveId: progress.reactiveId,
        operator: op,
        value,
      }),
    );
    await button('Add watch').click();
    if (op !== '==') {
      await button('==').click();
      await frame.getByRole('menuitem', { name: '>', exact: true }).click();
    }
    await frame
      .getByRole('textbox', { name: 'JSON scalar' })
      .fill(String(value));
    await button('Arm watch').click();
  }
  console.log('Both inspectors found progress and armed both predicates.');
  const during = Promise.all([
    (async () => {
      await button(/^_RunButton\b/).click({ timeout: 15000 });
      await button(/^progress\b/).click();
    })(),
    until(
      'MCP view subscription',
      async () => subscriber(await neighbors()),
      15000,
    ),
  ]);
  release();
  const [, view] = await during;
  assert.ok(
    (await inspect({ anchor: view.id })).nodes.some(
      (n) => n.id === progress.id && n.direction === 'outgoing',
    ),
  );
  console.log(
    'Observed the mounted RunButton subscription in both inspectors.',
  );
  let lastStatus;
  await until(
    'completed two-workload dashboard run',
    async () => {
      const graph = await tool('inspect_reactive_graph');
      const value = (name) =>
        graph.variables.find((v) => v.name === name)?.value;
      const status = value('status');
      if (lastStatus !== status) {
        console.log('Dashboard status:', status);
        lastStatus = status;
      }
      return finished || (status === 'Done!' && value('isRunning') === 'false');
    },
    60000,
  );
  const selections = await tool('query_timeline', {
    type: 'state_change',
    limit: 200,
  });
  assert.ok(
    selections.events.some(
      (e) =>
        e.name === 'selectedFrameworks' &&
        e.newValue === '[Framework.vanilla, Framework.getx]',
    ),
  );
  assert.deepEqual(
    selections.events
      .filter((e) => e.name === 'status' && e.newValue.startsWith('Running '))
      .sort((a, b) => a.seq - b.seq)
      .map((e) => e.newValue),
    [
      'Running Fan Out Update on Vanilla...',
      'Running Fan In Update on Vanilla...',
    ],
  );
  await button(/^_RunButton\b/).waitFor({ state: 'hidden' });
  assert.ok(!subscriber(await neighbors()));
  await button('Watches').click();
  for (const [i, watch] of watches.entries()) {
    const hits = await tool('get_watch_hits', { watchId: watch.watchId });
    assert.equal(hits.hitCount, i === 0 ? 1 : 0);
    assert.equal(hits.droppedHits, 0);
    if (i === 0) {
      assert.equal(hits.hits[0].change.value, 0.5);
      assert.equal(hits.hits[0].context.length, 5);
    }
  }
  const history = await frame.locator('body').ariaSnapshot();
  assert.match(history, /progress == 0\.5[^\n]*?1 hit\b/);
  assert.match(history, /progress > 1[^\n]*?0 hits/);
  await button('Remove watch 1').click();
  await frame
    .getByRole('group', { name: /^progress == 0\.5/ })
    .waitFor({ state: 'hidden' });
  await button('Remove watch 1').waitFor({ state: 'hidden' });
  assert.equal((await tool('list_watches')).watches.length, 2);
  console.log(
    'PASS live subscription, branch cleanup, halfway hit, zero overshoots and independent removal.',
  );
}

main()
  .catch(async (error) => {
    console.error(String(error).replaceAll(token, '[redacted]'));
    if (diagnosticFrame)
      console.error(
        await diagnosticFrame
          .locator('body')
          .ariaSnapshot({ timeout: 2000 })
          .catch(() => ''),
      );
    process.exitCode = 1;
  })
  .finally(async () => {
    if (browser) await browser.close();
    gate.closeAllConnections();
    gate.close();
    if (appId && app && app.exitCode === null && !app.signalCode) {
      app.stdin.write(
        JSON.stringify([{ id: 1, method: 'app.stop', params: { appId } }]) +
          '\n',
      );
      for (let i = 0; i < 50 && app.exitCode === null && !app.signalCode; i++)
        await delay(100);
    }
    for (const child of children.reverse()) {
      child.stdin.end();
      child.kill('SIGTERM');
    }
  });
