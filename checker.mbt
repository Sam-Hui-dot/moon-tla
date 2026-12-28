///|
/// Final verdict returned by the TLA+ model checker.
#derive(Debug, Eq, ToJson)
pub(all) enum CheckStatus {
  Ok
  InvariantViolation(String)
  Deadlock
  LivenessViolation(String)
  PostconditionViolation(String)
  StateLimitReached(Int32)
}

///|
pub extend CheckStatus with @debug.Debug::{to_repr}

///|
pub extend CheckStatus with Eq::{not_equal, equal}

///|
pub extend CheckStatus with @json.ToJson::{to_json}

///|
/// Formatted variable assignment at a single trace state.
#derive(Debug, Eq, ToJson)
pub(all) struct VarBinding {
  name : String
  value : String
}

///|
pub extend VarBinding with @debug.Debug::{to_repr}

///|
pub extend VarBinding with Eq::{not_equal, equal}

///|
pub extend VarBinding with @json.ToJson::{to_json}

///|
/// Variable value transition between two consecutive trace states.
#derive(Debug, Eq, ToJson)
pub(all) struct VarDiff {
  name : String
  before : String
  after : String
}

///|
pub extend VarDiff with @debug.Debug::{to_repr}

///|
pub extend VarDiff with Eq::{not_equal, equal}

///|
pub extend VarDiff with @json.ToJson::{to_json}

///|
/// One step in a checker witness or a sampled execution.
#derive(Debug, Eq)
pub(all) struct TraceStep {
  step : Int32
  action : String
  state_id : Int32
  bindings : Array[VarBinding]
  diffs : Array[VarDiff]
  values : Array[TlaVal]
}

///|
pub extend TraceStep with @debug.Debug::{to_repr}

///|
pub extend TraceStep with Eq::{not_equal, equal}

///|
pub impl @json.ToJson for TraceStep with fn to_json(self) {
  @json.Json::object({
    "step": @json.ToJson::to_json(self.step),
    "action": @json.ToJson::to_json(self.action),
    "state_id": @json.ToJson::to_json(self.state_id),
    "bindings": @json.ToJson::to_json(self.bindings),
    "diffs": @json.ToJson::to_json(self.diffs),
  })
}

///|
pub extend TraceStep with @json.ToJson::{to_json}

///|
/// Node in the visualized state-space graph snapshot.
#derive(Debug, Eq, ToJson)
pub(all) struct GraphNode {
  id : Int32
  depth : Int32
  label : String
  detail : String
  is_init : Bool
  is_violation : Bool
  is_on_trace : Bool
}

///|
pub extend GraphNode with @debug.Debug::{to_repr}

///|
pub extend GraphNode with Eq::{not_equal, equal}

///|
pub extend GraphNode with @json.ToJson::{to_json}

///|
/// Directed transition edge in the visualized state-space graph snapshot.
#derive(Debug, Eq, ToJson)
pub(all) struct GraphEdge {
  from : Int32
  to : Int32
  action : String
  is_on_trace : Bool
}

///|
pub extend GraphEdge with @debug.Debug::{to_repr}

///|
pub extend GraphEdge with Eq::{not_equal, equal}

///|
pub extend GraphEdge with @json.ToJson::{to_json}

///|
/// Full diagnostic output of a model-checking run.
#derive(Debug, Eq, ToJson)
pub(all) struct CheckResult {
  module_name : String
  status : CheckStatus
  status_text : String
  states_generated : Int32
  distinct_states : Int32
  diameter : Int32
  transitions : Int32
  symmetry_applied : Bool
  variables : Array[String]
  invariants_checked : Array[String]
  properties_checked : Array[String]
  trace : Array[TraceStep]
  lasso_loop_start : Int32?
  graph_nodes : Array[GraphNode]
  graph_edges : Array[GraphEdge]
  deadlock : DeadlockDiagnosis?
  coverage : ActionCoverage?
}

///|
pub extend CheckResult with @debug.Debug::{to_repr}

///|
pub extend CheckResult with Eq::{not_equal, equal}

///|
pub extend CheckResult with @json.ToJson::{to_json}

///|
/// Execution bounds and overrides for `check_module`.
#derive(Debug, Eq)
pub(all) struct CheckOptions {
  max_states : Int32
  max_graph_nodes : Int32
  check_deadlock : Bool?
  use_symmetry : Bool
  coverage : Bool
}

///|
pub extend CheckOptions with @debug.Debug::{to_repr}

///|
pub extend CheckOptions with Eq::{not_equal, equal}

///|
/// Construct default model-checking options.
pub fn check_options(
  max_states~ : Int32 = 200000,
  max_graph_nodes~ : Int32 = 80,
  check_deadlock~ : Bool? = None,
  use_symmetry~ : Bool = true,
  coverage~ : Bool = false,
) -> CheckOptions {
  { max_states, max_graph_nodes, check_deadlock, use_symmetry, coverage, }
}

///|
priv struct DeferredConstraint {
  expr : Expr
  scope : EvalCtx
}

///|
priv enum ActionLabel {
  Unnamed
  Named(String)
  Parameterized(String, Array[TlaVal])
}

///|
priv struct PartialState {
  vals : Array[TlaVal?]
  mut deferred : Array[DeferredConstraint]?
  action : ActionLabel
}

///|
fn PartialState::clone(self : PartialState) -> PartialState {
  {
    vals: self.vals.copy(),
    deferred: self.deferred.map(items => items.copy()),
    action: self.action,
  }
}

///|
fn PartialState::push_deferred(
  self : PartialState,
  expr : Expr,
  scope : EvalCtx,
) -> Unit {
  let pending : DeferredConstraint = { expr, scope, }
  match self.deferred {
    Some(items) => items.push(pending)
    None => self.deferred = Some([pending])
  }
}

///|
fn is_unassigned_err(err : Error) -> Bool {
  match err {
    EvalError(msg) =>
      msg.has_prefix("UNASSIGNED_VAR:") || msg.has_prefix("UNASSIGNED_PRIMED:")
    _ => false
  }
}

///|
fn collect_unchanged_vars(
  ctx : EvalCtx,
  target : Expr,
  out : Array[Int32],
  pure_value~ : Bool = false,
) -> Unit raise TlaError {
  let aliases : Set[String] = Set([])
  fn visit(expr : Expr) -> Unit raise TlaError {
    match expr {
      VarSlot(idx) => out.push(idx)
      Ident(name) => {
        if pure_value &&
          (ctx.consts.contains(name) || ctx.locals.contains(name)) {
          raise CheckError("shadowed variable-tuple operator")
        }
        match ctx.var_index.get(name) {
          Some(idx) => out.push(idx)
          None =>
            match ctx.lookup_op(name) {
              Some(op) if op.params.is_empty() => {
                if aliases.contains(name) {
                  raise CheckError(
                    "cyclic UNCHANGED variable-tuple operator '\{name}'",
                  )
                }
                aliases.insert(name)
                visit(op.body)
                aliases.remove(name)
              }
              _ =>
                raise CheckError(
                  "UNCHANGED target '\{name}' is neither a variable nor a variable-tuple operator",
                )
            }
        }
      }
      TupleLit(items) =>
        for item in items {
          visit(item)
        }
      _ => raise CheckError("unsupported expression inside UNCHANGED")
    }
  }
  visit(target)
}

///|
fn PartialState::keep_slot(
  self : PartialState,
  curr : Array[TlaVal],
  idx : Int32,
) -> Bool {
  match self.vals[idx] {
    Some(existing) => existing == curr[idx]
    None => {
      self.vals[idx] = Some(curr[idx])
      true
    }
  }
}

///|
fn PartialState::keep_unchanged(
  self : PartialState,
  ctx : EvalCtx,
  curr : Array[TlaVal],
  target : Expr,
  depth~ : Int32 = 0,
) -> Bool raise TlaError {
  if depth > 256 {
    raise CheckError("cyclic UNCHANGED variable-tuple operator")
  }
  match target {
    VarSlot(idx) => return self.keep_slot(curr, idx)
    TupleLit(items) => {
      for item in items {
        if !self.keep_unchanged(ctx, curr, item, depth=depth + 1) {
          return false
        }
      }
      return true
    }
    Ident(name) if !ctx.locals.contains(name) && !ctx.consts.contains(name) => {
      if ctx.var_index.get(name) is Some(idx) {
        return self.keep_slot(curr, idx)
      }
      if ctx.lookup_op(name) is Some(op) &&
        op.params.is_empty() &&
        (op.body is TupleLit(_) || op.body is Ident(_) || op.body is VarSlot(_)) {
        return self.keep_unchanged(ctx, curr, op.body, depth=depth + 1)
      }
    }
    _ => ()
  }
  // A derived component constrains the completed edge without assigning
  // the variables it reads. Retry after the other conjuncts have run.
  let constraint = Unary(Unchanged, target)
  expect_bool(eval_expr(ctx, constraint), "UNCHANGED") catch {
    err if is_unassigned_err(err) => {
      self.push_deferred(constraint, ctx)
      true
    }
    err => raise err
  }
}

///|
fn match_target_var(ctx : EvalCtx, expr : Expr, is_init : Bool) -> Int32? {
  if is_init {
    match expr {
      VarSlot(idx) => Some(idx)
      Ident(name) => ctx.var_index.get(name)
      _ => None
    }
  } else {
    match expr {
      NextVarSlot(idx) => Some(idx)
      Unary(Prime, VarSlot(idx)) => Some(idx)
      Unary(Prime, Ident(name)) => ctx.var_index.get(name)
      _ => None
    }
  }
}

///|
fn format_action_call(name : String, vals : Array[TlaVal]) -> String {
  if vals.is_empty() {
    return name
  }
  let sb = StringBuilder()
  sb.write_string(name)
  sb.write_char('(')
  for i = 0; i < vals.length(); i = i + 1 {
    if i > 0 {
      sb.write_string(", ")
    }
    sb.write_string(format_val(vals[i]))
  }
  sb.write_char(')')
  sb.to_string()
}

