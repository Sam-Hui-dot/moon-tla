///|
async fn cmd_simulate(args : Array[String], random : Bool) -> Int32 {
  guard args.length() >= 2 else {
    raise @moon-tla.TlaError::InvalidInput(usage)
  }
  let mut cfg_path = None
  let mut out = None
  let mut pluscal = false
  let mut format = "text"
  let mut initial = 1
  let mut seed = 1
  let mut steps = 20
  let choices = []
  let mut i = 2
  while i < args.length() {
    let flag = args[i]
    if flag == "--pluscal" {
      pluscal = true
      i += 1
      continue
    }
    let value = next_flag_value(args, i, flag)
    match flag {
      "--cfg" => cfg_path = Some(value)
      "--out" | "-o" => out = Some(value)
      "--format" => format = value
      "--initial" if !random => initial = parse_int_arg(flag, value)
      "--choose" if !random => choices.push(parse_int_arg(flag, value))
      "--seed" if random => seed = parse_int_arg(flag, value)
      "--steps" if random => steps = parse_int_arg(flag, value)
      _ => raise @moon-tla.TlaError::InvalidInput("unknown option: \{flag}")
    }
    i += 2
  }
  let module_ = load_tla_with_modules(args[1], pluscal~)
  let config = match cfg_path {
    Some(path) => @moon-tla.parse_cfg(@fs.read_file(path).text())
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
  let session = @moon-tla.new_simulation(module_, config)
  if random {
    session.simulate(seed, steps)
  } else {
    session.select_initial(initial - 1)
    for choice in choices {
      session.advance(choice - 1)
    }
  }
  let trace = session.trace()
  let state = session.current_state()
  let invariants = session.check_invariants_in_state(state)
  let enabled = session.next_steps(state)
  let output = match format {
    "svg" | "trace-svg" => session.trace_svg()
    "itf" => session.trace_itf_json()
    "json" =>
      @json.Json::object({
        "trace": @json.ToJson::to_json(trace),
        "invariants": @json.ToJson::to_json(invariants),
        "enabled": @json.ToJson::to_json(
          enabled.mapi((index, choice) => {
            @json.Json::object({
              "choice": @json.ToJson::to_json(index + 1),
              "action": @json.ToJson::to_json(choice.action),
              "diffs": @json.ToJson::to_json(choice.diffs),
            })
          }),
        ),
      }).stringify()
    "text" => {
      let lines = []
      for state in trace {
        lines.push("State \{state.step}: \{state.action}")
        for binding in state.bindings {
          lines.push("  \{binding.name} = \{binding.value}")
        }
      }
      for invariant in invariants {
        lines.push(
          "Invariant \{invariant.name}: \{if invariant.holds { "holds" } else { "violated" }}",
        )
      }
      for index, choice in enabled {
        lines.push("Choice \{index + 1}: \{choice.action}")
        for diff in choice.diffs {
          lines.push("  \{diff.name}: \{diff.before} -> \{diff.after}")
        }
      }
      lines.join("\n")
    }
    _ =>
      raise @moon-tla.TlaError::InvalidInput("unsupported --format: \{format}")
  }
  emit_text(output, out)
  0
}
