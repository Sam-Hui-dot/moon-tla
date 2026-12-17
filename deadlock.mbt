///|
/// One concrete instance, with its first false current-state conjunct.
#derive(Debug, Eq, ToJson)
pub(all) struct BlockedAction {
  action : String
  instance : String
  guard_condition : String
  observed : String
}

///|
/// Keep the typed endpoint with the evidence. Display aliases are irrelevant.
#derive(Debug, Eq)
pub(all) struct DeadlockDiagnosis {
  step : Int32
  blocked_actions : Array[BlockedAction]
  terminal : Array[TlaVal]
}

///|
pub impl @json.ToJson for DeadlockDiagnosis with fn to_json(self) {
  @json.Json::object({
    "step": @json.ToJson::to_json(self.step),
    "blocked_actions": @json.ToJson::to_json(self.blocked_actions),
  })
}

///|
// Render only understood syntax. Keys are evaluated in the bound scope,
// so a computed resource index identifies the actual blocked resource.
fn guard_text(
  ctx : EvalCtx,
  names : Array[String],
  expr : Expr,
) -> String raise TlaError {
  fn show(e : Expr) -> String raise TlaError {
    guard_text(ctx, names, e)
  }
  match expr {
    Ident(name) if ctx.locals.get(name) is Some(x) => format_val(x)
    Ident(name) => name
    VarSlot(i) => names[i]
    IntLit(_) | BoolLit(_) | StrLit(_) | SetEnum(_) =>
      format_val(eval_expr(ctx, expr))
    FuncApply(base, args) => {
      let keys = args.map(arg => format_val(eval_expr(ctx, arg)))
      show(base) + "[" + keys.join(", ") + "]"
    }
    RecordField(base, key) => show(base) + "." + key
    Call(name, args) =>
      format_action_call(name, args.map(arg => eval_expr(ctx, arg)))
    Unary(Not, x) => "~(" + show(x) + ")"
    Unary(Neg, x) => "-" + show(x)
    Bin(op, l, r) => {
      let sign = match op {
        Eq => "="
        Neq => "#"
        Lt => "<"
        Gt => ">"
        Le => "<="
        Ge => ">="
        In => "\\in"
        NotIn => "\\notin"
        _ => raise EvalError("unsupported guard connective")
      }
      show(l) + " " + sign + " " + show(r)
    }
    _ => raise EvalError("unsupported guard expression")
  }
}

///|
// Called only after the solver exhausted Next without emitting a candidate.
// Every leaf must supply a false unprimed precondition. Never attribute
// inconsistent writes, constraint cutoffs or an empty domain to a guard.
fn deadlock_evidence(
  ctx : EvalCtx,
  names : Array[String],
  next : Expr,
  status : CheckStatus,
  trace : Array[TraceStep],
) -> DeadlockDiagnosis? {
  guard status == Deadlock && !trace.is_empty() else { return None }
  let last = trace[trace.length() - 1]
  let scope = { ..ctx, curr: Some(last.values), next: None, }
  let blocked : Array[BlockedAction] = []
  let mut disjunction = false
  fn branch(
    sub : EvalCtx,
    e : Expr,
    action : String,
    instance : String,
    depth : Int32,
  ) -> Bool raise TlaError {
    if depth > 32 || blocked.length() >= 4096 {
      return false
    }
    match e {
      DisjList(items) => {
        disjunction = true
        return items.length() >= 2 &&
          items.all(x => branch(sub, x, "", "", depth + 1))
      }
      Bin(Or, l, r) => {
        disjunction = true
        return branch(sub, l, "", "", depth + 1) &&
          branch(sub, r, "", "", depth + 1)
      }
      Exists(groups, body) => {
        let before = blocked.length()
        return visit_bound_contexts(sub, groups, inner => {
            branch(inner, body, action, instance, depth + 1)
          }) &&
          blocked.length() > before
      }
      Ident(name) if !sub.locals.contains(name) &&
        !sub.consts.contains(name) &&
        sub.lookup_op(name) is Some({ params: [], body, .. }) =>
        return branch(sub, body, name, name, depth + 1)
      Call(name, args) if sub.lookup_op(name) is Some(op) &&
        op.operator_params.is_empty() &&
        !sub.substitute_args(op, args) &&
        !args.any(arg => expr_reads_next(sub, arg)) => {
        let label = format_action_call(name, args.map(x => eval_expr(sub, x)))
        return branch(
          sub.bind_call(sub, op, args),
          op.body,
          name,
          label,
          depth + 1,
        )
      }
      _ => ()
    }
    let terms = []
    fn flatten(term : Expr) -> Unit {
      match term {
        ConjList(items) => items.each(flatten)
        Bin(And, l, r) => {
          flatten(l)
          flatten(r)
        }
        _ => terms.push(term)
      }
    }
    flatten(e)
    for term in terms {
      if expr_reads_next(sub, term) || !search_single_guard(term) {
        return false
      }
      if !expect_bool(eval_expr(sub, term), "guard") {
        let guard_condition = guard_text(sub, names, term)
        let observed = match term {
          Bin(Eq | Neq | Lt | Gt | Le | Ge | In | NotIn, l, _) =>
            guard_text(sub, names, l) + " = " + format_val(eval_expr(sub, l))
          Unary(Not, x) => guard_text(sub, names, x) + " = TRUE"
          _ => guard_condition + " = FALSE"
        }
        let label = if action == "" {
          "Branch \{blocked.length()+1}"
        } else {
          action
        }
        blocked.push({
          action: label,
          instance: if instance == "" {
            label
          } else {
            instance
          },
          guard_condition,
          observed,
        })
        return true
      }
    }
    false
  }
  let ok = branch(scope, next, "", "", 0) catch { _ => false }
  if ok && disjunction && !blocked.is_empty() {
    Some({
      step: last.step,
      blocked_actions: blocked,
      terminal: last.values.copy(),
    })
  } else {
    None
  }
}

///|
fn CheckResult::blocked_endpoint(self : CheckResult) -> DeadlockDiagnosis? {
  guard self.status == Deadlock &&
    self.deadlock is Some(d) &&
    !self.trace.is_empty() &&
    !d.blocked_actions.is_empty() else {
    return None
  }
  let last = self.trace[self.trace.length() - 1]
  if last.step == d.step && last.values == d.terminal {
    Some(d)
  } else {
    None
  }
}

///|
fn BlockedAction::explanation(self : BlockedAction) -> String {
  "\{self.instance} · \{self.guard_condition} is FALSE (\{self.observed})"
}
