///|
/// Prove that a partial branch can only stutter on a fairness subscript.
/// A deferred UNCHANGED is evidence only in the same lexical scope.
fn forced_stutter(
  ctx : EvalCtx,
  ps : PartialState,
  vars : Expr,
  depth~ : Int32 = 0,
) -> Bool raise TlaError {
  if depth > 256 {
    raise CheckError("cyclic fairness subscript")
  }
  if ps.deferred is Some(pending) {
    for d in pending {
      if physical_equal(d.scope.locals, ctx.locals) &&
        physical_equal(d.scope.local_ops, ctx.local_ops) &&
        d.scope.at_val == ctx.at_val {
        if d.expr == Unary(Unchanged, vars) {
          return true
        }
        if d.expr is Bin(Eq, Unary(Prime, lhs), rhs) && lhs == vars {
          let equal = (eval_expr(ctx, vars) ==
          eval_expr(ctx.with_partial(ps), rhs)) catch {
            err if is_unassigned_err(err) => false
            err => raise err
          }
          if equal {
            return true
          }
        }
      }
    }
  }
  match vars {
    TupleLit(items) => {
      for item in items {
        if !forced_stutter(ctx, ps, item, depth=depth + 1) {
          return false
        }
      }
      true
    }
    Ident(name) if !ctx.locals.contains(name) &&
      !ctx.consts.contains(name) &&
      ctx.lookup_op(name) is Some(op) &&
      op.params.is_empty() => forced_stutter(ctx, ps, op.body, depth=depth + 1)
    _ =>
      expect_bool(
        eval_expr(ctx.with_partial(ps), Unary(Unchanged, vars)),
        "fairness subscript",
      ) catch {
        err if is_unassigned_err(err) => false
        err => raise err
      }
  }
}

///|
/// ENABLED existentially binds a fresh successor. Unlike Next generation it
/// accepts unconstrained slots. For non-invertible projections, concrete
/// completions can prove existence, never absence.
fn action_enabled(
  ctx : EvalCtx,
  curr : Array[TlaVal],
  action : Expr,
  vars? : Expr,
  candidates? : Array[Array[TlaVal]],
  names? : Array[String],
) -> Bool raise TlaError {
  let scope = { ..ctx, curr: Some(curr), next: None, depth: ctx.depth + 1, }
  let solver : StateSolver = {
    var_names: names.unwrap_or_else(() => state_variable_names(ctx)),
    is_init: false,
    top_next_name: "",
    action_labels: None,
    profile_cursor: None,
  }
  let mut unknown = false
  fn visit(ps : PartialState) -> Bool raise TlaError {
    if vars is Some(v) && forced_stutter(scope, ps, v) {
      return true
    }
    fn witness(seed : Array[TlaVal]) -> Bool raise TlaError {
      let slots = ps.vals.mapi((i, value) => Some(value.unwrap_or(seed[i])))
      if ps.deferred is Some(pending) {
        for d in pending {
          if !expect_bool(
              eval_expr({ ..d.scope, next: Some(slots), }, d.expr),
              "ENABLED constraint",
            ) {
            return false
          }
        }
      }
      match vars {
        None => true
        Some(v) =>
          !expect_bool(
            eval_expr({ ..scope, next: Some(slots), }, Unary(Unchanged, v)),
            "fairness subscript",
          )
      }
    }
    if witness(curr) {
      return false
    }
    if candidates is Some(pool) {
      for i, values in pool {
        if witness(values) {
          // Many concrete states share one projection. Try recent witnesses
          // first without mutating the graph or discarding any candidates.
          for j = i; j > 0; j = j - 1 {
            pool[j] = pool[j - 1]
          }
          pool[0] = values
          return false
        }
      }
    }
    // Probe simple off-graph completions as well. Every probe is checked
    // against all deferred predicates in their original binding scopes.
    for i, slot in ps.vals {
      if slot is None {
        let seed = curr.copy()
        let alternatives = match curr[i] {
          Bool(b) => [Bool(!b)]
          Int(n) => [Int(n + 1L), Int(n - 1L)]
          _ => []
        }
        for alternative in alternatives {
          seed[i] = alternative
          if witness(seed) {
            return false
          }
        }
      }
    }
    unknown = true
    true
  }
  let empty : PartialState = {
    vals: Array::make(curr.length(), None),
    deferred: None,
    action: Unnamed,
  }
  let exhausted = solver.solve(scope, action, empty, ps => {
    solver.resolve_deferred(ps, 0, visit, allow_partial=true)
  })
  if exhausted && unknown {
    raise CheckError(
      "ENABLED cannot decide a derived or unconstrained next-state predicate; supply finite assignments for the primed variables",
    )
  }
  !exhausted
}
