///|
let usage : String =
  #|moon-tla check <SPEC.tla> [--pluscal] [--cfg <FILE.cfg>] [--init INIT] [--next NEXT] [--inv INV]... [--prop PROP]... [--no-deadlock] [--coverage] [--max-states N] [--max-graph-nodes N] [--format text|json|md|trace-svg|graph-svg|itf] [--out FILE] [--exit-zero]
  #|moon-tla replay <SPEC.tla> --trace <TRACE.itf.json> [--cfg FILE] [--pluscal] [--allow-stutter] [--format text|json|svg] [--out FILE]
  #|moon-tla lint <SPEC.tla> [--cfg FILE] [--pluscal] [--format text|json] [--out FILE] [--exit-zero]
  #|moon-tla translate <SPEC.tla> [--out FILE]
  #|moon-tla parse <SPEC.tla> [--format text|json]
  #|moon-tla step <SPEC.tla> [--pluscal] [--cfg FILE] [--initial N] [--choose N]... [--format text|json|svg|itf] [--out FILE]
  #|moon-tla simulate <SPEC.tla> [--pluscal] [--cfg FILE] [--traces N] [--depth K|--steps K] [--seed N] [--no-deadlock] [--coverage] [--itf-out FILE] [--exit-zero] [--format text|json|svg|itf] [--out FILE]
  #|moon-tla eval <EXPR>

///|
fn parse_int_arg(flag : String, raw : String) -> Int32 raise @moon-tla.TlaError {
  @string.parse_int(raw) catch {
    _ =>
      raise @moon-tla.TlaError::InvalidInput(
        "invalid integer for \{flag}: \{raw}",
      )
  }
}

///|
fn next_flag_value(
  args : Array[String],
  index : Int32,
  flag : String,
) -> String raise @moon-tla.TlaError {
  guard args.get(index + 1) is Some(value) &&
    !value.has_prefix("--") &&
    value != "-o" else {
    raise @moon-tla.TlaError::InvalidInput("\{flag} requires a value")
  }
  value
}

///|
fn parent_dir_prefix(path : String) -> String {
  let chars = path.to_array()
  let mut last_sep = -1
  for i, ch in chars {
    if ch == '/' || ch == '\\' {
      last_sep = i
    }
  }
  if last_sep < 0 {
    ""
  } else {
    let sb = StringBuilder()
    for i = 0; i <= last_sep; i = i + 1 {
      sb.write_char(chars[i])
    }
    sb.to_string()
  }
}

///|
async fn load_tla_with_modules(
  tla_path : String,
  pluscal~ : Bool = false,
) -> @moon-tla.TlaModule {
  load_mapped_module(tla_path, pluscal).0
}

///|
async fn load_mapped_module(
  tla_path : String,
  pluscal : Bool,
) -> (@moon-tla.TlaModule, @moon-tla.PlusCalSourceMap?) {
  let source = read_text(tla_path)
  let (tla_src, origins) = if pluscal {
    let (translated, map) = @moon-tla.translate_pluscal_mapped(source)
    (translated, Some(map))
  } else {
    (source, None)
  }
  let mods = @moon-tla.parse_modules(tla_src)
  let (lib_mods, _) = load_module_dependencies(mods, tla_path)
  (@moon-tla.expand_instances(mods[0], lib_mods), origins)
}

