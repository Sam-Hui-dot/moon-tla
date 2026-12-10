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
  let module_ = load_tla_with_modules(args[1], pluscal~)
  let config = match cfg_path {
    Some(cfg) => @moon-tla.parse_cfg(@fs.read_file(cfg).text())
    None => @moon-tla.default_config()
  }
  let config = if pluscal &&
    config.specification is None &&
    config.init is None &&
    config.next is None {
    { ..config, specification: Some("Spec"), }
  } else {
    config
  }
  let trace = @moon-tla.parse_trace_itf_json(@fs.read_file(path).text())
  let report = @moon-tla.validate_trace(module_, trace, config~, allow_stutter~)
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