///|
priv struct StateSolver {
  var_names : Array[String]
  is_init : Bool
  top_next_name : String
  action_labels : Map[String, Array[(Array[TlaVal], String)]]?
  profile_cursor : Ref[Int32]?
}

///|
fn EvalCtx::with_partial(self : EvalCtx, ps : PartialState) -> EvalCtx {
  if self.next is Some(vals) && physical_equal(vals, ps.vals) {
    self
  } else {
    { ..self, next: Some(ps.vals), }
  }
}

///|
fn bind_action_expr(
  ctx : EvalCtx,
  op : OpDef,
  arg_exprs : Array[Expr],
) -> (EvalCtx, Expr) raise TlaError {
  let mut scope = { ..ctx, depth: ctx.depth + 1, }
  let subst : Map[String, Expr] = Map([])
  for i, e in arg_exprs {
    if ctx.state_argument(e) {
      subst[op.params[i]] = e
    } else {
      scope = scope.with_local(op.params[i], eval_expr(ctx, e))
    }
  }
  (
    scope,
    subst_instance_expr(op.body, subst, Map([]), [], Map([]), { next: 0, }),
  )
}

///|
/// Each call owns its partial state. Only branching paths copy it. A false
/// continuation result stops enumeration all the way back to the first branch.
fn StateSolver::solve(
  self : StateSolver,
  scope : EvalCtx,
  expr : Expr,
  ps : PartialState,
  emit : (PartialState) -> Bool raise TlaError,
) -> Bool raise TlaError {
  if scope.depth > 256 {
    raise EvalError("maximum state predicate recursion depth (256) exceeded")
  }
  let ctx = scope.with_partial(ps)
  match expr {
    ProfileBranch(row, body) =>
      self.solve(ctx, body, ps, next => {
        if self.profile_cursor is Some(cursor) {
          cursor.val = row
        }
        emit(next)
      })
    ConjList(items) => {
      fn visit(i : Int32, ps : PartialState) -> Bool raise TlaError {
        if i == items.length() {
          emit(ps)
        } else {
          self.solve(ctx, items[i], ps, next => visit(i + 1, next))
        }
      }
      visit(0, ps)
    }
    Bin(And, a, b) =>
      self.solve(ctx, a, ps, next => self.solve(ctx, b, next, emit))
    // A true action antecedent exposes the consequent to the solver:
    // each disjunct or existential witness can generate the same edge.
    // A false antecedent contributes exactly one unchanged partial state.
    Bin(Implies, cond, body) if !self.is_init =>
      self.solve(scope, IfThenElse(cond, body, BoolLit(true)), ps, emit)
    Bin(Compose, first, second) => {
      guard !self.is_init && ctx.curr is Some(_) else {
        raise EvalError("action composition requires a current state")
      }
      let left = { ..self, profile_cursor: None, }
      left.run({ ..ctx, next: None, depth: ctx.depth + 1, }, first, (_, mid) => {
        self.solve(
          { ..ctx, curr: Some(mid), depth: ctx.depth + 1, },
          second,
          ps.clone(),
          emit,
        )
      })
    }
    DisjList(items) => {
      for i, item in items {
        let branch = if i + 1 == items.length() { ps } else { ps.clone() }
        if !self.solve(ctx, item, branch, emit) {
          return false
        }
      }
      true
    }
    Bin(Or, a, b) =>
      self.solve(ctx, a, ps.clone(), emit) && self.solve(ctx, b, ps, emit)
    Exists(groups, body) => {
      fn visit(gi : Int32, pi : Int32, sub : EvalCtx) -> Bool raise TlaError {
        if gi == groups.length() {
          return self.solve(sub, body, ps.clone(), emit)
        }
        let g = groups[gi]
        let next_gi = if pi + 1 < g.pats.length() { gi } else { gi + 1 }
        let next_pi = if pi + 1 < g.pats.length() { pi + 1 } else { 0 }
        self.visit_domain(sub, g.domain, "quantifier domain", elem => {
          visit(next_gi, next_pi, sub.with_pat(g.pats[pi], elem))
        })
      }
      visit(0, 0, ctx)
    }
    // Once the successor is complete a universal constraint is one Boolean
    // test. Multiple true alternatives inside it do not generate more states.
    ForAll(_, _) if !self.is_init && ps.vals.iter().all(v => v is Some(_)) =>
      self.solve_atomic(ctx, expr, ps, emit)
    ForAll(groups, body) => {
      // Quantified conjunctions use the domains from the entering partial.
      let combos = expand_bound_groups(ctx, groups)
      fn visit(i : Int32, ps : PartialState) -> Bool raise TlaError {
        if i == combos.length() {
          emit(ps)
        } else {
          self.solve(ctx.with_locals(combos[i].0), body, ps, next => {
            visit(i + 1, next)
          })
        }
      }
      visit(0, ps)
    }
    LetIn(defs, body) => self.solve(ctx.with_local_ops(defs), body, ps, emit)
    LetInst(_, _, _) =>
      raise EvalError(
        "local INSTANCE requires module expansion via expand_instances",
      )
    TemporalQuant(universal, _, _) => {
      let sym = if universal { "\\AA" } else { "\\EE" }
      raise EvalError("temporal quantifier '\{sym}' is unsupported")
    }
    QualifiedCall(segments) =>
      self.solve(ctx, flatten_qualified_call(segments), ps, emit)
    IfThenElse(cond, then_e, else_e) => {
      let selected = Some(
        expect_bool(eval_expr(ctx, cond), "action IF condition"),
      ) catch {
        err if is_unassigned_err(err) => None
        err => raise err
      }
      match selected {
        Some(true) => self.solve(ctx, then_e, ps, emit)
        Some(false) => self.solve(ctx, else_e, ps, emit)
        None => {
          ps.push_deferred(expr, ctx)
          emit(ps)
        }
      }
    }
    CaseExpr(arms, other) => {
      let ectx = ctx
      for (guard_expr, body) in arms {
        if expect_bool(eval_expr(ectx, guard_expr), "action CASE guard") {
          return self.solve(ctx, body, ps, emit)
        }
      }
      match other {
        Some(body) => self.solve(ctx, body, ps, emit)
        None => raise EvalError("no CASE arm matched in action")
      }
    }
    Unary(Unchanged, target) => {
      guard ctx.curr is Some(curr) && !self.is_init else {
        raise CheckError(
          "UNCHANGED requires a current state and cannot appear in Init",
        )
      }
      !ps.keep_unchanged(ctx, curr, target) || emit(ps)
    }
    Ident(name) =>
      if !ctx.locals.contains(name) &&
        ctx.local_ops.get(name) is Some(op) &&
        op.params.is_empty() {
        self.solve({ ..ctx, depth: ctx.depth + 1, }, op.body, ps, emit)
      } else {
        match ctx.lookup_op(name) {
          Some(op) if op.params.is_empty() &&
            !ctx.locals.contains(name) &&
            !ctx.consts.contains(name) &&
            !ctx.var_index.contains(name) => {
            let labeled = if !self.is_init &&
              ps.action is Unnamed &&
              name != self.top_next_name {
              { ..ps, action: Named(name), }
            } else {
              ps
            }
            self.solve({ ..ctx, depth: ctx.depth + 1, }, op.body, labeled, emit)
          }
          _ => self.solve_atomic(ctx, expr, ps, emit)
        }
      }
    Call(name, arg_exprs) => {
      if ctx.local_ops.get_arg(name) is Some(arg) && arg.definition is Some(op) {
        let scope = { ..ctx, locals: arg.locals, local_ops: arg.local_ops, }
        let sub = scope.bind_call(ctx, op, arg_exprs)
        return self.solve(sub, op.body, ps, emit)
      }
      match ctx.lookup_op(name) {
        Some(op) => {
          if !op.operator_params.is_empty() {
            let (sub, body) = ctx.bind_higher_order(op, arg_exprs)
            return self.solve(sub, body, ps, emit)
          }
          if op.params.length() != arg_exprs.length() {
            raise EvalError(
              "operator '\{name}' expects \{op.params.length()} args, got \{arg_exprs.length()}",
            )
          }
          let ectx = ctx
          if arg_exprs.any(e => e is VarSlot(_) || e is NextVarSlot(_)) ||
            ctx.substitute_args(op, arg_exprs) {
            let (scope, body) = bind_action_expr(ctx, op, arg_exprs)
            let labeled = if !self.is_init &&
              ps.action is Unnamed &&
              name != self.top_next_name {
              { ..ps, action: Named(name), }
            } else {
              ps
            }
            return self.solve(scope, body, labeled, emit)
          }
          if !self.is_init && ps.action is Unnamed && name != self.top_next_name {
            let arg_vals = Array(capacity=arg_exprs.length())
            let mut locals = ctx.locals
            for i, arg in arg_exprs {
              let v = eval_expr(ectx, arg)
              arg_vals.push(v)
              locals = Bind(op.params[i], v, locals)
            }
            let scope = { ..ctx, locals, depth: ctx.depth + 1, }
            let labeled = { ..ps, action: Parameterized(name, arg_vals), }
            self.solve(scope, op.body, labeled, emit)
          } else {
            self.solve(ctx.bind_call(ectx, op, arg_exprs), op.body, ps, emit)
          }
        }
        None => self.solve_atomic(ctx, expr, ps, emit)
      }
    }
    _ => self.solve_atomic(ctx, expr, ps, emit)
  }
}

///|
fn StateSolver::visit_domain(
  self : StateSolver,
  ctx : EvalCtx,
  expr : Expr,
  label : String,
  emit : (TlaVal) -> Bool raise TlaError,
) -> Bool raise TlaError {
  if self.is_init {
    visit_init_domain(ctx, expr, label, emit)
  } else {
    for value in expect_set(eval_expr(ctx, expr), label) {
      if !emit(value) {
        return false
      }
    }
    true
  }
}

