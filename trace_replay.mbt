///|
/// A Next candidate and the observed values that differ from its successor.
#derive(ToJson)
pub struct ReplayCandidate {
  action : String
  differences : Array[VarDiff]
}

///|
/// The first failed zero-based state index. For an invalid loop-closing edge,
/// step equals the number of ITF states, and loop_target is its destination.
#derive(ToJson)
pub struct ReplayFailure {
  step : Int32
  loop_target : Int32?
  reason : String
  candidates : Array[ReplayCandidate]
}

///|
/// One consistent completion of all validated observations in the prefix.
#derive(ToJson)
pub struct TraceValidation {
  module_name : String
  valid : Bool
  projected : Bool
  steps : Array[TraceStep]
  failure : ReplayFailure?
}

///|
priv struct ReplayLink {
  action : String
  values : Array[TlaVal]
  anchor : Array[TlaVal]?
  prior : ReplayLink?
}

///|
priv struct ReplayModel {
  ctx : EvalCtx
  spec : ExtractedSpec
  vars : Array[String]
  slots : Array[Int32]
  invariants : Array[String]
  constraints : Array[Expr]
  action_constraints : Array[Expr]
  allow_stutter : Bool
  max_candidates : Int32
}

///|
fn ReplayModel::visit(
  self : ReplayModel,
  prior : ReplayLink?,
  seed : Array[TlaVal?],
  emit : (String, Array[TlaVal]) -> Bool raise TlaError,
) -> Unit raise TlaError {
  let initial = prior is None
  let expr = if initial { self.spec.init_expr } else { self.spec.next_expr }
  let solver : StateSolver = {
    var_names: self.vars,
    is_init: initial,
    top_next_name: if expr is Ident(name) {
      name
    } else {
      ""
    },
    action_labels: None,
    profile_cursor: None,
  }
  let ctx = { ..self.ctx, curr: prior.map(link => link.values), }
  let partial : PartialState = {
    vals: seed.copy(),
    deferred: None,
    action: Unnamed,
  }
  let accept = (action, values) => {
    let label = if action == "Action" && expr is Ident(name) {
      name
    } else {
      action
    }
    emit(label, values)
  }
  let continue_next = solver.solve(ctx, expr, partial, ps => {
    solver.finish(ps, 0, accept)
  })
  if continue_next &&
    self.allow_stutter &&
    prior is Some(link) &&
    seed
    .iter()
    .zip(link.values.iter())
    .all(pair => pair.0 is None || pair.0 == Some(pair.1)) {
    ignore(emit("Stuttering", link.values))
  }
}

///|
fn ReplayModel::violation(
  self : ReplayModel,
  prior : ReplayLink?,
  values : Array[TlaVal],
) -> (Int32, String)? raise TlaError {
  for constraint in self.constraints {
    if !eval_state_pred(self.ctx, values, constraint, "CONSTRAINT") {
      let name = if constraint is Ident(name) { name } else { "" }
      return Some((1, "CONSTRAINT \{name} is false"))
    }
  }
  if prior is Some(link) {
    for constraint in self.action_constraints {
      if !action_constraints_hold(self.ctx, link.values, values, [constraint]) {
        let name = if constraint is Ident(name) { name } else { "" }
        return Some((2, "ACTION_CONSTRAINT \{name} is false"))
      }
    }
  }
  for name in self.invariants {
    if !eval_state_pred(self.ctx, values, Ident(name), "INVARIANT") {
      return Some((3, "INVARIANT \{name} is false"))
    }
  }
  None
}

///|
fn ReplayModel::differences(
  self : ReplayModel,
  expected : Array[TlaVal],
  observed : Array[TlaVal],
  names : Array[String],
) -> Array[VarDiff] {
  let differences = []
  for i, slot in self.slots {
    if expected[slot] != observed[i] {
      differences.push({
        name: names[i],
        before: format_val(expected[slot]),
        after: format_val(observed[i]),
      })
    }
  }
  differences
}

///|
fn replay_steps(vars : Array[String], tail : ReplayLink?) -> Array[TraceStep] {
  let history = []
  let mut cursor = tail
  while cursor is Some(step) {
    history.push(step)
    cursor = step.prior
  }
  history.rev_in_place()
  let ids = []
  for i, step in history {
    ids.push((i, step.action))
  }
  build_trace(vars, i => history[i].values, ids)
}

