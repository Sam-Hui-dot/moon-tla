///|
fn json_err(err : Error, translated? : String) -> String {
  let response : Map[String, Json] = {
    "ok": @json.ToJson::to_json(false),
    "error": @json.ToJson::to_json(@moon-tla.error_message(err)),
  }
  if translated is Some(source) {
    response["translated_tla"] = @json.ToJson::to_json(source)
  }
  @json.Json::object(response).stringify()
}

///|
/// Translate a PlusCal module in the browser and return the complete TLA+ source.
pub fn translate_pluscal_json(tla_src : String) -> String {
  try {
    let translated = @moon-tla.translate_pluscal(tla_src)
    @json.Json::object({
      "ok": @json.ToJson::to_json(true),
      "translated_tla": @json.ToJson::to_json(translated),
    }).stringify()
  } catch {
    err => json_err(err)
  }
}

///|
/// Parse and model-check a `.tla` + `.cfg` pair in the browser, returning JSON
/// with full verdict, metrics, counterexample trace, native SVGs, and reports.
pub fn check_spec_json(
  tla_src : String,
  cfg_src : String,
  max_states : Int32,
  max_graph_nodes : Int32,
  deadlock_mode : Int32,
  symmetry_mode : Int32,
  pluscal_mode : Int32,
  coverage_mode : Int32,
) -> String {
  let mut translation = None
  try {
    let dl_ov : Bool? = if deadlock_mode < 0 {
      None
    } else {
      Some(deadlock_mode != 0)
    }
    let opts = @moon-tla.check_options(
      max_states~,
      max_graph_nodes~,
      check_deadlock=dl_ov,
      use_symmetry=symmetry_mode != 0,
      coverage=coverage_mode != 0,
    )
    let result = if pluscal_mode != 0 {
      let (translated, origins) = @moon-tla.translate_pluscal_mapped(tla_src)
      translation = Some(translated)
      @moon-tla.check_translated_pluscal(
        translated,
        origins,
        cfg_src,
        options=opts,
      )
    } else {
      @moon-tla.check_spec_sources(tla_src, cfg_src, options=opts)
    }
    result_json(result, translation, tla_src)
  } catch {
    err => json_err(err, translated?=translation)
  }
}

///|
/// Sample bounded safety traces. The retained trace is the first failure or
/// the last sample, while counters and coverage span all traces run.
pub fn simulate_spec_json(
  tla_src : String,
  cfg_src : String,
  pluscal_mode : Int32,
  traces : Int32,
  max_depth : Int32,
  seed : Int32,
  coverage_mode : Int32,
  deadlock_mode : Int32,
) -> String {
  let mut translation = None
  try {
    let options = @moon-tla.simulation_options(
      traces~,
      max_depth~,
      seed~,
      coverage=coverage_mode != 0,
      check_deadlock=if deadlock_mode < 0 {
        None
      } else {
        Some(deadlock_mode != 0)
      },
    )
    let sample = if pluscal_mode != 0 {
      let (translated, origins) = @moon-tla.translate_pluscal_mapped(tla_src)
      translation = Some(translated)
      @moon-tla.simulate_translated_pluscal(
        translated,
        origins,
        cfg_src,
        options~,
      )
    } else {
      @moon-tla.simulate_from_sources(tla_src, cfg_src, options~)
    }
    result_json(
      sample.result,
      translation,
      tla_src,
      simulation=(sample, options),
    )
  } catch {
    err => json_err(err, translated?=translation)
  }
}

///|
fn result_json(
  result : @moon-tla.CheckResult,
  translation : String?,
  source : String,
  simulation? : (@moon-tla.SimulationResult, @moon-tla.SimulationOptions),
) -> String {
  let sampled = simulation is Some(_)
  let diagnosis = @moon-tla.diagnose_counterexample(result)
  let root_step = match diagnosis {
    Some(d) => d.root_step
    None => None
  }
  let trace_svg = @moon-tla.render_trace_svg(result, root_step~, sampled~)

  let response : Map[String, Json] = {
    "ok": @json.ToJson::to_json(true),
    "result": @json.ToJson::to_json(result),
    "diagnosis": match diagnosis {
      Some(d) => @json.ToJson::to_json(d)
      None => Json::null()
    },
    "trace_itf": if result.trace.is_empty() {
      Json::null()
    } else {
      @json.ToJson::to_json(@moon-tla.export_trace_itf_json(result))
    },
    "trace_svg": @json.ToJson::to_json(trace_svg),
  }
  if translation is None && result.coverage is Some(coverage) {
    response["operator_lines"] = @json.ToJson::to_json(
      coverage.operator_lines(source),
    )
  }
  let mut prefix = ""
  if simulation is Some((sample, options)) {
    let depth = result.diameter - 1
    prefix = "Safety simulation · seed \{sample.seed} · \{sample.traces_run}/\{options.traces} traces · depth limit \{options.max_depth}\n\n"
    if response["result"] is Object(fields) {
      fields["seed"] = @json.ToJson::to_json(sample.seed)
      fields["traces_run"] = @json.ToJson::to_json(sample.traces_run)
      fields["traces"] = @json.ToJson::to_json(options.traces)
      fields["max_depth"] = @json.ToJson::to_json(options.max_depth)
      fields["sampled_states"] = @json.ToJson::to_json(result.states_generated)
      fields["longest_depth"] = @json.ToJson::to_json(depth)
    }
  } else {
    response["graph_svg"] = @json.ToJson::to_json(
      @moon-tla.render_state_graph_svg(result),
    )
  }
  response["text"] = @json.ToJson::to_json(
    prefix + @moon-tla.render_result_text(result, sampled~),
  )
  response["markdown"] = @json.ToJson::to_json(
    prefix + @moon-tla.render_result_markdown(result, sampled~),
  )
  if translation is Some(translated) {
    response["translated_tla"] = @json.ToJson::to_json(translated)
  }
  @json.Json::object(response).stringify()
}