///|
fn StateSolver::solve_atomic(
  self : StateSolver,
  ctx : EvalCtx,
  expr : Expr,
  ps : PartialState,
  emit : (PartialState) -> Bool raise TlaError,
) -> Bool raise TlaError {
  let ectx = ctx
  fn assign(idx : Int32, rhs : Expr) -> Bool raise TlaError {
    let value = Some(eval_expr(ectx, rhs)) catch {
      err if is_unassigned_err(err) => None
      err => raise err
    }
    match value {
      Some(v) => ps.vals[idx] = Some(v)
      None => ps.push_deferred(expr, ctx)
    }
    emit(ps)
  }
  match expr {
    Bin(Eq, lhs, rhs) => {
      if match_target_var(ctx, lhs, self.is_init) is Some(idx) &&
        ps.vals[idx] is None {
        return assign(idx, rhs)
      }
      if match_target_var(ctx, rhs, self.is_init) is Some(idx) &&
        ps.vals[idx] is None {
        return assign(idx, lhs)
      }
    }
    Bin(In, lhs, domain) =>
      if match_target_var(ctx, lhs, self.is_init) is Some(idx) &&
        ps.vals[idx] is None {
        // A branch may fail with an unrelated unassigned variable. Only defer
        // failures from evaluating the domain itself, before any branch ran.
        let mut started = false
        return self.visit_domain(
          ectx,
          domain,
          "nondeterministic \\in assignment",
          elem => {
            started = true
            let next = ps.clone()
            next.vals[idx] = Some(elem)
            emit(next)
          },
        ) catch {
          err if !started && is_unassigned_err(err) => {
            ps.push_deferred(expr, ctx)
            emit(ps)
          }
          err => raise err
        }
      }
    _ => ()
  }

  let guard_result = Some(expect_bool(eval_expr(ectx, expr), "action guard")) catch {
    err if is_unassigned_err(err) => None
    err => raise err
  }
  match guard_result {
    Some(true) => emit(ps)
    Some(false) => true
    None => {
      ps.push_deferred(expr, ctx)
      emit(ps)
    }
  }
}

///|
fn StateSolver::format_label(
  self : StateSolver,
  name : String,
  args : Array[TlaVal],
) -> String {
  guard self.action_labels is Some(cache) else {
    return format_action_call(name, args)
  }
  let labels = match cache.get(name) {
    Some(items) => items
    None => {
      let items = []
      cache[name] = items
      items
    }
  }
  // Parameterized choices often repeat on every BFS layer. Keep the cache
  // bounded for actions whose arguments depend on the current state.
  for (values, label) in labels {
    if values == args {
      return label
    }
  }
  let label = format_action_call(name, args)
  if labels.length() < 16 {
    labels.push((args, label))
  }
  label
}

///|
fn StateSolver::resolve_deferred(
  self : StateSolver,
  ps : PartialState,
  round : Int32,
  emit : (PartialState) -> Bool raise TlaError,
  allow_partial~ : Bool = false,
) -> Bool raise TlaError {
  let phase = if self.is_init { "Init" } else { "Next" }
  if ps.deferred is Some(deferred) {
    if round > self.var_names.length() {
      if allow_partial {
        return emit(ps)
      }
      raise CheckError(
        "unresolved deferred constraint in \{phase}: \{@debug.to_string(deferred[0].expr)}",
      )
    }
    fn retry(i : Int32, seed : PartialState) -> Bool raise TlaError {
      if i == deferred.length() {
        self.resolve_deferred(seed, round + 1, emit, allow_partial~)
      } else {
        let d = deferred[i]
        self.solve(d.scope, d.expr, seed, next => retry(i + 1, next))
      }
    }
    return retry(0, { ..ps, deferred: None, })
  }
  emit(ps)
}

///|
fn StateSolver::finish(
  self : StateSolver,
  ps : PartialState,
  emit : (String, Array[TlaVal]) -> Bool raise TlaError,
) -> Bool raise TlaError {
  let phase = if self.is_init { "Init" } else { "Next" }
  if ps.deferred is Some(_) {
    return self.resolve_deferred(ps, 0, next => self.finish(next, emit))
  }
  let vals : Array[TlaVal] = Array(capacity=self.var_names.length())
  for i, slot in ps.vals {
    match slot {
      Some(v) => vals.push(v)
      None =>
        raise CheckError(
          "variable '\{self.var_names[i]}' was not assigned in \{phase}",
        )
    }
  }
  let label = if self.is_init {
    "Initial predicate"
  } else {
    match ps.action {
      Unnamed => "Action"
      Named(name) => name
      Parameterized(name, args) => self.format_label(name, args)
    }
  }
  emit(label, vals)
}

///|
fn StateSolver::run(
  self : StateSolver,
  ctx : EvalCtx,
  expr : Expr,
  emit : (String, Array[TlaVal]) -> Bool raise TlaError,
  action~ : ActionLabel = Unnamed,
) -> Bool raise TlaError {
  let empty = {
    vals: Array::make(self.var_names.length(), None),
    deferred: None,
    action,
  }
  self.solve(ctx, expr, empty, ps => self.finish(ps, emit))
}

///|
fn visit_action_states(
  ctx : EvalCtx,
  curr : Array[TlaVal],
  action_expr : Expr,
  var_names : Array[String],
  emit : (String, Array[TlaVal]) -> Bool raise TlaError,
  action_labels? : Map[String, Array[(Array[TlaVal], String)]],
  profile_cursor? : Ref[Int32],
) -> Unit raise TlaError {
  let top_name = match action_expr {
    Ident(n) => n
    _ => ""
  }
  let solver : StateSolver = {
    var_names,
    is_init: false,
    top_next_name: top_name,
    action_labels,
    profile_cursor,
  }
  ignore(
    solver.run(
      { ..ctx, curr: Some(curr), next: None, at_val: None, depth: 0, },
      action_expr,
      emit,
    ),
  )
}

///|
fn state_variable_names(ctx : EvalCtx) -> Array[String] {
  let names = Array::make(ctx.var_index.length(), "")
  ctx.var_index.each(fn(k, idx) { names[idx] = k })
  names
}

///|
fn eval_action_composition(
  ctx : EvalCtx,
  first : Expr,
  second : Expr,
) -> Bool raise TlaError {
  guard ctx.curr is Some(_) && ctx.next is Some(_) else {
    raise EvalError("action composition requires a current and a next state")
  }
  let solver : StateSolver = {
    var_names: state_variable_names(ctx),
    is_init: false,
    top_next_name: "",
    action_labels: None,
    profile_cursor: None,
  }
  !solver.run({ ..ctx, next: None, depth: ctx.depth + 1, }, first, (_, mid) => {
    let right = { ..ctx, curr: Some(mid), depth: ctx.depth + 1, }
    !expect_bool(eval_expr(right, second), "\\cdot right-hand action")
  })
}

///|
fn eval_action_states(
  ctx : EvalCtx,
  curr : Array[TlaVal],
  action_expr : Expr,
  var_names? : Array[String],
) -> Array[(String, Array[TlaVal])] raise TlaError {
  let names = var_names.unwrap_or_else(() => state_variable_names(ctx))
  let states : Array[(String, Array[TlaVal])] = []
  visit_action_states(ctx, curr, action_expr, names, (label, vals) => {
    states.push((label, vals))
    true
  })
  states
}

///|
priv struct FairnessClause {
  kind : FairnessKind
  vars_expr : Expr
  action_expr : Expr
  bindings : Array[(String, TlaVal)]
}

///|
priv struct ExtractedSpec {
  init_expr : Expr
  next_expr : Expr
  stutter_subscript : Expr?
  fairness : Array[FairnessClause]
  temporal_assumptions : Array[Expr]
}

///|
fn flatten_spec_conj(
  ctx : EvalCtx,
  expr : Expr,
  active : Set[String],
  out : Array[Expr],
) -> Unit raise TlaError {
  match expr {
    Bin(And, a, b) => {
      flatten_spec_conj(ctx, a, active, out)
      flatten_spec_conj(ctx, b, active, out)
    }
    ConjList(items) =>
      for item in items {
        flatten_spec_conj(ctx, item, active, out)
      }
    Ident(name) if !ctx.var_index.contains(name) && !ctx.consts.contains(name) =>
      match ctx.lookup_op(name) {
        Some(def) if def.params.is_empty() => {
          if active.contains(name) {
            raise CheckError("cyclic operator '\{name}' in SPECIFICATION")
          }
          active.insert(name)
          flatten_spec_conj(ctx, def.body, active, out)
          active.remove(name)
        }
        _ => out.push(expr)
      }
    _ => out.push(expr)
  }
}

///|
fn has_quantified_fairness(ctx : EvalCtx, expr : Expr, depth : Int32) -> Bool {
  if depth > 16 {
    return false
  }
  match expr {
    Fairness(_, _, _) => true
    ForAll(_, body) => has_quantified_fairness(ctx, body, depth + 1)
    Bin(Implies, _, body) => has_quantified_fairness(ctx, body, depth + 1)
    Bin(And, a, b) =>
      has_quantified_fairness(ctx, a, depth + 1) ||
      has_quantified_fairness(ctx, b, depth + 1)
    ConjList(xs) =>
      xs.iter().any(x => has_quantified_fairness(ctx, x, depth + 1))
    Ident(name) =>
      match ctx.lookup_op(name) {
        Some(def) if def.params.is_empty() =>
          has_quantified_fairness(ctx, def.body, depth + 1)
        _ => false
      }
    _ => false
  }
}

///|
fn collect_fairness_clauses(
  ctx : EvalCtx,
  expr : Expr,
  bindings : Array[(String, TlaVal)],
  out : Array[FairnessClause],
  depth : Int32,
) -> Unit raise TlaError {
  if depth > 16 {
    raise CheckError("fairness conjunct nesting exceeds the supported limit")
  }
  match expr {
    Fairness(kind, vars_expr, action_expr) =>
      out.push({ kind, vars_expr, action_expr, bindings, })
    Bin(And, a, b) => {
      collect_fairness_clauses(ctx, a, bindings, out, depth + 1)
      collect_fairness_clauses(ctx, b, bindings, out, depth + 1)
    }
    ConjList(items) =>
      for it in items {
        collect_fairness_clauses(ctx, it, bindings, out, depth + 1)
      }
    Bin(Implies, guard_expr, body) => {
      let guard_ctx = ctx.with_locals(bindings)
      if expect_bool(eval_expr(guard_ctx, guard_expr), "fairness guard") {
        collect_fairness_clauses(ctx, body, bindings, out, depth + 1)
      }
    }
    ForAll(groups, body) => {
      let sub_ctx = if bindings.is_empty() {
        ctx
      } else {
        ctx.with_locals(bindings)
      }
      let combos = expand_bound_groups(sub_ctx, groups)
      for combo in combos {
        let next_bindings = bindings.copy()
        for pair in combo.0 {
          next_bindings.push(pair)
        }
        collect_fairness_clauses(ctx, body, next_bindings, out, depth + 1)
      }
    }
    Ident(name) =>
      match ctx.lookup_op(name) {
        Some(d) if d.params.is_empty() =>
          collect_fairness_clauses(ctx, d.body, bindings, out, depth + 1)
        _ =>
          raise CheckError("unsupported quantified fairness operator \{name}")
      }
    _ => raise CheckError("unsupported conjunct in quantified fairness")
  }
}

