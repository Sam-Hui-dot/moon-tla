// Run against the local build with node demo/studio_browser.js.
const assert = require("node:assert/strict");
const fs = require("node:fs/promises");
const http = require("node:http");
const path = require("node:path");
const { parseArgs } = require("node:util");

const docs = path.join(__dirname, "..", "docs");
const assets = new Map([
  ["/index.html", "text/html"],
  ["/moon-tla.js", "text/javascript"],
  ["/samples.js", "text/javascript"],
  ["/debugger.js", "text/javascript"],
]);

async function startServer() {
  const files = new Map(await Promise.all([...assets].map(async ([url, type]) => {
    let body;
    try {
      body = await fs.readFile(path.join(docs, url.slice(1)));
    } catch (error) {
      if (error.code === "ENOENT") {
        throw new Error("Missing Studio asset " + url + ". Run python3 demo/build_web.py first.");
      }
      throw error;
    }
    return [url, { body, type }];
  })));
  const server = http.createServer((req, res) => {
    const file = files.get(req.url);
    if (!file || req.method !== "GET") {
      res.writeHead(404).end();
      return;
    }
    res.writeHead(200, { "Content-Type": file.type + "; charset=utf-8" });
    res.end(file.body);
  });
  await new Promise((resolve, reject) => {
    server.once("error", reject);
    server.listen(0, "127.0.0.1", resolve);
  });
  return server;
}

function loadPlaywright() {
  try {
    return require(require.resolve("playwright", {
      paths: [__dirname, path.join(__dirname, "out", "playwright")],
    }));
  } catch (error) {
    if (error.code !== "MODULE_NOT_FOUND") throw error;
    throw new Error("Install Playwright with npm install --prefix demo/out/playwright --no-save playwright.");
  }
}

async function download(page, selector, filename) {
  const [file] = await Promise.all([page.waitForEvent("download"), page.click(selector)]);
  assert.equal(file.suggestedFilename(), filename);
  assert.equal(await file.failure(), null);
  return fs.readFile(await file.path(), "utf8");
}

