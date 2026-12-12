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
const tab = element("translation");
tab.getAttribute = () => "translation";
const document = {
  getElementById: element, createElement: () => ({}), addEventListener() {},
  querySelectorAll: selector => selector === ".tab-btn" ? [tab] : [],
};
const html = fs.readFileSync(require.resolve("../docs/index.html"), "utf8");
const script = html.match(/<script>([\s\S]*?)<\/script>/)[1];
vm.runInNewContext(script, {
  document, performance, createStudioDebugger: () => () => {},
  MoonTla: globalThis.MoonTla, MOON_TLA_SAMPLES: [sample],
});
function assertDisabled(expected) {
  for (const id of ["dl-itf-btn", "replay-use-trace"]) {
    assert.equal(element(id).disabled, expected, id);
  }
}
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