///|
fn extract_spec(
  tla_mod : TlaModule,
  cfg : TlaConfig,
  ctx : EvalCtx,
) -> ExtractedSpec raise TlaError {
  match cfg.specification {
    Some(spec_name) => {
      let def = match ctx.lookup_op(spec_name) {
        Some(d) => d
        None => raise CheckError("SPECIFICATION '\{spec_name}' not found")
      }
      reject_temporal_quantifiers(ctx, def)
      let parts : Array[Expr] = []
      flatten_spec_conj(ctx, def.body, Set([]), parts)
      let init_parts : Array[Expr] = []
      let mut next_opt : (Expr, Expr)? = None
      let temporal_assumptions = []
      let fairness : Array[FairnessClause] = []
      for p in parts {
        match p {
          Unary(Always, StutterAction(act, subscript)) => {
            if next_opt is Some(_) {
              raise CheckError(
                "SPECIFICATION '\{spec_name}' has multiple [][Next]_vars conjuncts",
              )
            }
            next_opt = Some((act, subscript))
          }
          Fairness(_, _, _) => collect_fairness_clauses(ctx, p, [], fairness, 0)
          ForAll(_, _) if has_quantified_fairness(ctx, p, 0) => {
            let clauses = []
            try collect_fairness_clauses(ctx, p, [], clauses, 0) catch {
              _ => temporal_assumptions.push(p)
            } noraise {
              _ =>
                for clause in clauses {
                  fairness.push(clause)
                }
            }
          }
          Unary(Always, state) if !expr_requires_ltl_graph(ctx, state) =>
            raise CheckError(
              "SPECIFICATION '\{spec_name}' contains an unsupported temporal conjunct []P",
            )
          other =>
            if expr_contains_temporal(ctx, other, 0) {
              temporal_assumptions.push(other)
            } else {
              init_parts.push(other)
            }
        }
      }
      let init_expr = if init_parts.is_empty() {
        raise CheckError(
          "SPECIFICATION '\{spec_name}' is missing an Init predicate",
        )
      } else if init_parts.length() == 1 {
        init_parts[0]
      } else {
        ConjList(init_parts)
      }
      let (next_expr, subscript) = match next_opt {
        Some(n) => n
        None =>
          raise CheckError(
            "SPECIFICATION '\{spec_name}' is missing [][Next]_vars",
          )
      }
      // Without a finite domain for omitted variables, UNCHANGED subscript
      // denotes more than the same-state stuttering supported by the graph.
      let slots : Array[Int32] = []
      collect_unchanged_vars(ctx, subscript, slots) catch {
        CheckError(message) =>
          raise CheckError(
            "SPECIFICATION '\{spec_name}' stuttering subscript: \{message}",
          )
        err => raise err
      }
      let covered : Set[Int32] = Set(slots)
      if !tla_mod.variables
        .iter()
        .all(name => {
          match ctx.var_index.get(name) {
            Some(slot) => covered.contains(slot)
            None => false
          }
        }) {
        raise CheckError(
          "SPECIFICATION '\{spec_name}' stuttering subscript must cover all state variables",
        )
      }
      {
        init_expr,
        next_expr,
        stutter_subscript: Some(subscript),
        fairness,
        temporal_assumptions,
      }
    }
    None => {
      let init_name = match cfg.init {
        Some(n) => n
        None =>
          if tla_mod.find_def("Init") is Some(_) {
            "Init"
          } else {
            raise CheckError("no INIT or SPECIFICATION configured")
          }
      }
      let next_name = match cfg.next {
        Some(n) => n
        None =>
          if tla_mod.find_def("Next") is Some(_) {
            "Next"
          } else {
            raise CheckError("no NEXT or SPECIFICATION configured")
          }
      }
      if tla_mod.find_def(init_name) is None {
        raise CheckError("INIT operator '\{init_name}' not found in module")
      }
      if tla_mod.find_def(next_name) is None {
        raise CheckError("NEXT operator '\{next_name}' not found in module")
      }
      {
        init_expr: Ident(init_name),
        next_expr: Ident(next_name),
        stutter_subscript: None,
        fairness: [],
        temporal_assumptions: [],
      }
    }
  }
}

///|

///|
fn resolve_expr_slots(
  expr : Expr,
  var_index : Map[String, Int32],
  bound : Set[String],
) -> Expr {
  match expr {
    ProfileBranch(id, e) =>
      ProfileBranch(id, resolve_expr_slots(e, var_index, bound))
    BoolLit(_)
    | IntLit(_)
    | StrLit(_)
    | BuiltinSet(_)
    | At
    | VarSlot(_)
    | NextVarSlot(_) => expr
    Ident(name) =>
      if !bound.contains(name) {
        match var_index.get(name) {
          Some(idx) => VarSlot(idx)
          None => expr
        }
      } else {
        expr
      }
    Unary(Prime, Ident(name)) =>
      if !bound.contains(name) {
        match var_index.get(name) {
          Some(idx) => NextVarSlot(idx)
          None => expr
        }
      } else {
        expr
      }
    Call(name, args) =>
      Call(name, args.map(a => resolve_expr_slots(a, var_index, bound)))
    QualifiedCall(segments) =>
      QualifiedCall(
        segments.map(seg => {
          (seg.0, seg.1.map(a => resolve_expr_slots(a, var_index, bound)))
        }),
      )
    Lambda(params, body) =>
      Lambda(
        params,
        resolve_expr_slots(body, var_index, extend_bound(bound, params)),
      )
    Unary(op, e) => Unary(op, resolve_expr_slots(e, var_index, bound))
    Bin(op, a, b) =>
      Bin(
        op,
        resolve_expr_slots(a, var_index, bound),
        resolve_expr_slots(b, var_index, bound),
      )
    ConjList(xs) =>
      ConjList(xs.map(x => resolve_expr_slots(x, var_index, bound)))
    DisjList(xs) =>
      DisjList(xs.map(x => resolve_expr_slots(x, var_index, bound)))
    IfThenElse(c, t, e) =>
      IfThenElse(
        resolve_expr_slots(c, var_index, bound),
        resolve_expr_slots(t, var_index, bound),
        resolve_expr_slots(e, var_index, bound),
      )
    CaseExpr(arms, oth) =>
      CaseExpr(
        arms.map(p => {
          (
            resolve_expr_slots(p.0, var_index, bound),
            resolve_expr_slots(p.1, var_index, bound),
          )
        }),
        match oth {
          Some(o) => Some(resolve_expr_slots(o, var_index, bound))
          None => None
        },
      )
    LetIn(defs, body) => {
      let names : Array[String] = defs.map(d => d.name)
      let nb = extend_bound(bound, names)
      LetIn(
        defs.map(d => {
          let db = extend_bound(nb, d.params)
          { ..d, body: resolve_expr_slots(d.body, var_index, db), }
        }),
        resolve_expr_slots(body, var_index, nb),
      )
    }
    LetInst(insts, defs, body) => {
      let names : Array[String] = defs.map(d => d.name)
      let nb = extend_bound(bound, names)
      LetInst(
        insts.map(inst => {
          let ib = extend_bound(nb, inst.params)
          {
            ..inst,
            subst: inst.subst.map(pair => {
              (pair.0, resolve_expr_slots(pair.1, var_index, ib))
            }),
          }
        }),
        defs.map(d => {
          let db = extend_bound(nb, d.params)
          { ..d, body: resolve_expr_slots(d.body, var_index, db), }
        }),
        resolve_expr_slots(body, var_index, nb),
      )
    }
    TemporalQuant(universal, vars, body) =>
      TemporalQuant(
        universal,
        vars,
        resolve_expr_slots(body, var_index, extend_bound(bound, vars)),
      )
    ForAll(gs, body) => {
      let nb : Set[String] = Set([])
      for k in bound {
        nb.insert(k)
      }
      let ngs : Array[BoundGroup] = []
      for g in gs {
        ngs.push({
          pats: g.pats,
          domain: resolve_expr_slots(g.domain, var_index, nb),
        })
        for pat in g.pats {
          bound_pat_names(pat, nb)
        }
      }
      ForAll(ngs, resolve_expr_slots(body, var_index, nb))
    }
    Exists(gs, body) => {
      let nb : Set[String] = Set([])
      for k in bound {
        nb.insert(k)
      }
      let ngs : Array[BoundGroup] = []
      for g in gs {
        ngs.push({
          pats: g.pats,
          domain: resolve_expr_slots(g.domain, var_index, nb),
        })
        for pat in g.pats {
          bound_pat_names(pat, nb)
        }
      }
      Exists(ngs, resolve_expr_slots(body, var_index, nb))
    }
    Choose(pat, dom, body) => {
      let nd = resolve_expr_slots(dom, var_index, bound)
      let nb : Set[String] = Set([])
      for k in bound {
        nb.insert(k)
      }
      bound_pat_names(pat, nb)
      Choose(pat, nd, resolve_expr_slots(body, var_index, nb))
    }
    SetEnum(xs) => SetEnum(xs.map(x => resolve_expr_slots(x, var_index, bound)))
    SetFilter(pat, dom, body) => {
      let nd = resolve_expr_slots(dom, var_index, bound)
      let nb : Set[String] = Set([])
      for k in bound {
        nb.insert(k)
      }
      bound_pat_names(pat, nb)
      SetFilter(pat, nd, resolve_expr_slots(body, var_index, nb))
    }
    SetMap(body, gs) => {
      let nb : Set[String] = Set([])
      for k in bound {
        nb.insert(k)
      }
      let ngs : Array[BoundGroup] = []
      for g in gs {
        ngs.push({
          pats: g.pats,
          domain: resolve_expr_slots(g.domain, var_index, nb),
        })
        for pat in g.pats {
          bound_pat_names(pat, nb)
        }
      }
      SetMap(resolve_expr_slots(body, var_index, nb), ngs)
    }
    TupleLit(xs) =>
      TupleLit(xs.map(x => resolve_expr_slots(x, var_index, bound)))
    RecordLit(fs) =>
      RecordLit(fs.map(p => (p.0, resolve_expr_slots(p.1, var_index, bound))))
    RecordSet(fs) =>
      RecordSet(fs.map(p => (p.0, resolve_expr_slots(p.1, var_index, bound))))
    FuncDef(gs, body) => {
      let nb : Set[String] = Set([])
      for k in bound {
        nb.insert(k)
      }
      let ngs : Array[BoundGroup] = []
      for g in gs {
        ngs.push({
          pats: g.pats,
          domain: resolve_expr_slots(g.domain, var_index, nb),
        })
        for pat in g.pats {
          bound_pat_names(pat, nb)
        }
      }
      FuncDef(ngs, resolve_expr_slots(body, var_index, nb))
    }
    FuncSet(d, c) =>
      FuncSet(
        resolve_expr_slots(d, var_index, bound),
        resolve_expr_slots(c, var_index, bound),
      )
    FuncApply(f, args) =>
      FuncApply(
        resolve_expr_slots(f, var_index, bound),
        args.map(a => resolve_expr_slots(a, var_index, bound)),
      )
    RecordField(r, fld) =>
      RecordField(resolve_expr_slots(r, var_index, bound), fld)
    Except(base, clauses) =>
      Except(
        resolve_expr_slots(base, var_index, bound),
        clauses.map(cl => {
          path: cl.path.map(st => {
            match st {
              Index(xs) =>
                Index(xs.map(x => resolve_expr_slots(x, var_index, bound)))
              Field(f) => Field(f)
            }
          }),
          value: resolve_expr_slots(cl.value, var_index, bound),
        }),
      )
    StutterAction(a, v) =>
      StutterAction(
        resolve_expr_slots(a, var_index, bound),
        resolve_expr_slots(v, var_index, bound),
      )
    Fairness(k, v, a) =>
      Fairness(
        k,
        resolve_expr_slots(v, var_index, bound),
        resolve_expr_slots(a, var_index, bound),
      )
  }
}

