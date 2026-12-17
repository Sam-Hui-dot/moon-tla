// Exercise the actual inline Studio handlers with a minimal Node DOM stub.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");
require("../docs/moon-tla.js");
require("../docs/samples.js");

const sample = globalThis.MOON_TLA_SAMPLES.find(s => s.id === "QueensPluscalCounterexample");
assert.ok(sample);
const nodes = new Map();
function element(id) {
  if (!nodes.has(id)) {
    nodes.set(id, {
      get valueAsNumber() { return this.value === "" ? NaN : Number(this.value); },
      value: "", style: {}, firstElementChild: {}, classList: { add() {}, remove() {} },
      clientHeight: 360, focus() { this.focused = true; },
      setSelectionRange(start, end) { this.selection = this.value.slice(start, end); },
      replaceChildren() {}, append() {}, scrollIntoView() {}, appendChild() {}, addEventListener(event, handler) { this[event] = handler; },
    });
  }
  return nodes.get(id);
}
const coverageTab = element("coverage");
coverageTab.getAttribute = () => "coverage";
const diffTab = element("diff");
diffTab.getAttribute = () => "diff";
const tab = element("translation");
tab.getAttribute = () => "translation";
const document = {
  getElementById: element, createElement: () => ({}), addEventListener() {},
  querySelectorAll: selector => selector === ".tab-btn" ? [tab, diffTab, coverageTab] : [],
};
const html = fs.readFileSync(require.resolve("../docs/index.html"), "utf8");
for (const [, id] of html.matchAll(/document\.getElementById\("([^"]+)"\)/g)) {
  assert.ok(html.includes('id="' + id + '"'), "missing Studio control " + id);
}
const script = html.match(/<script>([\s\S]*?)<\/script>/)[1];
vm.runInNewContext(script, {
  document, performance, getComputedStyle: () => ({lineHeight:"18.75px"}),
  createStudioDebugger: () => () => {},
  MoonTla: globalThis.MoonTla, MOON_TLA_SAMPLES: [sample, ...MOON_TLA_SAMPLES.filter(s => s !== sample)],
});
function assertDisabled(expected) {
  for (const id of ["dl-itf-btn", "replay-use-trace", "replay-now"]) {
    assert.equal(element(id).disabled, expected, id);
  }
}
const select = element("spec-select");
const pair = element("pair-toggle-btn");
const output = element("output-body");
function choose(id) {
  select.value = id;
  select.change();
}
const failures = {
  QueensPluscalCounterexample: "VIOLATION", RaftSplitBrainBuggy: "VIOLATION",
  TwoPhaseBuggy: "VIOLATION", TwoPhaseBuggyLarge: "VIOLATION",
  MutexBuggy: "VIOLATION", SharedGateBuggy: "VIOLATION", BankTransferBuggy: "VIOLATION",
  LockOrderBuggy: "DEADLOCK", DiningPhilosophers: "DEADLOCK", DieHard: "VIOLATION",
  StarvationBuggy: "LIVENESS", ComplexLtlBuggy: "LIVENESS",
};
for (const preset of MOON_TLA_SAMPLES) {
  choose(preset.id);
  assert.equal(element("kpi-verdict").textContent, failures[preset.id] || "PASS", preset.id);
}
console.log("STUDIO_PRESETS_OK", MOON_TLA_SAMPLES.length);

