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
    let diagnosis = @moon-tla.diagnose_counterexample(result)
    let root_step = match diagnosis {
      Some(d) => d.root_step
      None => None
    }
    let trace_svg = @moon-tla.render_trace_svg(result, root_step~)
    let graph_svg = @moon-tla.render_state_graph_svg(result)
    let text = @moon-tla.render_result_text(result)
    let markdown = @moon-tla.render_result_markdown(result)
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
      "graph_svg": @json.ToJson::to_json(graph_svg),
      "text": @json.ToJson::to_json(text),
      "markdown": @json.ToJson::to_json(markdown),
    }
    if translation is Some(translated) {
      response["translated_tla"] = @json.ToJson::to_json(translated)
    }
    @json.Json::object(response).stringify()
  } catch {
    err => json_err(err, translated?=translation)
  }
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
  parse_fn : (String) -> String,
  eval_fn : (String) -> String,
  translate_fn : (String) -> String,
  lint_fn : (String, String, Int32) -> String,
  replay_fn : (String, String, String, Int32, Int32, Int32) -> String,
) -> Unit =
  #|(checkFn, parseFn, evalFn, translateFn, lintFn, replayFn) => {
  #|  const check = (tla, cfg, opts = {}, pluscal = 0) => {
  #|    const dl = typeof opts.checkDeadlock === "boolean" ? (opts.checkDeadlock ? 1 : 0) : -1;
  #|    const sym = opts.useSymmetry === false ? 0 : 1;
  #|    return JSON.parse(checkFn(tla, cfg, opts.maxStates || 100000, opts.maxGraphNodes || 80, dl, sym, pluscal, opts.coverage ? 1 : 0));
  #|  };
  #|  const translatePlusCal = (tla) => JSON.parse(translateFn(tla));
  #|  globalThis.MoonTla = {
  #|    checkSpec: (tla, cfg, opts) => check(tla, cfg, opts),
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
    check_spec_json, parse_module_json, eval_expr_json, translate_pluscal_json, lint_spec_json,
    replay_trace_json,
  )
  register_debugger(start_debugger)
}