async function verifyStudio(page, capture) {
  const output = page.locator("#output-body");
  const assertText = async (selector, expected) => {
    const locator = typeof selector === "string" ? page.locator(selector) : selector;
    await locator.waitFor();
    const actual = await locator.innerText();
    assert.ok(actual.includes(expected), "Expected " + expected + " in " + actual);
  };
  const verdict = async expected => assert.equal(await page.locator("#kpi-verdict").innerText(), expected);
  const preset = async id => page.selectOption("#spec-select", id);
  const tab = async name => page.click('[data-tab="' + name + '"]');
  const injectBug = async id => {
    await assertText("#pair-toggle-btn", "Inject Bug");
    await page.click("#pair-toggle-btn");
    assert.equal(await page.inputValue("#spec-select"), id);
  };
  const closeReplay = async () => {
    const summary = page.locator("#replay-panel[open] > summary");
    if (await summary.count()) await summary.click();
  };
  const root = async step => {
    const button = output.locator("button.root");
    assert.equal(await button.getAttribute("data-jump"), String(step));
    const card = output.locator('svg.moon-tla-trace g[data-trace-step="' + step + '"]');
    assert.match(await card.textContent(), /ROOT CAUSE/);
    await button.click();
    assert.ok(await card.evaluate(node => {
      const card = node.getBoundingClientRect();
      const pane = document.querySelector("#output-body").getBoundingClientRect();
      return card.top >= pane.top - 1 && card.bottom <= pane.bottom + 1 &&
        card.top >= -1 && card.bottom <= window.innerHeight + 1;
    }), "Root state " + step + " should be in view after the jump");
  };
  const sourceJump = async (name, pattern) => {
    await tab("coverage");
    const button = page.getByRole("table", { name: "Action coverage" }).getByRole("button", {
      name: new RegExp("^" + name + " · L[0-9]+$"),
    }).first();
    const line = Number(await button.getAttribute("data-line"));
    assert.ok(line > 0);
    await button.click();
    const editor = await page.locator("#tla-editor").evaluate(node => ({
      focused: document.activeElement === node,
      selected: node.value.slice(node.selectionStart, node.selectionEnd),
      line: node.value.slice(0, node.selectionStart).split("\n").length,
    }));
    assert.ok(editor.focused, "Action Coverage should focus the source editor");
    assert.equal(editor.line, line);
    assert.match(editor.selected.trim(), pattern);
  };
  const replay = async expected => {
    await page.click("#replay-now");
    await assertText("#replay-status", expected);
    await page.locator("#replay-svg svg.moon-tla-replay").waitFor();
    const itf = JSON.parse(await page.inputValue("#replay-source"));
    assert.ok(itf["#meta"] && itf.vars.length && itf.states.length > 1);
    return itf;
  };

  await preset("RaftElection");
  await verdict("PASS");
  await page.locator("#output-body svg.moon-tla-trace").waitFor();
  assert.equal(await page.locator("#dl-itf-btn").isDisabled(), true);
  await capture("01-raft-pass");
  await injectBug("RaftSplitBrainBuggy");
  await verdict("VIOLATION");
  await assertText(".diagnosis", "both won majorities");
  await root(4);
  await capture("02-raft-root", 4);
  const exportItf = JSON.parse(await download(page, "#dl-itf-btn", "RaftSplitBrainBuggy-trace.itf.json"));
  const raft = await replay("FAIL at step 6 · INVARIANT ElectionSafety");
  assert.deepEqual(raft, exportItf);
  assert.equal(raft.states.length, 7);
  await page.locator("#replay-steps li.k-err").waitFor();
  await closeReplay();
  await tab("diff");
  await assertText(output.locator('tr.root[data-trace-step="4"]'), "GrantVote(n1, n2)");
  await tab("report");
  await assertText("#output-body", "ElectionSafety");

  await preset("SharedGate");
  await verdict("PASS");
  await injectBug("SharedGateBuggy");
  await verdict("VIOLATION");
  await assertText(".diagnosis", "Process beta then entered");
  await assertText(".diagnosis", "when alpha entered the critical section");
  await root(5);
  await sourceJump("Acquire", /^Acquire\(i\) ==/);
  await replay("FAIL at step 4 · INVARIANT MutualExclusion");
  await closeReplay();

  await preset("LockOrder");
  await verdict("PASS");
  await injectBug("LockOrderBuggy");
  await verdict("DEADLOCK");
  const guards = page.getByRole("region", { name: "Deadlock guards" });
  await assertText(guards, "All 6 action instances have a false guard");
  const rows = guards.locator("tbody tr");
  assert.equal(await rows.count(), 6);
  assert.deepEqual(await rows.evaluateAll(items => items.map(row =>
    Array.from(row.cells, cell => cell.textContent.trim()),
  )), [
    ["TakeFirst(1)", 'pc[1] = "idle"', 'pc[1] = "waiting"'],
    ["TakeSecond(1)", "owner[2] = 0", "owner[2] = 2"],
    ["Release(1)", 'pc[1] = "holding"', 'pc[1] = "waiting"'],
    ["TakeFirst(2)", 'pc[2] = "idle"', 'pc[2] = "waiting"'],
    ["TakeSecond(2)", "owner[1] = 0", "owner[1] = 1"],
    ["Release(2)", 'pc[2] = "holding"', 'pc[2] = "waiting"'],
  ]);
  await capture("03-deadlock-guards");
  await root(3);
  await sourceJump("TakeSecond", /^TakeSecond\(p\) ==/);
  await capture("04-coverage-source");
  assert.equal((await replay("PASS · valid trace")).states.length, 3);
  await capture("05-deadlock-replay");
  await assertText("#pair-toggle-btn", "Switch to Safe");
  await page.click("#pair-toggle-btn");
  await verdict("PASS");
  await assertText("#pair-toggle-btn", "Inject Bug");
  await closeReplay();

  await preset("TwoPhaseBuggyLarge");
  await verdict("VIOLATION");
  assert.equal(await page.inputValue("#studio-mode"), "simulate");
  await assertText("#sim-note", "Seed 42 · 1/50 traces · depth limit 64");
  await root(17);
  await capture("06-simulate-root", 17);
  await tab("coverage");
  await assertText("#output-body", "Partial exploration");
  await assertText(page.getByRole("table", { name: "Action coverage" }), "TMCommit");
  assert.equal((await replay("FAIL at step 17 · INVARIANT TCConsistent")).states.length, 18);
  await capture("07-simulate-replay");
  await closeReplay();

  await page.selectOption("#spec-select", "QueensPluscal");
  await page.click("#run-btn");
  await assertText("#kpi-verdict", "PASS");
  await page.check("#chk-coverage");
  await page.click("#run-btn");
  await page.click('[data-tab="coverage"]');
  await assertText("thead", "PlusCal source");
  await assertText("tbody", "nxtQ (L");
  await page.uncheck("#chk-coverage");
  await page.click('[data-tab="translation"]');
  await assertText("#output-body", "BEGIN TRANSLATION");
  await page.click('[data-tab="graph"]');
  await page.locator("#output-body svg.moon-tla-graph").waitFor();

  await page.selectOption("#studio-mode", "debug");
  await page.selectOption("#debug-initial", "0");
  await assertText("#debug-choices", "nxtQ");
  await page.locator("#debug-choices button").first().click();
  await page.locator("#debug-state mark").first().waitFor();
  await page.click("#debug-back");
  if (await page.inputValue("#debug-position") !== "0") throw new Error("PlusCal Back failed");
  await page.selectOption("#debug-position", "1");
  if (await page.inputValue("#debug-position") !== "1") throw new Error("PlusCal trace jump failed");

  await page.uncheck("#chk-pluscal");
  await page.fill("#tla-editor", [
    "---- MODULE Steps ----", "EXTENDS Naturals", "VARIABLE x", "Init == x \\in {0, 1}",
    "Advance == x < 2 /\\ x' = x + 1", "Next == Advance", "Safe == x < 2",
    "Display == [counter |-> x + 10]", "====",
  ].join("\n"));
  await page.fill("#cfg-editor", "INVARIANT Safe");
  await page.click("#run-btn");
  await assertText("#debug-status", "2 initial states");
  await page.selectOption("#debug-initial", "1");
  await assertText("#debug-state", "x = 1");
  await assertText("#debug-state", "Safe · Holds");
  await page.getByRole("button", { name: /Advance/ }).click();
  await assertText("#debug-state mark", "x = 2");
  await assertText("#debug-state", "Safe · Violated");
  await assertText("#debug-status", "No enabled actions");
  const debuggerSvg = page.waitForEvent("download");
  await page.click("#debug-export");
  await page.locator("#debug-svg svg.moon-tla-trace").waitFor();
  if (!(await debuggerSvg).suggestedFilename().endsWith("-simulation.svg")) {
    throw new Error("Simulation SVG download missing");
  }
  const debuggerItf = page.waitForEvent("download");
  await page.click("#debug-itf");
  if (!(await debuggerItf).suggestedFilename().endsWith("-simulation.itf.json")) {
    throw new Error("Debugger ITF download missing");
  }
  const external = (values) => JSON.stringify({
    vars: ["x"],
    states: values.map(value => ({ x: { "#bigint": String(value) } })),
  });
  await page.locator("#replay-panel > summary").click();
  await page.fill("#replay-source", external([0, 0, 1]));
  await page.click("#replay-run");
  await assertText("#replay-status", "FAIL at step 1");
  await page.check("#replay-stutter");
  await page.click("#replay-run");
  await assertText("#replay-status", "PASS");
  await assertText("#replay-steps", "Stuttering");
  await assertText("#replay-steps", "Advance");
  const replaySvg = page.waitForEvent("download");
  await page.click("#replay-svg-download");
  if (!(await replaySvg).suggestedFilename().endsWith("-replay.svg")) {
    throw new Error("Replay SVG download missing");
  }
  await page.locator("#replay-file").setInputFiles({
    name: "external.itf.json",
    mimeType: "application/json",
    buffer: Buffer.from(external([0, 3])),
  });
  await page.waitForFunction(() => JSON.parse(document.querySelector("#replay-source").value)
    .states.at(-1).x["#bigint"] === "3");
  await page.click("#replay-run");
  await assertText("#replay-status", "FAIL at step 1");
  await assertText("#replay-svg", "expected 1, observed 3");

  await page.click("#debug-back");
  await assertText("#debug-state", "Safe · Holds");
  await page.fill("#cfg-editor", "INVARIANT Safe\nALIAS Display");
  await page.click("#run-btn");
  await page.selectOption("#debug-initial", "1");
  await assertText("#debug-state", "counter = 11");
  await page.getByRole("button", { name: /Advance/ }).click();
  await assertText("#debug-state mark", "counter = 12");
  await page.selectOption("#studio-mode", "check");
  await page.check("#chk-coverage");
  await page.fill("#tla-editor", [
    "---- MODULE Diagnostics ----", "EXTENDS Naturals", "VARIABLE x", "CONSTANT Unused",
    "Init == x = 0",
    "Advance == x < 2 /\\ x' = x + 1",
    "Dead == FALSE /\\ UNCHANGED x",
    "Stay == UNCHANGED x",
    "Next == Advance \\/ Dead \\/ Stay",
    "====",
  ].join("\n"));
  await page.fill("#cfg-editor", "CONSTANT Unused = 0");
  await page.click("#run-btn");
  await assertText("#kpi-verdict", "PASS");
  await page.click('[data-tab="coverage"]');
  await assertText('table[aria-label="Action coverage"]', "Init");
  if (await page.getByText("PlusCal source", { exact: true }).count()) {
    throw new Error("PlusCal source column leaked into TLA+");
  }
  const dead = page.locator("tr.zero-hits");
  if (await dead.count() !== 1) throw new Error("Expected one zero-hit action");
  await assertText("tr.zero-hits", "Dead");
  await assertText("tr.zero-hits", "DEAD");
  await page.fill("#cfg-editor", "CONSTANT Unused = 0\nALIAS Missing");
  await page.click('[data-tab="lint"]');
  await assertText('[aria-label="Lint diagnostics"]', "[unused-constant]");
  await assertText('[aria-label="Lint diagnostics"]', "[dead-action]");
  await assertText('[aria-label="Lint diagnostics"]', "[undefined-config-operator]");
  await assertText('[aria-label="Lint diagnostics"]', "ALIAS refers to undefined operator 'Missing'");
  await page.check("#chk-pluscal");
  await page.fill("#tla-editor", [
    "---- MODULE Workers ----", "(* --algorithm Workers {",
    "process (Worker \\in {1, 2}) {", "  Start: goto Done;",
    "  Unused: skip;", "}", "} *)", "====",
  ].join("\n"));
  await page.fill("#cfg-editor", "");
  await page.click("#run-btn");
  await page.click('[data-tab="coverage"]');
  await assertText("tbody", "Worker / Start (L4-4)");
  await assertText("tr.zero-hits", "Worker / Unused (L5-5)");
  await assertText("tr.zero-hits", "DEAD");

}

