///|
/// An explicit Next choice. Multiple choices may share an action name.
pub struct SimulationStep {
  action : String
  values : Array[TlaVal]
  diffs : Array[VarDiff]
}

///|
#derive(ToJson)
pub struct InvariantResult {
  name : String
  holds : Bool
}

///|
/// A concrete trace cursor. Step indexes on this API are zero-based.
pub struct Simulation {
  module_name : String
  names : Array[String]
  priv ctx : EvalCtx
  priv spec : ExtractedSpec
  priv trace_alias : Expr?
  config : TlaConfig
  constraints : Array[Expr]
  action_constraints : Array[Expr]
  limit : Int32
  mut initial_cache : Array[Array[TlaVal]]?
  history : Array[(String, Array[TlaVal])]
  mut cursor : Int32
}

///|
pub fn new_simulation(
  module_ : TlaModule,
  config : TlaConfig,
  max_choices~ : Int32 = 100000,
) -> Simulation raise TlaError {
  check_extends(module_)
  guard !module_.variables.is_empty() && max_choices > 0 else {
    raise InvalidInput(
      "simulation requires state variables and a positive choice limit",
    )
  }
  let ctx = build_eval_ctx(module_, config)
  for assumption in module_.assumes {
    guard expect_bool(eval_expr(ctx, assumption), "ASSUME") else {
      raise CheckError("module ASSUME predicate evaluated to FALSE")
    }
  }
  for name in config.invariants {
    let _ = config_operator(ctx, "INVARIANT", name)
  }
  {
    module_name: module_.name,
    names: module_.variables.copy(),
    ctx,
    spec: extract_spec(module_, config, ctx),
    trace_alias: config.trace_alias.map(name => {
      config_operator(ctx, "ALIAS", name)
    }),
    config,
    constraints: config.constraints.map(name => {
      config_operator(ctx, "CONSTRAINT", name)
    }),
    action_constraints: config.action_constraints.map(name => {
      config_operator(ctx, "ACTION_CONSTRAINT", name)
    }),
    limit: max_choices,
    initial_cache: None,
    history: [],
    cursor: -1,
  }
}

///|
pub fn simulation_from_sources(
  source : String,
  cfg : String,
  pluscal~ : Bool = false,
  extra_module_sources~ : Array[String] = [],
  max_choices~ : Int32 = 100000,
) -> Simulation raise TlaError {
  let config = parse_cfg(cfg)
  let config = if pluscal &&
    config.specification is None &&
    config.init is None &&
    config.next is None {
    { ..config, specification: Some("Spec"), }
  } else {
    config
  }
  let source = if pluscal { translate_pluscal(source) } else { source }
  new_simulation(
    load_source_modules(source, extra_module_sources),
    config,
    max_choices~,
  )
}

///|
fn Simulation::initial(
  self : Simulation,
) -> Array[Array[TlaVal]] raise TlaError {
  if self.initial_cache is Some(cached) {
    return cached
  }
  let choices = self.collect_initial(None, [])
  self.initial_cache = Some(choices)
  choices
}

///|
fn Simulation::collect_initial(
  self : Simulation,
  profile : CoverageTracker?,
  branches : Array[Int32],
) -> Array[Array[TlaVal]] raise TlaError {
  let (ctx, expr) = profile_expression(
    profile,
    self.ctx,
    self.spec.init_expr,
    "Init",
  )
  let choices = []
  let solver : StateSolver = {
    var_names: self.names,
    is_init: true,
    top_next_name: "",
    action_labels: None,
    profile_cursor: profile.map(p => p.cursor),
  }
  let seen = SearchIndex::new()
  let mut candidates = 0
  ignore(
    solver.run(ctx, expr, (_, vals) => {
      candidates += 1
      guard candidates <= self.limit else {
        raise CheckError("initial enumeration exceeds \{self.limit} candidates")
      }
      if constraints_hold(self.ctx, vals, self.constraints) {
        let fp = search_fingerprint(vals, None)
        let slot = seen.bucket(fp.0, fp.1)
        if seen.ids[slot] == 0 {
          seen.insert(slot, fp, choices.length())
          choices.push(vals)
          if profile is Some(p) {
            branches.push(p.cursor.val)
          }
        }
      }
      true
    }),
  )
  choices
}