function verifyEdges(response) {
  const {diagnosis: d, result: {trace}, trace_svg: svg} = response;
  assert.ok(d.events.length);
  for (const event of d.events) {
    const st = trace[event.step - 1];
    assert.equal(event.from_step, trace[event.step - 2].step);
    assert.equal(event.action, st.action);
    assert.deepEqual(event.diffs, st.diffs);
    const group = svg.split(`<g data-trace-step="${event.step}">`)[1].split("</g>")[0];
    assert.equal(group.includes("[ROOT CAUSE]"), event.step === d.root_step);
  }
}
for (const [id, kind, verdict] of [
  ["RaftElection", "raft_double_vote", "VIOLATION"],
  ["TwoPhase", "two_phase_early_commit", "VIOLATION"],
  ["MutexPeterson", "mutex_stale_check", "VIOLATION"],
  ["SharedGate", "mutex_stale_check", "VIOLATION"],
  ["PetersonLiveness", "starvation_lasso", "LIVENESS"],
]) {
  choose(id);
  assert.equal(element("kpi-verdict").textContent, "PASS");
  assert.match(pair.textContent, /^Inject Bug/);
  pair.onclick();
  assert.equal(element("kpi-verdict").textContent, verdict);
  const buggy = MOON_TLA_SAMPLES.find(s => s.id === select.value);
  const response = MoonTla.checkSpec(buggy.tla, buggy.cfg);
  verifyEdges(response);
  const d = response.diagnosis;
  assert.equal(d.kind, kind);
  assert.ok(output.innerHTML.includes(d.summary));
  assert.ok(output.innerHTML.includes(d.guard_condition.replaceAll(">", "&gt;")));
  const root = d.events.find(e => e.step === d.root_step);
  assert.ok(output.innerHTML.includes(root.action + " · Δ " + root.diffs.map(x => x.name).join(", ")));
  let jumped;
  output.querySelector = selector => ({scrollIntoView() { jumped = selector; }});
  output.click({target: {closest: () => ({dataset: {jump: String(root.step)}})}});
  assert.equal(jumped, `[data-trace-step="${root.step}"]`);
  diffTab.click();
  assert.ok(output.innerHTML.includes(`data-trace-step="${root.step}" class="root"`));
  if (d.two_phase) {
    assert.deepEqual(d.two_phase, {prepared:["r1"], missing:["r2","r3"], committed:"r1", aborted:"r2"});
    assert.equal(root.action, "TMCommit");
  }
  if (d.mutex) {
    const gate = id === "SharedGate";
    const enter = gate ? "Acquire" : "RaiseAndEnter";
    const entrant = gate ? "alpha" : "1";
    assert.deepEqual(d.mutex, {occupant:gate ? "beta" : "0", entrant, check_step:3});
    assert.deepEqual(d.events.map(e => e.step), [3,4,5]);
    assert.equal(d.root_step, 5);
    assert.equal(root.action, enter + "(" + entrant + ")");
    assert.equal(element("chk-coverage").checked, true);
    coverageTab.click();
    const editor = element("tla-editor");
    const line = editor.value.split("\n").findIndex(s => s.startsWith(enter + "(i) ==")) + 1;
    assert.ok(line > 0 && output.innerHTML.includes('data-line="' + line + '">' + enter));
    output.click({target: {closest: () => ({dataset: {line:String(line)}})}});
    assert.ok(editor.focused);
    assert.equal(editor.selection, enter + "(i) ==");
    assert.ok(editor.scrollTop > 0);
    element("replay-now").click();
    assert.match(element("replay-status").textContent, /FAIL at step 4 .*MutualExclusion/);
    const path = MoonTla.replayTrace(buggy.tla, buggy.cfg.replace("MutualExclusion", ""), response.trace_itf);
    assert.equal(path.result.valid, true);
    editor.value += "\n";
    output.click({target: {closest: () => ({dataset: {line:String(line)}})}});
    assert.match(output.textContent, /Source changed/);
  }
  if (d.starvation) {
    assert.deepEqual(d.starvation, {waiting:"1", entering:"0",
      loop_start:response.result.lasso_loop_start, loop_end:response.result.trace.length});
    assert.equal(root.action, "ProcStep(0)");
  }
  assert.match(pair.textContent, /^Switch to Safe/);
  pair.onclick();
  assert.equal(select.value, id);
  assert.equal(element("kpi-verdict").textContent, "PASS");
  assert.doesNotMatch(output.innerHTML, /diagnosis|ROOT CAUSE/);
}
choose("LockOrder");
assert.match(pair.textContent, /^Inject Bug/);
pair.onclick();
assert.equal(select.value, "LockOrderBuggy");
assert.equal(element("kpi-verdict").textContent, "DEADLOCK");
const locks = MOON_TLA_SAMPLES.find(s => s.id === select.value);
const dead = MoonTla.checkSpec(locks.tla, locks.cfg, {coverage:true});
verifyEdges(dead);
assert.equal(dead.diagnosis.kind, "deadlock_guard");
assert.equal(dead.diagnosis.root_step, 3);
const blocked = dead.diagnosis.deadlock.blocked_actions;
assert.equal(blocked.length, 6);
assert.deepEqual(blocked.filter(a => a.action === "TakeSecond").map(a =>
  [a.instance, a.guard_condition, a.observed]), [
    ["TakeSecond(1)", "owner[2] = 0", "owner[2] = 2"],
    ["TakeSecond(2)", "owner[1] = 0", "owner[1] = 1"],
  ]);
for (const item of blocked) {
  assert.ok(output.innerHTML.includes(item.instance));
  assert.ok(dead.trace_svg.includes(item.instance));
  assert.ok(dead.markdown.includes(item.guard_condition));
}
assert.match(output.innerHTML, /owner\[2\] = 2/);
assert.equal(element("chk-coverage").checked, true);
coverageTab.click();
const targetLine = dead.operator_lines.TakeSecond;
assert.ok(output.innerHTML.includes('data-line="' + targetLine + '">TakeSecond'));
output.click({target: {closest: () => ({dataset: {line:String(targetLine)}})}});
assert.equal(element("tla-editor").selection, "TakeSecond(p) ==");
element("replay-now").click();
assert.match(element("replay-status").textContent, /PASS . valid trace/);
const safeLocks = MOON_TLA_SAMPLES.find(s => s.id === "LockOrder");
assert.equal(MoonTla.replayTrace(safeLocks.tla, safeLocks.cfg, dead.trace_itf).result.valid, false);
pair.onclick();
assert.equal(select.value, "LockOrder");
assert.equal(element("kpi-verdict").textContent, "PASS");
console.log("STUDIO_DEADLOCK_OK");

