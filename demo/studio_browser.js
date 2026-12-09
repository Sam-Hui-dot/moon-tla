// Playwright CLI run-code entry. The browser must be open on docs/index.html.
async (page) => {
  const errors = [];
  const warnings = [];
  page.on("console", message => {
    if (message.type() === "error") errors.push(message.text());
    if (message.type() === "warning") warnings.push(message.text());
  });
  page.on("pageerror", error => errors.push(error.message));
  await page.reload({ waitUntil: "load" });
  const assertText = async (selector, expected) => {
    const actual = await page.locator(selector).innerText();
    if (!actual.includes(expected)) throw new Error(selector + " expected " + expected + ", got " + actual);
  };

  await page.selectOption("#spec-select", "RaftElection");
  await page.click("#run-btn");
  await assertText("#kpi-verdict", "PASS");
  await page.locator("#output-body svg.moon-tla-trace").waitFor();
  await page.selectOption("#spec-select", "RaftSplitBrainBuggy");
  await assertText("#kpi-verdict", "VIOLATION");
  await page.locator("#output-body svg.moon-tla-trace").waitFor();

  await page.selectOption("#spec-select", "QueensPluscal");
  await page.click("#run-btn");
  await assertText("#kpi-verdict", "PASS");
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
  await page.click("#debug-back");
  await assertText("#debug-state", "Safe · Holds");
  await page.fill("#cfg-editor", "INVARIANT Safe\nALIAS Display");
  await page.click("#run-btn");
  await page.selectOption("#debug-initial", "1");
  await assertText("#debug-state", "counter = 11");
  await page.getByRole("button", { name: /Advance/ }).click();
  await assertText("#debug-state mark", "counter = 12");
  if (errors.length || warnings.length) throw new Error([...errors, ...warnings].join("\n"));
  return "STUDIO_BROWSER_OK: checker, counterexample, PlusCal, step/back/jump, invariant, ALIAS display, SVG download; 0 console errors, 0 console warnings, 0 page errors";
}