///|
fn build_eval_ctx(
  tla_mod : TlaModule,
  cfg : TlaConfig,
  trace_params~ : Array[(String, TlaVal)] = [],
) -> EvalCtx raise TlaError {
  let var_index : Map[String, Int32] = Map([])
  for i = 0; i < tla_mod.variables.length(); i = i + 1 {
    var_index.set(tla_mod.variables[i], i)
  }
  let defs : Map[String, OpDef] = Map([])
  for c in tla_mod.constants {
    if var_index.contains(c) {
      raise CheckError(
        "symbol '\{c}' is declared as both a constant and a variable",
      )
    }
  }
  for d in tla_mod.defs {
    if defs.contains(d.name) ||
      var_index.contains(d.name) ||
      tla_mod.constants.contains(d.name) {
      raise CheckError(
        "duplicate declaration of '\{d.name}' in '\{tla_mod.name}'",
      )
    }
    let bound : Set[String] = Set([])
    for p in d.params {
      bound.insert(p)
    }
    let resolved_body = resolve_expr_slots(d.body, var_index, bound)
    defs.set(d.name, { ..d, body: resolved_body, })
  }
  for ov in cfg.overrides {
    if !tla_mod.constants.contains(ov.0) &&
      !defs.contains(ov.0) &&
      ov.0 != "Nat" &&
      ov.0 != "Int" &&
      ov.0 != "Seq" {
      raise CfgError(
        "override of undeclared or built-in operator '\{ov.0}' is unsupported",
      )
    }
    match defs.get(ov.1) {
      Some(target_def) => defs.set(ov.0, target_def)
      None => raise CfgError("override target '\{ov.1}' not found in module")
    }
  }
  for (name, arity) in tla_mod.operator_constants {
    guard defs.get(name) is Some(def) && def.params.length() == arity else {
      raise CfgError(
        "CONSTANT operator '\{name}' requires a .cfg override with arity \{arity}",
      )
    }
  }
  let consts : Map[String, TlaVal] = Map([])
  for pair in cfg.constants {
    consts.set(pair.0, cfg_value_to_val(pair.1))
  }
  for (name, value) in trace_params {
    guard tla_mod.constants.contains(name) && !defs.contains(name) else {
      raise CfgError(
        "ITF parameter '\{name}' must name a value constant without an operator override",
      )
    }
    if consts.get(name) is Some(configured) && configured != value {
      raise CfgError("ITF parameter '\{name}' conflicts with CONSTANT in .cfg")
    }
    consts[name] = value
  }
  for c in tla_mod.constants {
    if !consts.contains(c) && !defs.contains(c) {
      raise CfgError("CONSTANT '\{c}' is not assigned in .cfg")
    }
  }
  let base_ctx : EvalCtx = {
    defs,
    action_params: Set([]),
    consts,
    var_index,
    curr: None,
    next: None,
    locals: Empty,
    local_ops: EmptyOps,
    at_val: None,
    final_stats: None,
    edge_cache: None,
    depth: 0,
  }
  // Compute once per module, including operators that prime an argument
  // indirectly through another definition or an inner ENABLED action.
  for _, op in defs {
    if !op.params.is_empty() &&
      expr_reads_next(base_ctx, op.body, active=Set([op.name])) {
      base_ctx.action_params.insert(op.name)
    }
  }
  // Pre-evaluate constant 0-arg value definitions (e.g. Quorum, Ballot, Procs) once at startup
  for d in tla_mod.defs {
    if d.params.is_empty() && !consts.contains(d.name) {
      match defs.get(d.name) {
        Some(rd) => {
          let val_opt : TlaVal? = Some(eval_expr(base_ctx, rd.body)) catch {
            _ => None
          }
          match val_opt {
            Some(v) =>
              match v {
                Bool(_) => ()
                _ => consts.set(d.name, v)
              }
            None => ()
          }
        }
        None => ()
      }
    }
  }
  base_ctx
}

///|
fn eval_state_pred(
  ctx : EvalCtx,
  state : Array[TlaVal],
  expr : Expr,
  label : String,
) -> Bool raise TlaError {
  let sctx : EvalCtx = {
    defs: ctx.defs,
    action_params: ctx.action_params,
    consts: ctx.consts,
    var_index: ctx.var_index,
    curr: Some(state),
    next: None,
    locals: Empty,
    local_ops: EmptyOps,
    at_val: None,
    final_stats: None,
    edge_cache: None,
    depth: 0,
  }
  expect_bool(eval_expr(sctx, expr), label)
}

///|
priv enum InvariantCheck {
  InvariantExpr(String, Expr)
  InvariantPredicate(String, SearchPredicate)
  InvariantRanges(String, Array[(Int32, Int64, Int64)])
}

///|
fn prepare_invariant(ctx : EvalCtx, name : String) -> InvariantCheck {
  let expr = match ctx.lookup_op(name) {
    Some(op) if op.params.is_empty() && !ctx.consts.contains(name) => op.body
    _ => Ident(name)
  }
  let ranges = []
  fn collect(expr : Expr) -> Bool {
    match expr {
      Bin(And, left, right) => collect(left) && collect(right)
      ConjList(items) => items.all(collect)
      Bin(In, VarSlot(slot), Bin(Range, low, high)) => {
        let bounds = (eval_expr(ctx, low), eval_expr(ctx, high)) catch {
          _ => return false
        }
        guard bounds is (Int(low), Int(high)) else { return false }
        ranges.push((slot, low, high))
        true
      }
      _ => false
    }
  }
  if collect(expr) && !ranges.is_empty() {
    InvariantRanges(name, ranges)
  } else if compile_search_predicate(ctx, expr, "INVARIANT", { val: 512, })
    is Some(predicate) {
    InvariantPredicate(name, predicate)
  } else if expr is ConjList(items) {
    // A state-dependent sibling need not force reconstruction and sorting of
    // every static record type. Preserve source order and lazy conjunction.
    let budget : Ref[Int32] = { val: 512, }
    let checks : Array[SearchPredicate] = []
    let mut compiled = false
    for item in items {
      if item is Bin(In, VarSlot(slot), ty) &&
        search_membership(ctx, ty, budget) is Some(accepts) {
        checks.push(state => accepts(state[slot]))
        compiled = true
      } else {
        checks.push(state => {
          expect_bool(eval_expr({ ..ctx, curr: Some(state), }, item), "/\\")
        })
      }
    }
    if compiled {
      InvariantPredicate(name, state => {
        for check in checks {
          if !check(state) {
            return false
          }
        }
        true
      })
    } else {
      InvariantExpr(name, expr)
    }
  } else {
    InvariantExpr(name, expr)
  }
}

///|
fn check_invariants_on_state(
  ctx : EvalCtx,
  state : Array[TlaVal],
  invariants : Array[InvariantCheck],
) -> String? raise TlaError {
  for invariant in invariants {
    match invariant {
      InvariantRanges(name, ranges) =>
        for (slot, low, high) in ranges {
          if !(state[slot] is Int(value) && low <= value && value <= high) {
            return Some(name)
          }
        }
      InvariantPredicate(name, predicate) =>
        if !predicate(state) {
          return Some(name)
        }
      InvariantExpr(name, expr) =>
        match eval_expr({ ..ctx, curr: Some(state), }, expr) {
          Bool(true) => ()
          Bool(false) => return Some(name)
          _ => raise EvalError("invariant \{name} must evaluate to a boolean")
        }
    }
  }
  None
}