// Keep the Studio header and active pane visible in a viewport-sized recording.
async function captureFrame(page, filename, rootStep) {
  const style = await page.addStyleTag({ content: [
    "body { height: 100vh; min-height: 0; overflow: hidden; }",
    "header, footer, #check-tabs, #check-metrics, #sim-note { flex-shrink: 0; }",
    "main { min-height: 0; grid-template-rows: minmax(0, 1fr); }",
    ".pane, .editors, #tla-editor { min-height: 0; }",
    "#cfg-editor { flex: 0 0 100px; }",
    '[aria-label="Deadlock guards"] .diff-table :is(td, th) { padding: 3px 8px; }',
    '[aria-label="Deadlock guards"] td button { padding: 4px 8px; margin-bottom: 0; }',
    ".pane:has(#replay-panel[open]) #output-body { flex: 0 0 75px; }",
    "#replay-panel[open] { flex: 1; margin-top: 0; border-top: 1px solid var(--border); }",
    "#replay-source { height: 76px; min-height: 0; }",
  ].join("\n") });
  try {
    await page.evaluate(step => {
      window.scrollTo(0, 0);
      const output = document.querySelector("#output-body");
      output.scrollTop = 0;
      if (step !== undefined) {
        output.querySelector('[data-trace-step="' + step + '"]').scrollIntoView({ block: "center" });
      }
      document.querySelector("#replay-panel").scrollTop = 0;
    }, rootStep);
    const lastGuard = page.locator('#output-body [aria-label="Deadlock guards"] tbody tr').last();
    if (rootStep === undefined && await lastGuard.count()) {
      assert.ok(await lastGuard.evaluate(row => row.getBoundingClientRect().bottom <=
        document.querySelector("#output-body").getBoundingClientRect().bottom),
      "All six deadlock guards should fit in the capture");
    }
    await page.mouse.move(0, 0);
    await page.screenshot({ path: filename, animations: "disabled" });
  } finally {
    await style.evaluate(node => node.remove());
  }
}