///|
async fn load_module_dependencies(
  mods : Array[@moon-tla.TlaModule],
  tla_path : String,
) -> (Map[String, @moon-tla.TlaModule], Array[String]) {
  let sources = []
  let lib_mods : Map[String, @moon-tla.TlaModule] = Map([])
  let pending : Array[String] = []
  fn add_module(m : @moon-tla.TlaModule) -> Unit {
    lib_mods[m.name] = m
    for name in m.extends {
      if !@moon-tla.is_standard_module(name) ||
        @moon-tla.is_extension_module(name) {
        pending.push(name)
      }
    }
    for inst in m.instances {
      if !@moon-tla.is_standard_module(inst.module_name) ||
        @moon-tla.is_extension_module(inst.module_name) {
        pending.push(inst.module_name)
      }
    }
  }
  for m in mods {
    add_module(m)
  }
  let dir = parent_dir_prefix(tla_path)
  let mut idx = 0
  while idx < pending.length() {
    let mname = pending[idx]
    idx += 1
    if lib_mods.contains(mname) {
      continue
    }
    let dep_path = "\{dir}\{mname}.tla"
    if @moon-tla.is_extension_module(mname) && !file_exists(dep_path) {
      continue
    }
    let dep_src = read_text(dep_path) catch {
      err =>
        raise @moon-tla.TlaError::CheckError(
          "cannot load module '\{mname}' from '\{dep_path}': \{@moon-tla.error_message(err)}",
        )
    }
    sources.push(dep_src)
    for dm in @moon-tla.parse_modules(dep_src) {
      add_module(dm)
    }
    if !lib_mods.contains(mname) {
      raise @moon-tla.TlaError::CheckError(
        "'\{dep_path}' does not declare module '\{mname}'",
      )
    }
  }
  (lib_mods, sources)
}

///|
async fn emit_text(content : String, out_path : String?) -> Unit {
  match out_path {
    Some(p) => write_text(p, content)
    None => println(content)
  }
}

///|
async fn cmd_check(args : Array[String]) -> Int32 {
  guard args.length() >= 2 else {
    raise @moon-tla.TlaError::InvalidInput(usage)
  }
  let tla_path = args[1]
  let mut cfg_path : String? = None
  let mut init_ov : String? = None
  let mut next_ov : String? = None
  let extra_invs : Array[String] = []
  let extra_props : Array[String] = []
  let mut no_deadlock = false
  let mut max_states = 200000
  let mut max_graph_nodes = 80
  let mut format = "text"
  let mut out_path : String? = None
  let mut exit_zero = false
  let mut pluscal = false
  let mut coverage = false

  let mut i = 2
  while i < args.length() {
    match args[i] {
      "--pluscal" => {
        pluscal = true
        i += 1
      }
      "--coverage" => {
        coverage = true
        i += 1
      }
      "--cfg" => {
        cfg_path = Some(next_flag_value(args, i, "--cfg"))
        i += 2
      }
      "--init" => {
        init_ov = Some(next_flag_value(args, i, "--init"))
        i += 2
      }
      "--next" => {
        next_ov = Some(next_flag_value(args, i, "--next"))
        i += 2
      }
      "--inv" => {
        extra_invs.push(next_flag_value(args, i, "--inv"))
        i += 2
      }
      "--prop" => {
        extra_props.push(next_flag_value(args, i, "--prop"))
        i += 2
      }
      "--no-deadlock" => {
        no_deadlock = true
        i += 1
      }
      "--max-states" => {
        max_states = parse_int_arg(
          "--max-states",
          next_flag_value(args, i, "--max-states"),
        )
        i += 2
      }
      "--max-graph-nodes" => {
        max_graph_nodes = parse_int_arg(
          "--max-graph-nodes",
          next_flag_value(args, i, "--max-graph-nodes"),
        )
        i += 2
      }
      "--format" => {
        format = next_flag_value(args, i, "--format")
        i += 2
      }
      "--out" | "-o" => {
        out_path = Some(next_flag_value(args, i, args[i]))
        i += 2
      }
      "--exit-zero" => {
        exit_zero = true
        i += 1
      }
      other =>
        raise @moon-tla.TlaError::InvalidInput("unknown option: \{other}")
    }
  }

  guard max_states >= 0 else {
    raise @moon-tla.TlaError::InvalidInput("--max-states must be nonnegative")
  }
  guard max_graph_nodes >= 0 else {
    raise @moon-tla.TlaError::InvalidInput(
      "--max-graph-nodes must be nonnegative",
    )
  }
  let (tla_mod, origins) = load_mapped_module(tla_path, pluscal)

  let base_cfg = match cfg_path {
    Some(cp) => @moon-tla.parse_cfg(read_text(cp))
    None => @moon-tla.default_config()
  }
  let invs = base_cfg.invariants.copy()
  for inv in extra_invs {
    invs.push(inv)
  }
  let props = base_cfg.properties.copy()
  for prop in extra_props {
    props.push(prop)
  }
  let cfg : @moon-tla.TlaConfig = {
    ..base_cfg,
    specification: if pluscal &&
      base_cfg.specification is None &&
      base_cfg.init is None &&
      base_cfg.next is None &&
      init_ov is None &&
      next_ov is None {
      Some("Spec")
    } else {
      base_cfg.specification
    },
    init: match init_ov {
      Some(v) => Some(v)
      None => base_cfg.init
    },
    next: match next_ov {
      Some(v) => Some(v)
      None => base_cfg.next
    },
    invariants: invs,
    properties: props,
    check_deadlock: if no_deadlock {
      false
    } else {
      base_cfg.check_deadlock
    },
  }

  let opts = @moon-tla.check_options(max_states~, max_graph_nodes~, coverage~)
  let result = @moon-tla.check_module(tla_mod, cfg, options=opts, origins?)
  let rendered = match format {
    "text" => @moon-tla.render_result_text(result)
    "json" => {
      let json = @json.ToJson::to_json(result)
      if json is Object(fields) {
        fields["diagnosis"] = match @moon-tla.diagnose_counterexample(result) {
          Some(d) => @json.ToJson::to_json(d)
          None => Json::null()
        }
      }
      json.stringify()
    }
    "md" | "markdown" => @moon-tla.render_result_markdown(result)
    "trace-svg" | "svg" => {
      let root_step = match @moon-tla.diagnose_counterexample(result) {
        Some(d) => d.root_step
        None => None
      }
      @moon-tla.render_trace_svg(result, root_step~)
    }
    "graph-svg" => @moon-tla.render_state_graph_svg(result)
    "itf" => @moon-tla.export_trace_itf_json(result)
    _ =>
      raise @moon-tla.TlaError::InvalidInput("unsupported --format: \{format}")
  }
  emit_text(rendered, out_path)
  if exit_zero || result.status == Ok {
    0
  } else {
    1
  }
}

