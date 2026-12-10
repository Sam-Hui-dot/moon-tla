globalThis.createStudioDebugger = function (container, downloadSvg, downloadItf) {
  const initial = container.querySelector("#debug-initial");
  const position = container.querySelector("#debug-position");
  const back = container.querySelector("#debug-back");
  const exportButton = container.querySelector("#debug-export");
  const exportItf = container.querySelector("#debug-itf");
  const state = container.querySelector("#debug-state");
  const choices = container.querySelector("#debug-choices");
  const status = container.querySelector("#debug-status");
  const preview = container.querySelector("#debug-svg");
  let session;

  function append(parent, tag, text) {
    const element = document.createElement(tag);
    element.textContent = text;
    parent.append(element);
    return element;
  }

  function run(command, index) {
    preview.replaceChildren();
    const result = session(command, index);
    state.replaceChildren();
    choices.replaceChildren();
    if (!result.ok) {
      status.textContent = result.error;
      exportButton.disabled = exportItf.disabled = true;
      return;
    }
    const current = result.history[result.position];
    const changed = new Map(current.diffs.map((diff) => [diff.name, diff]));
    back.disabled = result.position === 0;
    position.disabled = exportButton.disabled = exportItf.disabled = false;
    position.replaceChildren(...result.history.map((step, i) =>
      new Option(step.step + ". " + step.action, i)));
    position.value = result.position;
    status.textContent = result.choices.length
      ? result.choices.length + " enabled action choices"
      : "No enabled actions";
    for (const { name, value } of current.bindings) {
      const row = append(state, "div", "");
      const diff = changed.get(name);
      const valueNode = append(row, diff ? "mark" : "span", name + " = " + value);
      if (diff) valueNode.title = diff.before + " → " + diff.after;
    }
    for (const { name, holds } of result.invariants) {
      append(state, "p", name + " · " + (holds ? "Holds" : "Violated")).className =
        holds ? "k-ok" : "k-err";
    }
    for (const [i, choice] of result.choices.entries()) {
      const button = append(append(choices, "li", ""), "button", choice.action);
      append(button, "small", choice.diffs.map(({ name, before, after }) =>
        name + ": " + before + " → " + after).join(" · "));
      button.addEventListener("click", () => run("next", i));
    }
  }

  initial.addEventListener("change", () => {
    if (initial.value !== "") run("initial", Number(initial.value));
  });
  back.addEventListener("click", () => run("back"));
  position.addEventListener("change", () => run("jump", Number(position.value)));
  exportButton.addEventListener("click", () => {
    const result = session("svg");
    if (result.ok) {
      preview.innerHTML = result.svg;
      downloadSvg(result.svg, "simulation");
    } else {
      status.textContent = result.error;
    }
  });

  exportItf.addEventListener("click", () => {
    const result = session("itf");
    if (result.ok) downloadItf(result.itf, "simulation");
    else status.textContent = result.error;
  });

  return (source, config, options) => {
    session = globalThis.MoonTla.startDebugger(source, config, options);
    const result = session("initials");
    initial.replaceChildren(new Option("Choose an initial state", ""));
    initial.disabled = !result.ok || !result.initials.length;
    state.replaceChildren();
    choices.replaceChildren();
    preview.replaceChildren();
    position.replaceChildren();
    position.disabled = back.disabled = exportButton.disabled = exportItf.disabled = true;
    status.textContent = result.ok ? result.initials.length + " initial states" : result.error;
    if (result.ok) {
      for (const [i, values] of result.initials.entries()) {
        const detail = values.map(({ name, value }) => name + " = " + value).join(", ");
        initial.add(new Option((i + 1) + ". " + detail.slice(0, 180), i));
      }
    }
  };
};