///|
fn ReplayModel::nearby(
  self : ReplayModel,
  frontier : Array[ReplayLink?],
  observed : Array[TlaVal],
  names : Array[String],
  loop_target : Int32?,
) -> Array[ReplayCandidate] {
  let nearby = []
  let mut remaining = 128
  for prior in frontier {
    if remaining <= 0 {
      break
    }
    // Diagnostics are best-effort. A seeded check can decide a concrete
    // observation even when an unseeded domain has no finite enumeration.
    self.visit(prior, Array::make(self.vars.length(), None), (action, values) => {
      remaining -= 1
      let differences = if loop_target is Some(_) &&
        prior is Some(link) &&
        link.anchor is Some(anchor) {
        let result = []
        for i, name in self.vars {
          if values[i] != anchor[i] {
            result.push({
              name,
              before: format_val(values[i]),
              after: format_val(anchor[i]),
            })
          }
        }
        result
      } else {
        self.differences(values, observed, names)
      }
      nearby.push({ action, differences, })
      remaining > 0
    }) catch {
      _ => ()
    }
  }
  nearby.sort_by(fn(a, b) {
    a.differences.length().compare(b.differences.length())
  })
  let selected = []
  let seen : Set[String] = Set([])
  for candidate in nearby {
    if !seen.contains(candidate.action) {
      seen.insert(candidate.action)
      selected.push(candidate)
      if selected.length() == 8 {
        break
      }
    }
  }
  selected
}

///|
/// Validate one ITF behavior against an already loaded TLA+ module.
pub fn validate_trace(
  module_ : TlaModule,
  trace : ItfTrace,
  config~ : TlaConfig = default_config(),
  allow_stutter~ : Bool = false,
  max_candidates~ : Int32 = 100000,
) -> TraceValidation raise TlaError {
  check_extends(module_)
  guard !trace.states.is_empty() && max_candidates > 0 else {
    raise InvalidInput(
      "replay requires at least one state and a positive candidate limit",
    )
  }
  guard trace.states.iter().all(row => row.length() == trace.vars.length()) else {
    raise InvalidInput("ITF state width does not match vars")
  }
  if trace.loop_start is Some(index) &&
    (index < 0 || index >= trace.states.length()) {
    raise InvalidInput("ITF loop index is outside states")
  }
  let ctx = build_eval_ctx(module_, config, trace_params=trace.params)
  for assumption in module_.assumes {
    guard expect_bool(eval_expr(ctx, assumption), "ASSUME") else {
      raise CheckError("module ASSUME predicate evaluated to FALSE")
    }
  }
  let slots = []
  let observed_names : Set[String] = Set([])
  for name in trace.vars {
    guard ctx.var_index.get(name) is Some(slot) else {
      raise InvalidInput(
        "ITF variable '\{name}' is not declared by \{module_.name}",
      )
    }
    guard !observed_names.contains(name) else {
      raise InvalidInput("duplicate ITF variable '\{name}'")
    }
    observed_names.insert(name)
    slots.push(slot)
  }
  for name in config.invariants {
    ignore(config_operator(ctx, "INVARIANT", name))
  }
  let model : ReplayModel = {
    ctx,
    spec: extract_spec(module_, config, ctx),
    vars: module_.variables,
    slots,
    invariants: config.invariants,
    constraints: config.constraints.map(name => {
      config_operator(ctx, "CONSTRAINT", name)
    }),
    action_constraints: config.action_constraints.map(name => {
      config_operator(ctx, "ACTION_CONSTRAINT", name)
    }),
    allow_stutter,
    max_candidates,
  }
  let projected = trace.vars.length() != model.vars.length()
  let module_name = module_.name
  let mut frontier : Array[ReplayLink?] = [None]
  let count = trace.states.length()
  let total = count + (if trace.loop_start is None { 0 } else { 1 })
  for step in 0..<total {
    let closing = step == count
    let loop_target = if closing { trace.loop_start } else { None }
    let observed = trace.states[loop_target.unwrap_or(step)]
    let next_frontier = []
    // Exact keys pair the concrete state with the hidden loop anchor. Using
    // only the visible projection would splice unrelated paths together.
    let seen : Set[TlaVal] = Set([])
    let mut candidates = 0
    let mut rejected : (Int32, String, ReplayLink)? = None
    for prior in frontier {
      let seed = Array::make(model.vars.length(), None)
      if closing && prior is Some(link) && link.anchor is Some(anchor) {
        for i, value in anchor {
          seed[i] = Some(value)
        }
      } else {
        for i, slot in slots {
          seed[slot] = Some(observed[i])
        }
      }
      model.visit(prior, seed, (action, values) => {
        candidates += 1
        guard candidates <= model.max_candidates else {
          raise CheckError(
            "replay step \{step} exceeded the \{model.max_candidates} candidate limit",
          )
        }
        let anchor = if trace.loop_start == Some(step) {
          Some(values)
        } else {
          prior.bind(link => link.anchor)
        }
        let link = { action, values, anchor, prior, }
        if model.violation(prior, values) is Some((rank, reason)) {
          if rejected is None ||
            (rejected is Some((old_rank, _, _)) && rank > old_rank) {
            rejected = Some((rank, reason, link))
          }
        } else {
          let key = Tuple([Tuple(values), Tuple(anchor.unwrap_or([]))])
          if !seen.contains(key) {
            seen.insert(key)
            next_frontier.push(Some(link))
          }
          if !projected || step + 1 == total {
            return false
          }
        }
        true
      })
      if !next_frontier.is_empty() && (!projected || step + 1 == total) {
        break
      }
    }
    if next_frontier.is_empty() {
      let (reason, nearby, tail) = match rejected {
        Some((_, reason, link)) =>
          (reason, [{ action: link.action, differences: [], }], Some(link))
        None => {
          let reason = if step == 0 {
            "observed state does not satisfy Init"
          } else if closing {
            "no legal transition back to loop state \{loop_target.unwrap_or(0)}"
          } else if allow_stutter {
            "no enabled Next action or stutter reaches the observed state"
          } else {
            "no enabled Next action reaches the observed state"
          }
          let tail = frontier[0]
          let values = match tail {
            Some(link) => link.values.copy()
            None => Array::make(model.vars.length(), Bool(false))
          }
          for i, slot in slots {
            values[slot] = observed[i]
          }
          // Render only real observations on a failed transition. There is no
          // witness for hidden values at that position.
          (
            reason,
            model.nearby(frontier, observed, trace.vars, loop_target),
            if projected {
              tail
            } else {
              Some({ action: "Unmatched", values, anchor: None, prior: tail, })
            },
          )
        }
      }
      return {
        module_name,
        valid: false,
        projected,
        steps: replay_steps(model.vars, tail),
        failure: Some({ step, loop_target, reason, candidates: nearby, }),
      }
    }
    frontier = next_frontier
  }
  {
    module_name,
    valid: true,
    projected,
    steps: replay_steps(model.vars, frontier[0]),
    failure: None,
  }
}

