// Playwright CLI run-code entry. The browser must be open on docs/index.html.
async (page) => {
  const errors = [];
  const warnings = [];
  const pageErrors = [];
  page.on("console", message => {
    if (message.type() === "error") errors.push(message.text());
    if (message.type() === "warning") warnings.push(message.text());
  });
  page.on("pageerror", error => pageErrors.push(error.message));
  await page.reload({ waitUntil: "load" });
  const assertText = async (selector, expected) => {
    const actual = await page.locator(selector).innerText();
    if (!actual.includes(expected)) {
      const detail = await page.locator(".err-box").allTextContents();
      throw new Error(selector + " expected " + expected + ", got " + actual + " " + detail.join(" "));
    }
  };

  await page.selectOption("#spec-select", "RaftElection");
  await page.click("#run-btn");
  await assertText("#kpi-verdict", "PASS");
  await page.locator("#output-body svg.moon-tla-trace").waitFor();
  await page.selectOption("#spec-select", "RaftSplitBrainBuggy");
  await assertText("#kpi-verdict", "VIOLATION");
  await page.locator("#output-body svg.moon-tla-trace").waitFor();

  const checkerItf = page.waitForEvent("download");
  await page.click("#dl-itf-btn");
  if (!(await checkerItf).suggestedFilename().endsWith("-trace.itf.json")) {
    throw new Error("Checker ITF download missing");
  }
  await page.getByText("Trace Replay", { exact: true }).click();
  await page.click("#replay-use-trace");
  const counterexample = JSON.parse(await page.inputValue("#replay-source"));
  if (!counterexample["#meta"] || counterexample.states.length < 2 ||
      !counterexample.vars.length) {
    throw new Error("Missing ITF metadata, variables or states");
  }
  await page.click("#replay-run");
  await assertText("#replay-status", "FAIL at step " + (counterexample.states.length - 1));
  await assertText("#replay-status", "INVARIANT ElectionSafety");
  await page.locator("#replay-steps li.k-err").waitFor();
  await page.locator("#replay-svg svg.moon-tla-replay").waitFor();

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
  const download = page.waitForEvent("download");
  await page.click("#debug-export");
  await page.locator("#debug-svg svg.moon-tla-trace").waitFor();
  if (!(await download).suggestedFilename().endsWith("-simulation.svg")) {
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
  if (errors.length || warnings.length || pageErrors.length) {
    throw new Error([...errors, ...warnings, ...pageErrors].join("\n"));
  }
  return "STUDIO_BROWSER_OK: checker, counterexample, PlusCal, step/back/jump, invariant, ALIAS display, ITF downloads, replay paste/upload and SVG, action coverage, PlusCal source ranges, lint; 0 console errors, 0 console warnings, 0 page errors";
}
