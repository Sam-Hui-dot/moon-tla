///|
fn start_debugger(
  source : String,
  cfg : String,
  pluscal : Int32,
  limit : Int32,
) -> (String, Int32) -> String {
  try {
    let session = @moon-tla.simulation_from_sources(
      source,
      cfg,
      pluscal=pluscal != 0,
      max_choices=limit,
    )
    let initial = session.init_states().map(state => session.bindings(state))
    fn(command, choice) {
      try {
        match command {
          "initials" =>
            return @json.Json::object({
              "ok": @json.ToJson::to_json(true),
              "initials": @json.ToJson::to_json(initial),
            }).stringify()
          "initial" => session.select_initial(choice)
          "next" => session.advance(choice)
          "back" => session.back()
          "jump" => session.jump(choice)
          "itf" =>
            return Json::object({
              "ok": @json.ToJson::to_json(true),
              "itf": @json.ToJson::to_json(session.trace_itf_json()),
            }).stringify()
          "svg" =>
            return @json.Json::object({
              "ok": @json.ToJson::to_json(true),
              "svg": @json.ToJson::to_json(session.trace_svg()),
            }).stringify()
          _ =>
            raise @moon-tla.TlaError::InvalidInput("unknown debugger command")
        }
        let values = session.current_state()
        let options = session
          .next_steps(values)
          .map(step => {
            @json.Json::object({
              "action": @json.ToJson::to_json(step.action),
              "diffs": @json.ToJson::to_json(step.diffs),
            })
          })
        @json.Json::object({
          "ok": @json.ToJson::to_json(true),
          "position": @json.ToJson::to_json(session.position()),
          "history": @json.ToJson::to_json(session.history_steps()),
          "invariants": @json.ToJson::to_json(
            session.check_invariants_in_state(values),
          ),
          "choices": @json.ToJson::to_json(options),
        }).stringify()
      } catch {
        err => json_err(err)
      }
    }
  } catch {
    err => {
      let response = json_err(err)
      fn(_, _) { response }
    }
  }
}

///|
extern "js" fn register_debugger(
  start : (String, String, Int32, Int32) -> (String, Int32) -> String,
) -> Unit =
  #|(start) => {
  #|  globalThis.MoonTla.startDebugger = (source, cfg, opts = {}) => {
  #|    const session = start(source, cfg, opts.pluscal ? 1 : 0, opts.maxChoices || 100000);
  #|    return (command, choice = 0) => JSON.parse(session(command, choice));
  #|  };
  #|}