///|
async fn cmd_lint(args : Array[String]) -> Int32 {
  guard args.length() >= 2 else {
    raise @moon-tla.TlaError::InvalidInput(usage)
  }
  let tla_path = args[1]
  let mut cfg_path : String? = None
  let mut fmt = "text"
  let mut out : String? = None
  let mut pluscal = false
  let mut exit_zero = false
  let mut i = 2
  while i < args.length() {
    match args[i] {
      "--cfg" => {
        cfg_path = Some(next_flag_value(args, i, "--cfg"))
        i += 2
      }
      "--format" => {
        fmt = next_flag_value(args, i, "--format")
        i += 2
      }
      "--out" | "-o" => {
        out = Some(next_flag_value(args, i, args[i]))
        i += 2
      }
      "--pluscal" => {
        pluscal = true
        i += 1
      }
      "--exit-zero" => {
        exit_zero = true
        i += 1
      }
      other =>
        raise @moon-tla.TlaError::InvalidInput("unknown option: \{other}")
    }
  }
  let tla = read_text(tla_path)
  let cfg = match cfg_path {
    Some(path) => read_text(path)
    None => ""
  }
  let extra = try {
    let (_, sources) = load_module_dependencies(
      @moon-tla.parse_modules(tla),
      tla_path,
    )
    sources
  } catch {
    _ => []
  }
  let diagnostics = @moon-tla.lint_spec_sources(
    tla,
    cfg_src=cfg,
    extra_module_sources=extra,
    pluscal~,
  )
  let rendered = match fmt {
    "json" => @json.ToJson::to_json(diagnostics).stringify()
    "text" => {
      let lines = diagnostics.map(d => {
        let file = match d.source {
          "cfg" => cfg_path.unwrap_or(".cfg")
          "generated-tla" => tla_path + " (generated TLA+)"
          _ => tla_path
        }
        "\{file}:\{d.line}:\{d.column} \{d.severity} [\{d.code}] \{d.message}\n  \{d.suggestion}"
      })
      if lines.is_empty() {
        "No lint diagnostics."
      } else {
        lines.join("\n")
      }
    }
    _ => raise @moon-tla.TlaError::InvalidInput("unsupported --format: \{fmt}")
  }
  emit_text(rendered, out)
  if exit_zero || diagnostics.is_empty() {
    0
  } else if diagnostics.iter().any(d => d.severity == "error") {
    2
  } else {
    1
  }
}