///|
fn check_state_safety(
  ctx : EvalCtx,
  state : Array[TlaVal],
  properties : Array[(String, Expr)],
) -> String? raise TlaError {
  for (name, expr) in properties {
    if !eval_state_pred(ctx, state, expr, name) {
      return Some(name)
    }
  }
  None
}

///|
fn check_step_safety(
  ctx : EvalCtx,
  curr : Array[TlaVal],
  next : Array[TlaVal],
  properties : Array[(String, Expr, Expr)],
) -> String? raise TlaError {
  if properties.is_empty() {
    return None
  }
  let scope = { ..ctx, curr: Some(curr), next: Some(next.map(v => Some(v))), }
  for (name, action, subscript) in properties {
    let before = eval_vars_val(ctx, curr, subscript)
    let after = eval_vars_val(ctx, next, subscript)
    if before != after && !expect_bool(eval_expr(scope, action), name) {
      return Some(name)
    }
  }
  None
}

///|
priv struct StoredState {
  vals : Array[TlaVal]
  depth : Int32
  parent : Int32
  action : String
  is_init : Bool
}

///|
fn build_trace_from_ids(
  var_names : Array[String],
  states : Array[StoredState],
  ids_and_actions : Array[(Int32, String)],
) -> Array[TraceStep] {
  build_trace(var_names, id => states[id].vals, ids_and_actions)
}

///|
fn build_trace(
  var_names : Array[String],
  get_values : (Int32) -> Array[TlaVal],
  ids_and_actions : Array[(Int32, String)],
) -> Array[TraceStep] {
  let steps : Array[TraceStep] = []
  for idx = 0; idx < ids_and_actions.length(); idx = idx + 1 {
    let (sid, act) = ids_and_actions[idx]
    let vals = get_values(sid)
    let bindings : Array[VarBinding] = []
    let diffs : Array[VarDiff] = []
    for v = 0; v < var_names.length(); v = v + 1 {
      let cur_str = format_val(vals[v])
      bindings.push({ name: var_names[v], value: cur_str, })
      if idx > 0 {
        let prev_vals = get_values(ids_and_actions[idx - 1].0)
        if prev_vals[v] != vals[v] {
          diffs.push({
            name: var_names[v],
            before: format_val(prev_vals[v]),
            after: cur_str,
          })
        }
      }
    }
    steps.push({
      step: idx + 1,
      action: act,
      state_id: sid,
      bindings,
      diffs,
      values: vals,
    })
  }
  steps
}

///|
fn alias_bindings(
  ctx : EvalCtx,
  trace_alias : Expr,
  state : Array[TlaVal],
  successor : Array[TlaVal],
) -> Array[VarBinding] raise TlaError {
  let applied = eval_expr(
    {
      ..ctx,
      curr: Some(state),
      next: Some(successor.map(value => Some(value))),
    },
    trace_alias,
  )
  guard applied is Func(fields) else {
    raise EvalError("ALIAS must evaluate to a record")
  }
  fields.map(field => {
    guard field.0 is Str(name) else {
      raise EvalError("ALIAS must evaluate to a record with string field names")
    }
    { name, value: format_val(field.1), }
  })
}

///|
fn diff_bindings(
  before : Array[VarBinding],
  after : Array[VarBinding],
) -> Array[VarDiff] {
  let old : Map[String, String] = Map([])
  for binding in before {
    old[binding.name] = binding.value
  }
  let diffs = []
  for binding in after {
    let value = old.get(binding.name).unwrap_or("<absent>")
    if value != binding.value {
      diffs.push({ name: binding.name, before: value, after: binding.value, })
    }
    old.remove(binding.name)
  }
  for binding in before {
    if old.contains(binding.name) {
      diffs.push({
        name: binding.name,
        before: binding.value,
        after: "<absent>",
      })
    }
  }
  diffs
}

///|
fn render_alias_trace(
  ctx : EvalCtx,
  trace_alias : Expr,
  trace : Array[TraceStep],
  state_at : (Int32) -> Array[TlaVal],
  loop_start : Int32?,
) -> Array[TraceStep] raise TlaError {
  let mut previous = []
  let rendered : Array[TraceStep] = []
  for i, step in trace {
    let values = state_at(step.state_id)
    let bindings = if i + 1 < trace.length() {
      alias_bindings(ctx, trace_alias, values, state_at(trace[i + 1].state_id))
    } else if loop_start is Some(anchor) {
      rendered[anchor - 1].bindings
    } else {
      alias_bindings(ctx, trace_alias, values, values)
    }
    let diffs = if i == 0 { [] } else { diff_bindings(previous, bindings) }
    rendered.push({ ..step, bindings, diffs, })
    previous = bindings
  }
  rendered
}

///|
fn replay_lasso(
  ctx : EvalCtx,
  spec : ExtractedSpec,
  states : Array[StoredState],
  trace : Array[TraceStep],
  loop_start : Int32,
  view : Expr?,
  constraints : Array[Expr],
  action_constraints : Array[Expr],
) -> Unit raise TlaError {
  let anchor = loop_start - 1
  if anchor < 0 ||
    anchor >= trace.length() - 1 ||
    trace[anchor].state_id != trace[trace.length() - 1].state_id {
    raise CheckError("internal error: liveness trace does not close its loop")
  }
  for i in 1..<trace.length() {
    let before = states[trace[i - 1].state_id].vals
    let after = states[trace[i].state_id].vals
    let action = trace[i].action
    if action == "Stuttering" || action == "Stutter" {
      if before == after {
        match spec.stutter_subscript {
          Some(subscript) => {
            let old = eval_vars_val(ctx, before, subscript)
            let new = eval_vars_val(ctx, after, subscript)
            if old == new {
              continue
            }
          }
          None => continue
        }
      }
    }
    let successors = eval_action_states(ctx, before, spec.next_expr)
    let mut matches = false
    for (label, candidate) in successors {
      if label != action {
        continue
      }
      let same_target = match view {
        Some(projection) =>
          eval_vars_val(ctx, candidate, projection) ==
          eval_vars_val(ctx, after, projection)
        None => candidate == after
      }
      if same_target &&
        constraints_hold(ctx, candidate, constraints) &&
        action_constraints_hold(ctx, before, candidate, action_constraints) {
        matches = true
        break
      }
    }
    if !matches {
      raise CheckError(
        "internal error: liveness trace step \{i + 1} is not an allowed action",
      )
    }
  }
}

///|
fn reconstruct_bfs_trace(
  var_names : Array[String],
  states : Array[StoredState],
  end_id : Int32,
  last_step? : (Int32, String),
) -> Array[TraceStep] {
  let rev : Array[(Int32, String)] = []
  let mut cur = end_id
  while cur >= 0 {
    rev.push((cur, states[cur].action))
    cur = states[cur].parent
  }
  let forward : Array[(Int32, String)] = []
  for i = rev.length() - 1; i >= 0; i = i - 1 {
    forward.push(rev[i])
  }
  if last_step is Some(step) {
    forward.push(step)
  }
  build_trace_from_ids(var_names, states, forward)
}

///|
fn summarize_state_short(
  var_names : Array[String],
  vals : Array[TlaVal],
) -> String {
  let sb = StringBuilder()
  for i = 0; i < var_names.length(); i = i + 1 {
    if i > 0 {
      sb.write_string(", ")
    }
    sb.write_string(var_names[i])
    sb.write_char('=')
    sb.write_string(format_val(vals[i]))
    if sb.to_string().length() > 38 && i + 1 < var_names.length() {
      sb.write_string(", ...")
      break
    }
  }
  sb.to_string()
}

///|
fn summarize_state_full(
  var_names : Array[String],
  vals : Array[TlaVal],
) -> String {
  let sb = StringBuilder()
  for i = 0; i < var_names.length(); i = i + 1 {
    if i > 0 {
      sb.write_string("\n")
    }
    sb.write_string(var_names[i])
    sb.write_string(" = ")
    sb.write_string(format_val(vals[i]))
  }
  sb.to_string()
}

///|
fn build_graph_snapshot(
  var_names : Array[String],
  state_count : Int32,
  get_state : (Int32) -> StoredState,
  get_edges : (Int32) -> Array[(Int32, String)] raise TlaError,
  trace : Array[TraceStep],
  violation_id : Int32?,
  max_nodes : Int32,
) -> (Array[GraphNode], Array[GraphEdge]) raise TlaError {
  let trace_set : Map[Int32, Bool] = Map([])
  let trace_edges : Map[(Int32, Int32), Bool] = Map([])
  for i = 0; i < trace.length(); i = i + 1 {
    trace_set.set(trace[i].state_id, true)
    if i + 1 < trace.length() {
      trace_edges.set((trace[i].state_id, trace[i + 1].state_id), true)
    }
  }
  let keep : Map[Int32, Bool] = Map([])
  let keep_order : Array[Int32] = []
  fn add_keep(id : Int32) -> Unit {
    if !keep.contains(id) {
      keep.set(id, true)
      keep_order.push(id)
    }
  }
  // Always keep every trace state first
  for step in trace {
    add_keep(step.state_id)
  }
  // Fill remaining slots in BFS order
  for i = 0; i < state_count; i = i + 1 {
    if keep_order.length() >= max_nodes {
      break
    }
    add_keep(i)
  }
  keep_order.sort()

  let nodes : Array[GraphNode] = []
  for id in keep_order {
    let st = get_state(id)
    let is_viol = match violation_id {
      Some(vid) => vid == id
      None => false
    }
    nodes.push({
      id,
      depth: st.depth,
      label: summarize_state_short(var_names, st.vals),
      detail: summarize_state_full(var_names, st.vals),
      is_init: st.is_init,
      is_violation: is_viol,
      is_on_trace: trace_set.contains(id),
    })
  }

  let edges : Array[GraphEdge] = []
  let seen_edge : Map[(Int32, Int32), Bool] = Map([])
  for from in keep_order {
    for pair in get_edges(from) {
      let to = pair.0
      let act = pair.1
      if keep.contains(to) && !seen_edge.contains((from, to)) {
        seen_edge.set((from, to), true)
        edges.push({
          from,
          to,
          action: act,
          is_on_trace: trace_edges.contains((from, to)),
        })
      }
    }
  }
  (nodes, edges)
}