///|
/// Enumerate concrete initial states satisfying the configured state constraints.
pub fn Simulation::init_states(
  self : Simulation,
) -> Array[Array[TlaVal]] raise TlaError {
  self.initial().map(state => state.copy())
}

///|
fn Simulation::validate_state(
  self : Simulation,
  values : Array[TlaVal],
) -> Unit raise TlaError {
  guard values.length() == self.names.length() else {
    raise InvalidInput(
      "expected \{self.names.length()} state values in variable declaration order",
    )
  }
}

///|
pub fn Simulation::bindings(
  self : Simulation,
  values : Array[TlaVal],
) -> Array[VarBinding] raise TlaError {
  self.validate_state(values)
  if self.trace_alias is Some(trace_alias) {
    return alias_bindings(self.ctx, trace_alias, values, values)
  }
  self.names.mapi((i, name) => { name, value: format_val(values[i]), })
}

///|
/// Enumerate concrete Next choices at an arbitrary state in declaration order.
pub fn Simulation::next_steps(
  self : Simulation,
  values : Array[TlaVal],
) -> Array[SimulationStep] raise TlaError {
  self.validate_state(values)
  let choices = []
  let mut candidates = 0
  visit_action_states(self.ctx, values, self.spec.next_expr, self.names, (
    action,
    after,
  ) => {
    candidates += 1
    guard candidates <= self.limit else {
      raise CheckError("successor enumeration exceeds \{self.limit} candidates")
    }
    if constraints_hold(self.ctx, after, self.constraints) &&
      action_constraints_hold(self.ctx, values, after, self.action_constraints) {
      let diffs = []
      for i, name in self.names {
        if values[i] != after[i] {
          diffs.push({
            name,
            before: format_val(values[i]),
            after: format_val(after[i]),
          })
        }
      }
      let diffs = if self.trace_alias is Some(trace_alias) {
        let before = alias_bindings(self.ctx, trace_alias, values, after)
        let after = alias_bindings(self.ctx, trace_alias, after, after)
        diff_bindings(before, after)
      } else {
        diffs
      }
      choices.push({ action, values: after, diffs, })
    }
    true
  })
  choices
}

///|
pub fn Simulation::eval_in_state(
  self : Simulation,
  values : Array[TlaVal],
  expression : String,
) -> TlaVal raise TlaError {
  self.validate_state(values)
  eval_expr({ ..self.ctx, curr: Some(values), }, parse_expr_str(expression))
}

///|
pub fn Simulation::check_invariants_in_state(
  self : Simulation,
  values : Array[TlaVal],
) -> Array[InvariantResult] raise TlaError {
  self.validate_state(values)
  self.config.invariants.map(name => {
    let holds = eval_state_pred(self.ctx, values, Ident(name), name)
    { name, holds, }
  })
}

///|
pub fn Simulation::select_initial(
  self : Simulation,
  index : Int32,
) -> Unit raise TlaError {
  guard self.initial().get(index) is Some(values) else {
    raise InvalidInput("initial choice \{index + 1} is out of range")
  }
  self.history.clear()
  self.history.push(("Initial predicate", values))
  self.cursor = 0
}

///|
pub fn Simulation::position(self : Simulation) -> Int32 {
  self.cursor
}

///|
pub fn Simulation::current_state(
  self : Simulation,
) -> Array[TlaVal] raise TlaError {
  guard self.history.get(self.cursor) is Some((_, values)) else {
    raise InvalidInput("select an initial state first")
  }
  values.copy()
}

