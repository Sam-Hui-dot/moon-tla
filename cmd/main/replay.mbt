///|
async fn cmd_replay(args : Array[String]) -> Int32 {
  guard args.length() >= 2 else {
    raise @moon-tla.TlaError::InvalidInput(usage)
  }
  let mut trace_path = None
  let mut cfg_path = None
  let mut out_path = None
  let mut format = "text"
  let mut pluscal = false
  let mut allow_stutter = false
  let mut i = 2
  while i < args.length() {
    let flag = args[i]
    match flag {
      "--pluscal" => pluscal = true
      "--allow-stutter" => allow_stutter = true
      "--trace" | "--cfg" | "--format" | "--out" | "-o" => {
        let value = next_flag_value(args, i, flag)
        match flag {
          "--trace" => trace_path = Some(value)
          "--cfg" => cfg_path = Some(value)
          "--format" => format = value
          _ => out_path = Some(value)
        }
        i += 1
      }
      _ => raise @moon-tla.TlaError::InvalidInput("unknown option: \{flag}")
    }
    i += 1
  }
  guard trace_path is Some(path) else {
    raise @moon-tla.TlaError::InvalidInput(
      "replay requires --trace <TRACE.itf.json>",
    )
  }
  guard format == "text" || format == "json" || format == "svg" else {
    raise @moon-tla.TlaError::InvalidInput("unsupported --format: \{format}")
  }
  let source = read_text(args[1])
  let cfg_source = match cfg_path {
    Some(cfg) => read_text(cfg)
    None => ""
  }
  let tla = if pluscal { @moon-tla.translate_pluscal(source) } else { source }
  let (_, extra_module_sources) = load_module_dependencies(
    @moon-tla.parse_modules(tla),
    args[1],
  )
  let report = @moon-tla.validate_trace_sources(
    source,
    read_text(path),
    cfg_source~,
    pluscal~,
    extra_module_sources~,
    allow_stutter~,
  )
  let output = match format {
    "json" => @json.ToJson::to_json(report).stringify()
    "svg" => @moon-tla.render_trace_validation_svg(report)
    _ => @moon-tla.render_trace_validation_text(report)
  }
  emit_text(output, out_path)
  if report.valid {
    0
  } else {
    1
  }
}