///|
fn status_summary_text(status : CheckStatus) -> String {
  match status {
    Ok => "No errors found (all invariants and properties satisfied)"
    InvariantViolation(inv) => "Invariant \{inv} is violated"
    Deadlock => "Deadlock reached (no enabled Next transition)"
    LivenessViolation(prop) => "Temporal property \{prop} is violated"
    PostconditionViolation(name) => "Postcondition \{name} is violated"
    StateLimitReached(lim) => "State limit reached (\{lim})"
  }
}

///|
fn check_extends(tla_mod : TlaModule) -> Unit raise TlaError {
  for name in tla_mod.extends {
    if !is_standard_module(name) {
      raise CheckError(
        "unsupported EXTENDS module '\{name}' in '\{tla_mod.name}' (supply the module source)",
      )
    }
  }
}

///|
fn config_operator(
  ctx : EvalCtx,
  directive : String,
  name : String,
) -> Expr raise TlaError {
  guard ctx.lookup_op(name) is Some(op) && op.params.is_empty() else {
    raise CfgError("\{directive} '\{name}' must name a zero-argument operator")
  }
  Ident(name)
}

///|
fn constraints_hold(
  ctx : EvalCtx,
  state : Array[TlaVal],
  constraints : Array[Expr],
) -> Bool raise TlaError {
  for e in constraints {
    if !eval_state_pred(ctx, state, e, "CONSTRAINT") {
      return false
    }
  }
  true
}

///|
fn action_constraints_hold(
  ctx : EvalCtx,
  curr : Array[TlaVal],
  next : Array[TlaVal],
  constraints : Array[Expr],
) -> Bool raise TlaError {
  if constraints.is_empty() {
    return true
  }
  let act_ctx = { ..ctx, curr: Some(curr), next: Some(next.map(v => Some(v))), }
  for e in constraints {
    if !expect_bool(eval_expr(act_ctx, e), "ACTION_CONSTRAINT") {
      return false
    }
  }
  true
}

///|
fn model_fingerprint(
  ctx : EvalCtx,
  state : Array[TlaVal],
  sym_spec : SymmetrySpec,
  view : Expr?,
  previous? : StateFingerprints,
) -> (UInt64, UInt64) raise TlaError {
  let canonical = if sym_spec.groups.is_empty() {
    state
  } else {
    canonicalize_state(sym_spec, state)
  }
  match view {
    Some(e) => fingerprint_val(eval_expr({ ..ctx, curr: Some(canonical), }, e))
    None => search_fingerprint(canonical, previous)
  }
}

