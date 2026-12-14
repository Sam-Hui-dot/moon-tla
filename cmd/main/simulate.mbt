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
  let mut traces = 1
  let mut coverage = false
  let mut check_deadlock = None
  let mut itf_out = None
  let mut exit_zero = false
  let choices = []
  let mut i = 2
  while i < args.length() {
    let flag = args[i]
    match flag {
      "--pluscal" => {
        pluscal = true
        i += 1
        continue
      }
      "--no-deadlock" if random => {
        check_deadlock = Some(false)
        i += 1
        continue
      }
      "--coverage" if random => {
        coverage = true
        i += 1
        continue
      }
      "--exit-zero" if random => {
        exit_zero = true
        i += 1
        continue
      }
      _ => ()
    }
    let value = next_flag_value(args, i, flag)
    match flag {
      "--cfg" => cfg_path = Some(value)
      "--out" | "-o" => out = Some(value)
      "--format" => format = value
      "--initial" if !random => initial = parse_int_arg(flag, value)
      "--choose" if !random => choices.push(parse_int_arg(flag, value))
      "--seed" if random => seed = parse_int_arg(flag, value)
      "--traces" if random => traces = parse_int_arg(flag, value)
      "--itf-out" if random => itf_out = Some(value)
      "--steps" | "--depth" if random => steps = parse_int_arg(flag, value)
      _ => raise @moon-tla.TlaError::InvalidInput("unknown option: \{flag}")
    }
    i += 2
  }
  let (module_, origins) = load_mapped_module(args[1], pluscal)
  let config = match cfg_path {
    Some(path) => @moon-tla.parse_cfg(read_text(path))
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
  if random {
    guard itf_out is None || itf_out != out else {
      raise @moon-tla.TlaError::InvalidInput("--itf-out and --out must differ")
    }
    let options = @moon-tla.simulation_options(
      traces~,
      max_depth=steps,
      seed~,
      check_deadlock~,
      coverage~,
    )
    let sample = @moon-tla.simulate_spec(module_, config, options~, origins?)
    let result = sample.result
    let diagnosis = @moon-tla.diagnose_counterexample(result)
    let output = match format {
      "json" => {
        let json = @json.ToJson::to_json(result)
        if json is Object(fields) {
          fields["seed"] = @json.ToJson::to_json(seed)
          fields["traces_run"] = @json.ToJson::to_json(sample.traces_run)
          fields["max_depth"] = @json.ToJson::to_json(steps)
          fields["diagnosis"] = match diagnosis {
            Some(d) => @json.ToJson::to_json(d)
            None => Json::null()
          }
        }
        json.stringify()
      }
      "text" =>
        "Sampled \{sample.traces_run} trace(s), seed \{seed}\n" +
        @moon-tla.render_result_text(result, sampled=true)
      "svg" | "trace-svg" => {
        let root_step = match diagnosis {
          Some(d) => d.root_step
          None => None
        }
        @moon-tla.render_trace_svg(result, root_step~, sampled=true)
      }
      "itf" => @moon-tla.export_trace_itf_json(result)
      _ =>
        raise @moon-tla.TlaError::InvalidInput(
          "unsupported --format: \{format}",
        )
    }
    if itf_out is Some(path) {
      write_text(path, @moon-tla.export_trace_itf_json(result))
    }
    emit_text(output, out)
    return if exit_zero || result.status == Ok { 0 } else { 1 }
  }
  let session = @moon-tla.new_simulation(module_, config)
  session.select_initial(initial - 1)
  for choice in choices {
    session.advance(choice - 1)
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
