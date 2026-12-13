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
      value: "", style: {}, firstElementChild: {}, classList: { add() {}, remove() {} },
      appendChild() {}, addEventListener(event, handler) { this[event] = handler; },
    });
  }
  return nodes.get(id);
}
const diffTab = element("diff");
diffTab.getAttribute = () => "diff";
const tab = element("translation");
tab.getAttribute = () => "translation";
const document = {
  getElementById: element, createElement: () => ({}), addEventListener() {},
  querySelectorAll: selector => selector === ".tab-btn" ? [tab, diffTab] : [],
};
const html = fs.readFileSync(require.resolve("../docs/index.html"), "utf8");
const script = html.match(/<script>([\s\S]*?)<\/script>/)[1];
vm.runInNewContext(script, {
  document, performance, createStudioDebugger: () => () => {},
  MoonTla: globalThis.MoonTla, MOON_TLA_SAMPLES: [sample, ...MOON_TLA_SAMPLES.filter(s => !s.pluscal)],
});
function assertDisabled(expected) {
  for (const id of ["dl-itf-btn", "replay-use-trace"]) {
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