///|
/// Validate a full observation or a projection with one coherent hidden-state
/// completion across the complete prefix and, when present, through loop closure.
pub fn validate_trace_sources(
  tla_source : String,
  itf_source : String,
  cfg_source~ : String = "",
  pluscal~ : Bool = false,
  extra_module_sources~ : Array[String] = [],
  allow_stutter~ : Bool = false,
  max_candidates~ : Int32 = 100000,
) -> TraceValidation raise TlaError {
  let source = if pluscal { translate_pluscal(tla_source) } else { tla_source }
  let module_ = load_source_modules(source, extra_module_sources)
  let config = parse_cfg(cfg_source)
  let config = if pluscal &&
    config.specification is None &&
    config.init is None &&
    config.next is None {
    { ..config, specification: Some("Spec"), }
  } else {
    config
  }
  validate_trace(
    module_,
    parse_trace_itf_json(itf_source),
    config~,
    allow_stutter~,
    max_candidates~,
  )
}

///|
pub fn render_trace_validation_text(report : TraceValidation) -> String {
  let out = StringBuilder()
  out.write_string("\{report.module_name} trace replay\n")
  for i, step in report.steps {
    let marker = if report.failure is Some(failure) && failure.step == i {
      " (failed)"
    } else {
      ""
    }
    out.write_string("  \{i}  \{step.action}\{marker}\n")
    if marker != "" {
      for diff in step.diffs {
        out.write_string("    \{diff.name}: \{diff.before} → \{diff.after}\n")
      }
    }
  }
  match report.failure {
    None => out.write_string("PASS\n")
    Some(failure) => {
      out.write_string("FAIL at step \{failure.step}: \{failure.reason}\n")
      for candidate in failure.candidates {
        out.write_string("  \{candidate.action}\n")
        for diff in candidate.differences {
          out.write_string(
            "    \{diff.name}: expected \{diff.before}, observed \{diff.after}\n",
          )
        }
      }
    }
  }
  out.to_string()
}

///|
pub fn render_trace_validation_svg(report : TraceValidation) -> String {
  let lines = render_trace_validation_text(report).split("\n").collect()
  let height = 44 + 23 * lines.length()
  let color = if report.valid { "#34d399" } else { "#fb7185" }
  let out = StringBuilder()
  out.write_string(
    "<svg xmlns=\"http://www.w3.org/2000/svg\" class=\"moon-tla-replay\" width=\"960\" height=\"\{height}\" viewBox=\"0 0 960 \{height}\">",
  )
  out.write_string(
    "<rect width=\"960\" height=\"\{height}\" rx=\"12\" fill=\"#0f172a\"/>",
  )
  for i, line in lines {
    let fill = if line.has_prefix("PASS") || line.has_prefix("FAIL") {
      color
    } else {
      "#e2e8f0"
    }
    out.write_string(
      "<text x=\"24\" y=\"\{30 + 23 * i}\" fill=\"\{fill}\" font-family=\"monospace\" font-size=\"14\">\{xml_escape(line.to_owned())}</text>",
    )
  }
  out.write_string("</svg>")
  out.to_string()
}