const raft = MOON_TLA_SAMPLES.find(s => s.id === "RaftSplitBrainBuggy");
const renamed = MoonTla.checkSpec(raft.tla, raft.cfg.replace("{n1, n2, n3}", "{alpha, beta, gamma}"));
verifyEdges(renamed);
const vote = renamed.diagnosis.raft;
assert.equal(vote.term, "1");
assert.deepEqual(new Set(vote.leaders), new Set([vote.first_candidate, vote.second_candidate]));
assert.equal(vote.leaders.length, 2);
for (const name of [...vote.leaders, vote.voter]) assert.ok(["alpha","beta","gamma"].includes(name));
const firstGrant = renamed.result.trace.find(s => s.action.startsWith("GrantVote("));
assert.equal(firstGrant.step, renamed.diagnosis.root_step);
assert.equal(firstGrant.action, `GrantVote(${vote.voter}, ${vote.second_candidate})`);
assert.equal(vote.voter, vote.first_candidate);
console.log("STUDIO_DIAGNOSIS_OK");

choose(sample.id);
assert.match(output.innerHTML, /Invariant NoSolutions is violated/);
assert.match(output.innerHTML, /moon-tla-trace/);
assert.doesNotMatch(output.innerHTML, /ROOT CAUSE|data-jump|class="repair"/);
assertDisabled(false);
tab.click();
const translation = element("output-body").firstElementChild.textContent;
assert.match(translation, /BEGIN TRANSLATION/);
element("output-body").firstElementChild.textContent = "";
element("cfg-editor").value = "SPECIFICATION";
element("run-btn").click();
assert.equal(element("kpi-verdict").textContent, "ERROR");
assert.equal(element("output-body").firstElementChild.textContent, translation);
assertDisabled(true);
element("cfg-editor").value = sample.cfg;
element("run-btn").click();
assertDisabled(false);
element("cfg-editor").value = globalThis.MOON_TLA_SAMPLES.find(s => s.id === "QueensPluscal").cfg;
element("run-btn").click();
assert.equal(element("kpi-verdict").textContent, "PASS");
assertDisabled(true);
console.log("STUDIO_TRACE_CONTROLS_OK");

choose("TwoPhaseBuggyLarge");
const mode = element("studio-mode");
assert.equal(mode.value, "simulate");
assert.equal(element("graph-tab").hidden, true);
assert.equal(element("sim-options").hidden, false);
assert.equal(element("chk-coverage").checked, true);
assert.equal(element("kpi-verdict").textContent, "VIOLATION");
assert.equal(element("kpi-states").textContent, "18 / 18");
assert.equal(element("kpi-diameter").textContent, "17");
assert.match(element("sim-note").textContent, /Seed 42 · 1\/50 traces · depth limit 64/);
assert.match(output.innerHTML, /TMCommit/);
assert.match(output.innerHTML, /ROOT CAUSE/);
assertDisabled(false);
coverageTab.click();
assert.match(output.innerHTML, /Partial exploration/);
assert.match(output.innerHTML, /TMCommit/);
element("replay-now").click();
assert.equal(element("replay-panel").open, true);
assert.equal(JSON.parse(element("replay-source").value).states.length, 18);
assert.match(element("replay-status").textContent, /FAIL at step 17 .*TCConsistent/);
assert.match(element("replay-svg").innerHTML, /<svg/);
element("sim-depth").value = "0";
element("sim-traces").value = "2";
element("sim-seed").value = "-1";
element("run-btn").click();
assert.equal(element("kpi-verdict").textContent, "SAMPLED");
assert.equal(element("kpi-states").textContent, "2 / 1");
assert.equal(element("replay-status").textContent, "");
assert.equal(element("replay-svg-download").disabled, true);
assert.equal(element("kpi-diameter").textContent, "0");
assert.match(element("sim-note").textContent, /Seed -1 · 2\/2 traces/);
element("replay-now").click();
assert.match(element("replay-status").textContent, /PASS/);
element("sim-depth").value = "";
element("run-btn").click();
assert.equal(element("kpi-verdict").textContent, "ERROR");
assertDisabled(true);
mode.value = "check";
mode.change();
assert.equal(element("graph-tab").hidden, false);
assert.equal(element("sim-options").hidden, true);
assert.match(output.textContent, /Large model/);
choose(sample.id);
element("sim-depth").value = "3";
mode.value = "simulate";
mode.change();
assert.equal(element("kpi-verdict").textContent, "SAMPLED");
tab.click();
assert.match(output.firstElementChild.textContent, /BEGIN TRANSLATION/);
coverageTab.click();
assert.match(output.innerHTML, /PlusCal source/);
console.log("STUDIO_SIMULATE_REPLAY_OK");