///|
/// Run explicit-state BFS safety, deadlock, and SCC liveness checking
/// on a parsed `TlaModule` and `TlaConfig`.
pub fn check_module(
  tla_mod : TlaModule,
  cfg : TlaConfig,
  options~ : CheckOptions = check_options(),
  origins? : PlusCalSourceMap,
) -> CheckResult raise TlaError {
  check_extends(tla_mod)
  if tla_mod.variables.is_empty() {
    raise CheckError("module '\{tla_mod.name}' declares no VARIABLES")
  }
  let ctx = build_eval_ctx(tla_mod, cfg)
  for assume_e in tla_mod.assumes {
    let ok = expect_bool(eval_expr(ctx, assume_e), "ASSUME")
    if !ok {
      raise CheckError("module ASSUME predicate evaluated to FALSE")
    }
  }
  for inv in cfg.invariants {
    if ctx.lookup_op(inv) is None {
      raise CheckError("INVARIANT '\{inv}' not found in module")
    }
  }
  let invariants = cfg.invariants.map(name => prepare_invariant(ctx, name))
  for prop in cfg.properties {
    if ctx.lookup_op(prop) is None {
      raise CheckError("PROPERTY '\{prop}' not found in module")
    }
  }

  let constraints = cfg.constraints.map(name => {
    config_operator(ctx, "CONSTRAINT", name)
  })
  let action_constraints = cfg.action_constraints.map(name => {
    config_operator(ctx, "ACTION_CONSTRAINT", name)
  })
  let view = match cfg.view {
    Some(name) => Some(config_operator(ctx, "VIEW", name))
    None => None
  }
  let trace_alias = cfg.trace_alias.map(name => {
    config_operator(ctx, "ALIAS", name)
  })
  let postcondition = cfg.postcondition.map(name => {
    (name, config_operator(ctx, "POSTCONDITION", name))
  })
  let init_properties : Array[(String, Expr)] = []
  let state_properties : Array[(String, Expr)] = []
  let step_properties : Array[(String, Expr, Expr)] = []
  for name in cfg.properties {
    if ctx.lookup_op(name) is Some(def) {
      reject_temporal_quantifiers(ctx, def)
    }
  }
  let graph_properties : Array[String] = []
  if constraints.is_empty() && action_constraints.is_empty() && view is None {
    for name in cfg.properties {
      graph_properties.push(name)
    }
  } else {
    // Check implied safety predicates at the candidate, including excluded
    // candidates and concrete edges that share a fingerprint under VIEW.
    for name in cfg.properties {
      let mut body = config_operator(ctx, "PROPERTY", name)
      let seen : Set[String] = Set([])
      while body is Ident(target) &&
            !seen.contains(target) &&
            ctx.lookup_op(target) is Some(op) &&
            op.params.is_empty() {
        seen.insert(target)
        body = op.body
      }
      match body {
        Unary(Always, StutterAction(action, subscript)) =>
          step_properties.push((name, action, subscript))
        Unary(Always, state) if !expr_contains_temporal(ctx, state, 0) &&
          !expr_reads_next(ctx, state) => state_properties.push((name, state))
        _ if !expr_contains_temporal(ctx, body, 0) &&
          !expr_reads_next(ctx, body) => init_properties.push((name, body))
        _ => graph_properties.push(name)
      }
    }
  }
  let spec = extract_spec(tla_mod, cfg, ctx)
  // An orbit quotient does not preserve the concrete edges needed by fairness.
  let sym_spec = if options.use_symmetry && cfg.properties.is_empty() {
    extract_symmetry_spec(ctx, cfg.symmetry)
  } else {
    empty_symmetry_spec()
  }
  let symmetry_applied = !sym_spec.groups.is_empty()
  let check_deadlock = match options.check_deadlock {
    Some(b) => b
    None => cfg.check_deadlock
  }

  let view_targets : Map[(Int32, Int32), Array[TlaVal]]? = if view is Some(_) &&
    !graph_properties.is_empty() {
    Some(Map([]))
  } else {
    None
  }
  let storage : SearchStorage = {
    compact: graph_properties.is_empty(),
    prefix: options.max_graph_nodes,
    states: [],
    adj: LiveGraph::new(),
    values: [],
    parents: [],
    ordinals: [],
    depths: [],
    replayed: Map([]),
  }
  let fp_to_id = SearchIndex::new()
  let profile : CoverageTracker? = if options.coverage {
    Some({ origins, rows: [], cursor: { val: -1, }, })
  } else {
    None
  }
  let (init_ctx, init_expr) = profile_expression(
    profile,
    ctx,
    spec.init_expr,
    "Init",
  )
  let (next_ctx, next_expr) = profile_expression(
    profile,
    ctx,
    spec.next_expr,
    "Next",
  )
  let profile_cursor = profile.map(p => p.cursor)
  let tracking : FairBranches? = if !storage.compact &&
    profile is None &&
    view is None &&
    !symmetry_applied &&
    constraints.is_empty() &&
    action_constraints.is_empty() &&
    spec.fairness.any(fc => fc.action_expr != next_expr) {
    Some({
      expected: spec.fairness.map(fc => {
        (fc.action_expr, ctx.with_locals(fc.bindings).locals)
      }),
      ranges: Map([]),
      edges: [],
      current: 0,
    })
  } else {
    None
  }
  let plan = prepare_search_actions(
    next_ctx,
    next_expr,
    tla_mod.variables.length(),
    compile_guards=profile is None,
    branches?=tracking,
  )
  // Discard any partial matches when planning fell back to the solver.
  let branches = tracking.filter(b => plan is Some(_) && !b.ranges.is_empty())
  let mut states_generated = 0
  let mut transitions = 0
  let mut max_depth = 0
  let mut status : CheckStatus = Ok
  let mut violation_id : Int32? = None
  let mut excluded_violation : StoredState? = None

  // Seed the graph as Init yields candidates, before allocating any further
  // branches. Raw candidates consume the budget even if symmetry merges them.
  let init_solver : StateSolver = {
    var_names: tla_mod.variables,
    is_init: true,
    top_next_name: "",
    action_labels: None,
    profile_cursor,
  }
  fn accept_init(_ : String, init_vals : Array[TlaVal]) -> Bool raise TlaError {
    if states_generated >= options.max_states {
      status = StateLimitReached(options.max_states)
      return false
    }
    states_generated += 1
    let in_model = constraints_hold(ctx, init_vals, constraints)
    let initial : StoredState = {
      vals: init_vals,
      depth: 0,
      parent: -1,
      action: "Initial predicate",
      is_init: true,
    }
    if in_model {
      let fp = model_fingerprint(ctx, init_vals, sym_spec, view)
      let slot = fp_to_id.bucket(fp.0, fp.1)
      if fp_to_id.ids[slot] != 0 {
        return true
      }
      fp_to_id.insert(slot, fp, storage.size())
      storage.push(initial, states_generated)
    }
    if check_invariants_on_state(ctx, init_vals, invariants) is Some(inv) {
      status = InvariantViolation(inv)
    } else if check_state_safety(ctx, init_vals, state_properties) is Some(prop) {
      status = LivenessViolation(prop)
    } else if check_state_safety(ctx, init_vals, init_properties) is Some(prop) {
      status = LivenessViolation(prop)
    }
    if status == Ok {
      return true
    }
    if in_model {
      violation_id = Some(storage.size() - 1)
    } else {
      excluded_violation = Some(initial)
    }
    false
  }
  let emit_init = match profile {
    Some(p) =>
      (label, vals) => {
        let generated = states_generated
        let distinct = storage.size()
        let keep_going = accept_init(label, vals)
        if states_generated != generated {
          p.record(0, storage.size() - distinct)
        }
        keep_going
      }
    None => accept_init
  }
  ignore(init_solver.run(init_ctx, init_expr, emit_init))
  if states_generated == 0 && status == Ok {
    raise CheckError("Init predicate produced 0 initial states")
  }

  // Breadth-first state-space exploration
  let action_labels : Map[String, Array[(Array[TlaVal], String)]] = Map([])
  let memo : ComponentMemo? = if storage.compact &&
    !symmetry_applied &&
    view is None &&
    storage.size() > 0 &&
    storage.values_at(0).any(v => v is Func(_)) {
    Some({ slots: FixedArray::make(1024, None), })
  } else {
    None
  }
  let mut head = 0
  let mut ordinal = 0
  while status == Ok && head < storage.size() {
    let cur_id = head
    head += 1
    let cur_vals = storage.values_at(cur_id)
    let depth = storage.depth_at(cur_id) + 1
    if storage.compact && cur_id >= storage.prefix {
      storage.values[cur_id] = None
    }
    let previous = if symmetry_applied || view is Some(_) {
      None
    } else {
      cache_state_components(cur_vals, memo?)
    }
    let mut has_successor = false
    ordinal = 0
    fn accept_next(
      act : String,
      next_vals : Array[TlaVal],
    ) -> Bool raise TlaError {
      if branches is Some(b) {
        b.edges.push(b.current)
      }
      has_successor = true
      ordinal += 1
      states_generated += 1
      transitions += 1
      let in_model = constraints_hold(ctx, next_vals, constraints) &&
        action_constraints_hold(ctx, cur_vals, next_vals, action_constraints)
      let mut newly_stored : Int32? = None
      let mut seen = false
      if in_model {
        let fp = model_fingerprint(ctx, next_vals, sym_spec, view, previous?)
        let slot = fp_to_id.bucket(fp.0, fp.1)
        let entry = fp_to_id.ids[slot]
        if entry != 0 {
          if view_targets is Some(targets) &&
            storage.states[entry - 1].vals != next_vals {
            targets[(cur_id, storage.adj.degree(cur_id))] = next_vals
          }
          storage.record_edge(cur_id, entry - 1, act)
          if step_properties.is_empty() {
            return true
          }
          seen = true
        } else {
          if storage.size() >= options.max_states {
            status = StateLimitReached(options.max_states)
            return false
          }
          let id = storage.size()
          if depth > max_depth {
            max_depth = depth
          }
          fp_to_id.insert(slot, fp, id)
          storage.push(
            {
              vals: next_vals,
              depth,
              parent: cur_id,
              action: act,
              is_init: false,
            },
            ordinal,
          )
          storage.record_edge(cur_id, id, act)
          newly_stored = Some(id)
        }
      }
      if !seen {
        if check_invariants_on_state(ctx, next_vals, invariants) is Some(inv) {
          status = InvariantViolation(inv)
        } else if check_state_safety(ctx, next_vals, state_properties)
          is Some(prop) {
          status = LivenessViolation(prop)
        }
      }
      if status == Ok &&
        check_step_safety(ctx, cur_vals, next_vals, step_properties)
        is Some(prop) {
        status = LivenessViolation(prop)
      }
      if status == Ok {
        return true
      }
      if newly_stored is Some(id) {
        violation_id = Some(id)
      } else {
        excluded_violation = Some({
          vals: next_vals,
          depth,
          parent: cur_id,
          action: act,
          is_init: false,
        })
      }
      false
    }
    let emit_next = match profile {
      Some(p) =>
        (label, vals) => {
          let distinct = storage.size()
          let keep_going = accept_next(label, vals)
          p.record(head, storage.size() - distinct)
          keep_going
        }
      None => accept_next
    }
    visit_search_actions(
      plan,
      next_ctx,
      cur_vals,
      next_expr,
      tla_mod.variables,
      emit_next,
      action_labels~,
      profile_cursor?,
      branches?,
    )
    if !has_successor && check_deadlock {
      status = Deadlock
      violation_id = Some(cur_id)
    }
  }

  let distinct_states = storage.size()
  let coverage = profile.map(p => {
    p.finish(status == Ok, states_generated, distinct_states)
  })
  if excluded_violation is Some(st) {
    violation_id = Some(distinct_states)
    storage.push(st, ordinal)
    if st.parent >= 0 {
      storage.record_edge(st.parent, distinct_states, st.action)
    }
  }
  let mut trace : Array[TraceStep] = []
  let mut lasso_loop_start : Int32? = None

  match violation_id {
    Some(vid) =>
      if storage.compact {
        let path = storage.replay(
          vid,
          excluded_violation,
          ctx,
          spec,
          tla_mod.variables,
          init_solver,
          plan,
        )
        trace = build_trace(
          tla_mod.variables,
          id => storage.graph_state(id).vals,
          path,
        )
      } else {
        trace = reconstruct_bfs_trace(tla_mod.variables, storage.states, vid)
      }
    None =>
      if status == Ok && !graph_properties.is_empty() {
        match
          check_liveness_properties(
            ctx,
            tla_mod.variables,
            storage.states,
            storage.adj,
            fp_to_id,
            sym_spec,
            view,
            constraints,
            action_constraints,
            graph_properties,
            spec.next_expr,
            spec.fairness,
            spec.temporal_assumptions,
            view_targets,
            branches,
          ) {
          Some((prop_name, ltrace, loop_idx, viol_state)) => {
            if loop_idx is Some(anchor) {
              replay_lasso(
                ctx,
                spec,
                storage.states,
                ltrace,
                anchor,
                view,
                constraints,
                action_constraints,
              )
            }
            status = LivenessViolation(prop_name)
            trace = ltrace
            lasso_loop_start = loop_idx
            violation_id = Some(viol_state)
          }
          None => ()
        }
      }
  }

  let diameter = if distinct_states == 0 { 0 } else { max_depth + 1 }
  if status == Ok && postcondition is Some((name, body)) {
    let final_stats = make_func([
      (Str("distinct"), Int(distinct_states.to_int64())),
      (Str("generated"), Int(states_generated.to_int64())),
      (Str("diameter"), Int(diameter.to_int64())),
      (Str("queue"), Int(0L)),
    ])
    if !expect_bool(
        eval_expr({ ..ctx, final_stats: Some(final_stats), }, body),
        "POSTCONDITION",
      ) {
      status = PostconditionViolation(name)
    }
  }
  if trace_alias is Some(body) && !trace.is_empty() {
    trace = render_alias_trace(
      ctx,
      body,
      trace,
      id => storage.graph_state(id).vals,
      lasso_loop_start,
    )
  }
  let (graph_nodes, graph_edges) = build_graph_snapshot(
    tla_mod.variables,
    storage.size(),
    id => storage.graph_state(id),
    id => {
      if !storage.compact {
        let start = storage.adj.start(id)
        Array::makei(storage.adj.degree(id), i => storage.adj.edge(start + i))
      } else {
        let edges = []
        if id < head {
          let vals = storage.graph_state(id).vals
          let mut count = 0
          visit_search_actions(
            plan,
            ctx,
            vals,
            spec.next_expr,
            tla_mod.variables,
            (label, next) => {
              count += 1
              if constraints_hold(ctx, next, constraints) &&
                action_constraints_hold(ctx, vals, next, action_constraints) {
                let fp = model_fingerprint(ctx, next, sym_spec, view)
                if fp_to_id.get(fp) is Some(target) {
                  edges.push((target, label))
                }
              }
              id + 1 < head || count < ordinal
            },
          )
        }
        if excluded_violation is Some(st) && st.parent == id {
          edges.push((distinct_states, st.action))
        }
        edges
      }
    },
    trace,
    violation_id,
    options.max_graph_nodes,
  )

  {
    module_name: tla_mod.name,
    status,
    status_text: status_summary_text(status),
    states_generated,
    distinct_states,
    diameter,
    transitions,
    symmetry_applied,
    deadlock: deadlock_evidence(
      ctx,
      tla_mod.variables,
      spec.next_expr,
      status,
      trace,
    ),
    variables: tla_mod.variables,
    invariants_checked: cfg.invariants,
    properties_checked: cfg.properties,
    trace,
    lasso_loop_start,
    graph_nodes,
    graph_edges,
    coverage,
  }
}

///|
/// Convenience entry point: parse `.tla` (supporting multi-module `INSTANCE WITH` in the same source)
/// and `.cfg` source strings and run model checking.
pub fn check_spec_sources(
  tla_src : String,
  cfg_src : String,
  options~ : CheckOptions = check_options(),
) -> CheckResult raise TlaError {
  check_source_config(tla_src, parse_cfg(cfg_src), [], options)
}

///|
/// Check a TLA+ specification alongside external library sources for `EXTENDS` and `INSTANCE`.
pub fn check_spec_sources_with_modules(
  tla_src : String,
  cfg_src : String,
  extra_module_sources : Array[String],
  options~ : CheckOptions = check_options(),
) -> CheckResult raise TlaError {
  check_source_config(
    tla_src,
    parse_cfg(cfg_src),
    extra_module_sources,
    options,
  )
}

///|
fn check_source_config(
  tla_src : String,
  cfg : TlaConfig,
  extra_module_sources : Array[String],
  options : CheckOptions,
) -> CheckResult raise TlaError {
  check_module(
    load_source_modules(tla_src, extra_module_sources),
    cfg,
    options~,
  )
}

///|
fn load_source_modules(
  tla_src : String,
  extra_module_sources : Array[String],
) -> TlaModule raise TlaError {
  let mods = parse_modules(tla_src)
  let main_raw = mods[0]
  let lib_mods : Map[String, TlaModule] = Map([])
  for m in mods {
    lib_mods[m.name] = m
  }
  for src in extra_module_sources {
    for m in parse_modules(src) {
      lib_mods[m.name] = m
    }
  }
  expand_instances(main_raw, lib_mods)
}