async function main() {
  const { values } = parseArgs({
    options: { "capture-dir": { type: "string" } },
  });
  const captureDir = values["capture-dir"];
  if (captureDir) await fs.mkdir(captureDir, { recursive: true });
  const { chromium } = loadPlaywright();
  const server = await startServer();
  const origin = "http://127.0.0.1:" + server.address().port;
  const failures = { console_errors: [], page_errors: [], request_failed: [], non_200: [] };
  let browser;
  try {
    browser = await chromium.launch({ channel: "msedge", headless: true });
    console.log("Headless Microsoft Edge " + browser.version());
    const context = await browser.newContext({
      acceptDownloads: true,
      serviceWorkers: "block",
      viewport: { width: 1280, height: 800 },
      deviceScaleFactor: 1,
    });
    await context.route(/^https?:\/\//, route => {
      const url = new URL(route.request().url());
      return url.origin === origin ? route.continue() : route.abort("blockedbyclient");
    });
    const page = await context.newPage();
    page.setDefaultTimeout(8000);
    page.on("console", message => {
      if (message.type() === "error") failures.console_errors.push(message.text());
    });
    page.on("pageerror", error => failures.page_errors.push(error.message));
    page.on("requestfailed", request => failures.request_failed.push(
      request.url() + " " + request.failure()?.errorText,
    ));
    const successfulAssets = new Set();
    page.on("response", response => {
      if (response.status() !== 200) failures.non_200.push(response.status() + " " + response.url());
      else successfulAssets.add(new URL(response.url()).pathname);
    });
    await page.goto(origin + "/index.html", { waitUntil: "load" });
    assert.deepEqual([...successfulAssets].sort(), [...assets.keys()].sort());
    await verifyStudio(page, async (name, rootStep) => {
      if (!captureDir) return;
      await captureFrame(page, path.join(captureDir, name + ".png"), rootStep);
    });
  } finally {
    try {
      await browser?.close();
    } finally {
      await new Promise(resolve => server.close(resolve));
      const counts = Object.fromEntries(Object.entries(failures).map(([key, items]) => [key, items.length]));
      console.log(JSON.stringify(counts));
      assert.ok(Object.values(counts).every(count => count === 0), JSON.stringify(failures, null, 2));
    }
  }
  console.log("STUDIO_BROWSER_OK: Model Checker, Simulate, Debug, T15/T16 diagnoses, Action Coverage, PlusCal, lint, ITF and Trace Replay");
}

main().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
