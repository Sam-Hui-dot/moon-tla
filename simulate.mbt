///|
/// Depth counts transitions. The choice bound applies per enumeration.
pub(all) struct SimulationOptions {
  traces : Int32
  max_depth : Int32
  seed : Int32
  check_deadlock : Bool?
  coverage : Bool
  max_choices : Int32
}

///|
pub fn simulation_options(
  traces~ : Int32 = 1,
  max_depth~ : Int32 = 20,
  seed~ : Int32 = 1,
  check_deadlock~ : Bool? = None,
  coverage~ : Bool = false,
  max_choices~ : Int32 = 100000,
) -> SimulationOptions {
  { traces, max_depth, seed, check_deadlock, coverage, max_choices, }
}

///|
/// The check result retains the first failing path, or the last successful
/// sample. Counts and optional coverage include all sampled paths.
#derive(Debug, Eq, ToJson)
pub(all) struct SimulationResult {
  seed : Int32
  traces_run : Int32
  result : CheckResult
}

///|
/// Sample concrete admissible Next choices. Ok is bounded evidence only.
pub fn simulate_spec(
  module_ : TlaModule,
  config : TlaConfig,
  options~ : SimulationOptions = simulation_options(),
  origins? : PlusCalSourceMap,
) -> SimulationResult raise TlaError {
  guard options.traces > 0 &&
    options.max_depth >= 0 &&
    options.traces.to_int64() * (options.max_depth.to_int64() + 1L) <=
    2147483647L else {
    raise InvalidInput(
      "simulation needs positive traces, nonnegative depth and at most 2147483647 sampled states",
    )
  }
  let sim = new_simulation(module_, config, max_choices=options.max_choices)
  let profile : CoverageTracker? = if options.coverage {
    Some({ origins, rows: [], cursor: { val: -1, }, })
  } else {
    None
  }
  let branches = []
  let initial = sim.collect_initial(profile, branches)
  guard !initial.is_empty() else {
    raise CheckError("Init produced no admissible initial states")
  }
  let (ctx, next) = profile_expression(
    profile,
    sim.ctx,
    sim.spec.next_expr,
    "Next",
  )
  let profile_cursor = profile.map(p => p.cursor)
  let invariants = config.invariants.map(name => {
    prepare_invariant(sim.ctx, name)
  })
  let check_deadlock = options.check_deadlock.unwrap_or(config.check_deadlock)
  let pick = simulation_picker(options.seed)
  let seen = SearchIndex::new()
  let mut sampled = 0
  let mut longest = 0
  let mut traces_run = 0
  let mut status : CheckStatus = Ok
  for _ in 0..<options.traces {
    traces_run += 1
    let index = pick(initial.length())
    sim.history.clear()
    sim.history.push(("Initial predicate", initial[index]))
    if profile is Some(p) {
      p.cursor.val = branches[index]
    }
    while true {
      let state = sim.history[sim.history.length() - 1].1
      let fp = search_fingerprint(state, None)
      let slot = seen.bucket(fp.0, fp.1)
      let added = if seen.ids[slot] == 0 {
        seen.insert(slot, fp, seen.size)
        1
      } else {
        0
      }
      sampled += 1
      if profile is Some(p) {
        p.record(sampled, added)
      }
      if check_invariants_on_state(sim.ctx, state, invariants) is Some(inv) {
        status = InvariantViolation(inv)
        break
      }
      if sim.history.length() > options.max_depth {
        break
      }
      // Keep only this state's choices, without formatting every candidate.
      let choices = []
      let mut candidates = 0
      visit_action_states(
        ctx,
        state,
        next,
        sim.names,
        (action, after) => {
          candidates += 1
          guard candidates <= sim.limit else {
            raise CheckError(
              "successor enumeration exceeds \{sim.limit} candidates",
            )
          }
          if constraints_hold(sim.ctx, after, sim.constraints) &&
            action_constraints_hold(
              sim.ctx,
              state,
              after,
              sim.action_constraints,
            ) {
            let branch = if profile is Some(p) { p.cursor.val } else { -1 }
            choices.push((action, after, branch))
          }
          true
        },
        profile_cursor?,
      )
      if choices.is_empty() {
        // A constraint cutoff is not a deadlock in the underlying Next.
        if candidates == 0 && check_deadlock {
          status = Deadlock
        }
        break
      }
      let (action, values, branch) = choices[pick(choices.length())]
      if profile is Some(p) {
        p.cursor.val = branch
      }
      sim.history.push((action, values))
    }
    longest = Int32::max(longest, sim.history.length())
    if status != Ok {
      break
    }
  }
  let trace = sim.history_steps()
  let result : CheckResult = {
    module_name: sim.module_name,
    status,
    status_text: if status == Ok {
      "No errors found in sampled traces"
    } else {
      status_summary_text(status)
    },
    states_generated: sampled,
    distinct_states: seen.size,
    diameter: longest,
    transitions: sampled - traces_run,
    symmetry_applied: false,
    deadlock: deadlock_evidence(
      sim.ctx,
      sim.names,
      sim.spec.next_expr,
      status,
      trace,
    ),
    variables: sim.names,
    invariants_checked: config.invariants,
    properties_checked: [],
    trace,
    lasso_loop_start: None,
    graph_nodes: [],
    graph_edges: [],
    coverage: profile.map(p => p.finish(false, sampled, seen.size)),
  }
  { seed: options.seed, traces_run, result, }
}

///|
pub fn simulate_from_sources(
  source : String,
  cfg : String,
  options~ : SimulationOptions = simulation_options(),
  pluscal~ : Bool = false,
  extra_module_sources~ : Array[String] = [],
) -> SimulationResult raise TlaError {
  if pluscal {
    let (translated, origins) = translate_pluscal_mapped(source)
    return simulate_translated_pluscal(
      translated,
      origins,
      cfg,
      options~,
      extra_module_sources~,
    )
  }
  let config = parse_cfg(cfg)
  simulate_spec(
    load_source_modules(source, extra_module_sources),
    config,
    options~,
  )
}

///|
/// Run an existing translation with its label map, including the default Spec.
pub fn simulate_translated_pluscal(
  translated : String,
  origins : PlusCalSourceMap,
  cfg : String,
  options~ : SimulationOptions = simulation_options(),
  extra_module_sources~ : Array[String] = [],
) -> SimulationResult raise TlaError {
  let config = parse_cfg(cfg)
  let config = if config.specification is None &&
    config.init is None &&
    config.next is None {
    { ..config, specification: Some("Spec"), }
  } else {
    config
  }
  simulate_spec(
    load_source_modules(translated, extra_module_sources),
    config,
    options~,
    origins~,
  )
}