///|
async fn cmd_parse(args : Array[String]) -> Int32 {
  guard args.length() >= 2 else {
    raise @moon-tla.TlaError::InvalidInput(usage)
  }
  let tla_path = args[1]
  let mut format = "text"
  let mut i = 2
  while i < args.length() {
    match args[i] {
      "--format" => {
        format = next_flag_value(args, i, "--format")
        i += 2
      }
      other =>
        raise @moon-tla.TlaError::InvalidInput("unknown option: \{other}")
    }
  }
  guard format == "text" || format == "json" else {
    raise @moon-tla.TlaError::InvalidInput("unsupported --format: \{format}")
  }
  let tla_mod = load_tla_with_modules(tla_path)
  let def_names : Array[String] = []
  for d in tla_mod.defs {
    def_names.push(d.name)
  }
  match format {
    "json" =>
      println(
        @json.Json::object({
          "module": @json.ToJson::to_json(tla_mod.name),
          "extends": @json.ToJson::to_json(tla_mod.extends),
          "constants": @json.ToJson::to_json(tla_mod.constants),
          "variables": @json.ToJson::to_json(tla_mod.variables),
          "operators": @json.ToJson::to_json(def_names),
        }).stringify(),
      )
    _ => {
      let exts = tla_mod.extends.join(", ")
      let consts = tla_mod.constants.join(", ")
      let vars = tla_mod.variables.join(", ")
      let ops = def_names.join(", ")
      println("Module: \{tla_mod.name}")
      println("Extends: \{exts}")
      println("Constants: \{consts}")
      println("Variables: \{vars}")
      println("Operators (\{def_names.length()}): \{ops}")
    }
  }
  0
}

///|
fn cmd_eval(args : Array[String]) -> Int32 raise @moon-tla.TlaError {
  guard args.length() == 2 else {
    raise @moon-tla.TlaError::InvalidInput(usage)
  }
  let expr = @moon-tla.parse_expr_str(args[1])
  let val = @moon-tla.eval_expr_standalone(expr)
  println(@moon-tla.format_val(val))
  0
}

///|
async fn run(args : Array[String]) -> Int32 {
  match args.get(0) {
    Some("step") => cmd_simulate(args, false)
    Some("simulate") => cmd_simulate(args, true)
    Some("check") => cmd_check(args)
    Some("replay") => cmd_replay(args)
    Some("lint") => cmd_lint(args)
    Some("translate") => {
      guard args.length() == 2 ||
        (args.length() == 4 && (args[2] == "--out" || args[2] == "-o")) else {
        raise @moon-tla.TlaError::InvalidInput(usage)
      }
      let translated = @moon-tla.translate_pluscal(read_text(args[1]))
      emit_text(translated, args.get(3))
      0
    }
    Some("parse") => cmd_parse(args)
    Some("eval") => cmd_eval(args)
    _ => raise @moon-tla.TlaError::InvalidInput(usage)
  }
}

///|
async fn cli_main() -> Unit noraise {
  let args = cli_args()
  if args.length() == 2 && (args[1] == "--help" || args[1] == "-h") {
    println(usage)
    return
  }
  let exit_code = match
    (run_with_timeout(args[1:].to_owned()) catch {
      error => {
        println(@moon-tla.error_message(error))
        Some(2)
      }
    }) {
    Some(code) => code
    None => {
      println("operation timed out after 120s")
      2
    }
  }
  @env.exit(exit_code)
}

///|
#cfg(any(target="js", target="wasm-gc"))
async fn run_with_timeout(args : Array[String]) -> Int32? {
  Some(run(args))
}

///|
#cfg(not(target="js"))
fn cli_args() -> Array[String] {
  @env.args()
}

///|
#cfg(target="js")
fn cli_args() -> Array[String] {
  @env.args()[1:].to_owned()
}