///|
/// Parse a `.tla` module and return its declared constants, variables, and operators.
pub fn parse_module_json(tla_src : String) -> String {
  try {
    let m = @moon-tla.parse_module(tla_src)
    let ops : Array[String] = []
    for d in m.defs {
      ops.push(d.name)
    }
    @json.Json::object({
      "ok": @json.ToJson::to_json(true),
      "module": @json.ToJson::to_json(m.name),
      "extends": @json.ToJson::to_json(m.extends),
      "constants": @json.ToJson::to_json(m.constants),
      "variables": @json.ToJson::to_json(m.variables),
      "operators": @json.ToJson::to_json(ops),
    }).stringify()
  } catch {
    err => json_err(err)
  }
}

///|
/// Evaluate a standalone TLA+ expression string in the browser.
pub fn eval_expr_json(expr_src : String) -> String {
  try {
    let e = @moon-tla.parse_expr_str(expr_src)
    let v = @moon-tla.eval_expr_standalone(e)
    @json.Json::object({
      "ok": @json.ToJson::to_json(true),
      "value": @json.ToJson::to_json(@moon-tla.format_val(v)),
    }).stringify()
  } catch {
    err => json_err(err)
  }
}

///|
pub fn lint_spec_json(
  tla_src : String,
  cfg_src : String,
  pluscal : Int32,
) -> String {
  @json.ToJson::to_json(
    @moon-tla.lint_spec_sources(tla_src, cfg_src~, pluscal=pluscal != 0),
  ).stringify()
}

///|
pub fn replay_trace_json(
  tla : String,
  cfg : String,
  trace : String,
  pluscal : Int32,
  stutter : Int32,
  limit : Int32,
) -> String {
  try {
    let report = @moon-tla.validate_trace_sources(
      tla,
      trace,
      cfg_source=cfg,
      pluscal=pluscal != 0,
      allow_stutter=stutter != 0,
      max_candidates=limit,
    )
    Json::object({
      "ok": @json.ToJson::to_json(true),
      "result": @json.ToJson::to_json(report),
      "svg": @json.ToJson::to_json(
        @moon-tla.render_trace_validation_svg(report),
      ),
    }).stringify()
  } catch {
    err => json_err(err)
  }
}

///|
extern "js" fn register_browser_api(
  check_fn : (String, String, Int32, Int32, Int32, Int32, Int32, Int32) -> String,
  simulate_fn : (String, String, Int32, Int32, Int32, Int32, Int32, Int32) -> String,
  parse_fn : (String) -> String,
  eval_fn : (String) -> String,
  translate_fn : (String) -> String,
  lint_fn : (String, String, Int32) -> String,
  replay_fn : (String, String, String, Int32, Int32, Int32) -> String,
) -> Unit =
  #|(checkFn, simulateFn, parseFn, evalFn, translateFn, lintFn, replayFn) => {
  #|  const check = (tla, cfg, opts = {}, pluscal = 0) => {
  #|    const dl = typeof opts.checkDeadlock === "boolean" ? (opts.checkDeadlock ? 1 : 0) : -1;
  #|    const sym = opts.useSymmetry === false ? 0 : 1;
  #|    return JSON.parse(checkFn(tla, cfg, opts.maxStates || 100000, opts.maxGraphNodes || 80, dl, sym, pluscal, opts.coverage ? 1 : 0));
  #|  };
  #|  const translatePlusCal = (tla) => JSON.parse(translateFn(tla));
  #|  globalThis.MoonTla = {
  #|    checkSpec: (tla, cfg, opts) => check(tla, cfg, opts),
  #|    simulateSpec: (tla, cfg = "", opts = {}) => {
  #|      const traces = opts.traces ?? 1;
  #|      const depth = opts.maxDepth ?? opts.max_depth ?? 20;
  #|      const seed = opts.seed ?? 1;
  #|      const deadlock = opts.checkDeadlock ?? opts.check_deadlock;
  #|      if (![traces, depth, seed].every(n => Number.isInteger(n) && n === (n | 0))) {
  #|        return {ok: false, error: "Traces, depth and seed must be signed 32-bit integers."};
  #|      }
  #|      return JSON.parse(simulateFn(tla, cfg, opts.pluscal ? 1 : 0, traces, depth, seed,
  #|        opts.coverage ? 1 : 0, typeof deadlock === "boolean" ? Number(deadlock) : -1));
  #|    },
  #|    translatePlusCal,
  #|    checkPlusCal: (tla, cfg, opts) => check(tla, cfg, opts, 1),
  #|    lintSpec: (tla, cfg = "", opts = {}) => JSON.parse(lintFn(tla, cfg, opts.pluscal ? 1 : 0)),
  #|    replayTrace: (tla, cfg, trace, opts = {}) => JSON.parse(replayFn(tla, cfg, trace, opts.pluscal ? 1 : 0, opts.allowStutter ? 1 : 0, opts.maxCandidates || 100000)),
  #|    parseModule: (tla) => JSON.parse(parseFn(tla)),
  #|    evalExpr: (expr) => JSON.parse(evalFn(expr)),
  #|  };
  #|}

///|
fn main {
  register_browser_api(
    check_spec_json, simulate_spec_json, parse_module_json, eval_expr_json, translate_pluscal_json,
    lint_spec_json, replay_trace_json,
  )
  register_debugger(start_debugger)
}