///|
fn Simulation::append(self : Simulation, choice : SimulationStep) -> Unit {
  self.history.truncate(self.cursor + 1)
  self.history.push((choice.action, choice.values))
  self.cursor += 1
}

///|
/// Follow a Next choice. Selecting a new branch replaces the later history.
pub fn Simulation::advance(
  self : Simulation,
  index : Int32,
) -> Unit raise TlaError {
  let choices = self.next_steps(self.current_state())
  guard choices.get(index) is Some(choice) else {
    raise InvalidInput("successor choice \{index + 1} is out of range")
  }
  self.append(choice)
}

///|
pub fn Simulation::jump(
  self : Simulation,
  index : Int32,
) -> Unit raise TlaError {
  guard index >= 0 && index < self.history.length() else {
    raise InvalidInput("trace step \{index + 1} is out of range")
  }
  self.cursor = index
}

///|
pub fn Simulation::back(self : Simulation) -> Unit raise TlaError {
  self.jump(self.cursor - 1)
}

///|
/// Start at a uniformly selected initial choice, then select from enabled
/// choices with a reproducible pseudo-random stream. Stop at a dead end.
pub fn Simulation::simulate(
  self : Simulation,
  seed : Int32,
  steps : Int32,
) -> Unit raise TlaError {
  guard steps >= 0 else { raise InvalidInput("steps must be nonnegative") }
  let pick = simulation_picker(seed)
  let initial = self.initial()
  guard !initial.is_empty() else {
    raise CheckError("Init produced no admissible initial states")
  }
  self.select_initial(pick(initial.length()))
  for _ in 0..<steps {
    let choices = self.next_steps(self.current_state())
    if choices.is_empty() {
      break
    }
    self.append(choices[pick(choices.length())])
  }
}

///|
pub fn Simulation::trace(self : Simulation) -> Array[TraceStep] raise TlaError {
  self.trace_through(self.cursor)
}

///|
pub fn Simulation::history_steps(
  self : Simulation,
) -> Array[TraceStep] raise TlaError {
  self.trace_through(self.history.length() - 1)
}

///|
fn Simulation::trace_through(
  self : Simulation,
  end : Int32,
) -> Array[TraceStep] raise TlaError {
  let ids = []
  for i in 0..<(end + 1) {
    ids.push((i, self.history[i].0))
  }
  let trace = build_trace(self.names, i => self.history[i].1, ids)
  match self.trace_alias {
    Some(trace_alias) =>
      render_alias_trace(
        self.ctx,
        trace_alias,
        trace,
        i => self.history[i].1,
        None,
      )
    None => trace
  }
}

///|
pub fn Simulation::trace_svg(self : Simulation) -> String raise TlaError {
  let trace = self.trace()
  guard !trace.is_empty() else {
    raise InvalidInput("select an initial state before exporting a trace")
  }
  let result : CheckResult = {
    module_name: self.module_name,
    status: Ok,
    status_text: "Simulation",
    states_generated: trace.length(),
    distinct_states: trace.length(),
    diameter: trace.length(),
    transitions: trace.length() - 1,
    symmetry_applied: false,
    deadlock: None,
    variables: self.names,
    invariants_checked: self.config.invariants,
    properties_checked: [],
    trace,
    lasso_loop_start: None,
    graph_nodes: [],
    graph_edges: [],
    coverage: None,
  }
  render_timeline_svg(result, ("TRACE", "#38bdf8", "#0c4a6e"))
}

///|
fn simulation_picker(seed : Int32) -> (Int32) -> Int32 {
  let mut rng = seed.reinterpret_as_uint() + 0x9e3779b9U
  if rng == 0U {
    rng = 1U
  }
  fn pick(count : Int32) -> Int32 {
    rng = rng ^ (rng << 13)
    rng = rng ^ (rng >> 17)
    rng = rng ^ (rng << 5)
    (rng % count.reinterpret_as_uint()).reinterpret_as_int()
  }
  pick
}
