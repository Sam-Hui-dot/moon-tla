///|
/// Module 2 (v0.4.0): General Propositional LTL -> NNF -> GPVW Tableau Generalized Büchi
/// Automaton (GBA) -> Product Graph + Emerson-Lei Fair SCC Engine.
#derive(Debug, Eq)
priv enum Ltl {
  LTrue
  LFalse
  LAtom(Int32)
  LNotAtom(Int32)
  LAnd(Ltl, Ltl)
  LOr(Ltl, Ltl)
  LUntil(Ltl, Ltl)
  LRelease(Ltl, Ltl)
}

///|
// Only follow free references from the configured entry point. Refinement
// definitions in other parts of a loaded module need not be executable.
fn reject_temporal_quantifiers(
  ctx : EvalCtx,
  entry : OpDef,
) -> Unit raise TlaError {
  let pending = [entry]
  let seen : Set[String] = Set([])
  while pending.pop() is Some(def) {
    if seen.contains(def.name) {
      continue
    }
    seen.insert(def.name)
    let mut symbol = ""
    lint_refs(
      def.body,
      Set(def.params),
      (name, _) => {
        if ctx.lookup_op(name) is Some(callee) && !seen.contains(callee.name) {
          pending.push(callee)
        }
      },
      temporal_quantifier=universal => {
        symbol = if universal { "\\AA" } else { "\\EE" }
      },
    )
    if symbol != "" {
      raise CheckError("temporal quantifier '\{symbol}' is unsupported")
    }
  }
}

///|
fn expr_contains_temporal(ctx : EvalCtx, expr : Expr, depth : Int32) -> Bool {
  if depth > 24 {
    return false
  }
  match expr {
    Unary(Always, _)
    | Unary(Eventually, _)
    | Bin(LeadsTo, _, _)
    | Fairness(_, _, _)
    | TemporalQuant(_, _, _) => true
    Unary(_, e) => expr_contains_temporal(ctx, e, depth + 1)
    Bin(_, a, b) =>
      expr_contains_temporal(ctx, a, depth + 1) ||
      expr_contains_temporal(ctx, b, depth + 1)
    ConjList(xs) | DisjList(xs) =>
      xs.iter().any(x => expr_contains_temporal(ctx, x, depth + 1))
    IfThenElse(cond, then_e, else_e) =>
      expr_contains_temporal(ctx, cond, depth + 1) ||
      expr_contains_temporal(ctx, then_e, depth + 1) ||
      expr_contains_temporal(ctx, else_e, depth + 1)
    ForAll(_, body) | Exists(_, body) =>
      expr_contains_temporal(ctx, body, depth + 1)
    LetIn(defs, body) =>
      expr_contains_temporal(ctx.with_local_ops(defs), body, depth + 1)
    Call(name, args) =>
      match ctx.lookup_op(name) {
        Some(d) if d.params.length() == args.length() &&
          d.operator_params.is_empty() => {
          let mut scope = ctx
          for param in d.params {
            scope = scope.with_local(param, Bool(false))
          }
          expr_contains_temporal(scope, d.body, depth + 1) ||
          args.iter().any(arg => expr_contains_temporal(ctx, arg, depth + 1))
        }
        _ => false
      }
    Ident(name) if !ctx.locals.contains(name) =>
      match ctx.lookup_op(name) {
        Some(d) if d.params.is_empty() =>
          expr_contains_temporal(ctx, d.body, depth + 1)
        _ => false
      }
    _ => false
  }
}

///|
/// ENABLED binds the next state. Other action forms read the outer edge.
fn expr_reads_next(
  ctx : EvalCtx,
  expr : Expr,
  depth~ : Int32 = 0,
  active? : Set[String],
) -> Bool {
  if depth > 32 {
    // Recursive operator calls can be evaluated with a next state as well.
    return true
  }
  fn reads(e : Expr) -> Bool {
    expr_reads_next(ctx, e, depth=depth + 1, active?)
  }
  // When deciding whether to substitute action arguments, recursive calls
  // alone are not evidence of a prime. Visit each body once on this path.
  fn reads_body(d : OpDef) -> Bool {
    guard active is Some(path) else { return reads(d.body) }
    if path.contains(d.name) {
      return false
    }
    path.insert(d.name)
    let result = reads(d.body)
    path.remove(d.name)
    result
  }
  fn domains(groups : Array[BoundGroup]) -> Bool {
    groups.iter().any(group => reads(group.domain))
  }
  match expr {
    NextVarSlot(_)
    | Unary(Prime | Unchanged, _)
    | StutterAction(_, _)
    | Bin(Compose, _, _) => true
    // ENABLED does not read the outer edge. Its arguments still need
    // expression substitution because it binds an inner edge.
    Unary(Enabled, _) => active is Some(_)
    Unary(_, e) | RecordField(e, _) | ProfileBranch(_, e) | Lambda(_, e) =>
      reads(e)
    Bin(_, a, b) | FuncSet(a, b) | Choose(_, a, b) | SetFilter(_, a, b) =>
      reads(a) || reads(b)
    ConjList(items) | DisjList(items) | SetEnum(items) | TupleLit(items) =>
      items.iter().any(reads)
    FuncApply(f, args) => reads(f) || args.iter().any(reads)
    IfThenElse(c, a, b) => reads(c) || reads(a) || reads(b)
    CaseExpr(arms, other) =>
      arms.iter().any(arm => reads(arm.0) || reads(arm.1)) ||
      (other is Some(e) && reads(e))
    RecordLit(fields) | RecordSet(fields) =>
      fields.iter().any(field => reads(field.1))
    ForAll(groups, body)
    | Exists(groups, body)
    | FuncDef(groups, body)
    | SetMap(body, groups) => domains(groups) || reads(body)
    Except(base, clauses) =>
      reads(base) ||
      clauses
      .iter()
      .any(clause => {
        reads(clause.value) ||
        clause.path
        .iter()
        .any(step => step is Index(keys) && keys.iter().any(reads))
      })
    LetIn(defs, body) =>
      expr_reads_next(ctx.with_local_ops(defs), body, depth=depth + 1, active?)
    LetInst(_, defs, body) =>
      expr_reads_next(ctx.with_local_ops(defs), body, depth=depth + 1, active?)
    TemporalQuant(_, _, body) => reads(body)
    QualifiedCall(segments) => reads(flatten_qualified_call(segments))
    Call(name, args) =>
      args.iter().any(reads) ||
      (ctx.lookup_op(name) is Some(d) && reads_body(d))
    Ident(name) if !ctx.locals.contains(name) =>
      ctx.lookup_op(name) is Some(d) && d.params.is_empty() && reads_body(d)
    _ => false
  }
}

///|
priv struct LtlScope {
  ctx : EvalCtx
  id : Int32
}

///|
#derive(Eq)
priv enum LtlAtom {
  Predicate(Expr)
  FairEnabled(Expr, Expr)
  FairTaken(Expr, Expr)
}

///|
priv struct LtlCompiler {
  atoms : Array[(LtlScope, LtlAtom)]
  names : InstanceNames
  mut next_scope : Int32
}

///|
fn LtlCompiler::intern_atom(
  self : LtlCompiler,
  scope : LtlScope,
  expr : LtlAtom,
) -> Ltl {
  for i, (where_, atom) in self.atoms {
    if where_.id == scope.id && atom == expr {
      return LAtom(i)
    }
  }
  let i = self.atoms.length()
  self.atoms.push((scope, expr))
  LAtom(i)
}

///|
fn LtlCompiler::new_scope(self : LtlCompiler, ctx : EvalCtx) -> LtlScope {
  self.next_scope += 1
  { ctx, id: self.next_scope, }
}

///|
fn ltl_not(f : Ltl) -> Ltl {
  match f {
    LTrue => LFalse
    LFalse => LTrue
    LAtom(i) => LNotAtom(i)
    LNotAtom(i) => LAtom(i)
    LAnd(a, b) => LOr(ltl_not(a), ltl_not(b))
    LOr(a, b) => LAnd(ltl_not(a), ltl_not(b))
    LUntil(a, b) => LRelease(ltl_not(a), ltl_not(b))
    LRelease(a, b) => LUntil(ltl_not(a), ltl_not(b))
  }
}

///|
fn ltl_and(a : Ltl, b : Ltl) -> Ltl {
  match (a, b) {
    (LFalse, _) | (_, LFalse) => LFalse
    (LTrue, x) | (x, LTrue) => x
    _ => if a == b { a } else { LAnd(a, b) }
  }
}

///|
fn ltl_or(a : Ltl, b : Ltl) -> Ltl {
  match (a, b) {
    (LTrue, _) | (_, LTrue) => LTrue
    (LFalse, x) | (x, LFalse) => x
    _ => if a == b { a } else { LOr(a, b) }
  }
}

///|
fn LtlCompiler::to_nnf(
  self : LtlCompiler,
  scope : LtlScope,
  expr : Expr,
  depth : Int32,
) -> Ltl raise TlaError {
  if depth > 32 {
    raise CheckError("LTL formula nesting depth exceeded")
  }
  let ctx = scope.ctx
  if !expr_contains_temporal(ctx, expr, 0) {
    if expr is BoolLit(value) {
      return if value { LTrue } else { LFalse }
    }
    return self.intern_atom(scope, Predicate(expr))
  }
  match expr {
    BoolLit(b) => if b { LTrue } else { LFalse }
    Ident(name) =>
      match ctx.lookup_op(name) {
        Some(d) if d.params.is_empty() => self.to_nnf(scope, d.body, depth + 1)
        _ => self.intern_atom(scope, Predicate(expr))
      }
    Call(name, args) => {
      guard ctx.lookup_op(name) is Some(d) &&
        d.params.length() == args.length() &&
        d.operator_params.is_empty() else {
        raise CheckError("unsupported temporal operator call '\{name}'")
      }
      let bindings = Map([])
      for i, param in d.params {
        bindings[param] = args[i]
      }
      // Substitute expressions so state-dependent arguments are evaluated at
      // the position where the temporal operator uses them.
      let body = subst_instance_expr(
        d.body,
        bindings,
        Map([]),
        [],
        Map([]),
        self.names,
      )
      self.to_nnf(scope, body, depth + 1)
    }
    LetIn(defs, body) =>
      self.to_nnf(self.new_scope(ctx.with_local_ops(defs)), body, depth + 1)
    TemporalQuant(universal, _, _) => {
      let sym = if universal { "\\AA" } else { "\\EE" }
      raise CheckError("temporal quantifier '\{sym}' is unsupported")
    }
    ForAll(groups, body) | Exists(groups, body) => {
      let universal = expr is ForAll(_, _)
      let mut formula = if universal { LTrue } else { LFalse }
      for (bindings, _) in expand_bound_groups(ctx, groups) {
        let term = self.to_nnf(
          self.new_scope(ctx.with_locals(bindings)),
          body,
          depth + 1,
        )
        formula = if universal {
          ltl_and(formula, term)
        } else {
          ltl_or(formula, term)
        }
      }
      formula
    }
    Fairness(kind, vars, action) => {
      let disabled = ltl_not(self.intern_atom(scope, FairEnabled(vars, action)))
      let taken = self.intern_atom(scope, FairTaken(vars, action))
      let no_obligation = match kind {
        Weak => LRelease(LFalse, LUntil(LTrue, disabled))
        Strong => LUntil(LTrue, LRelease(LFalse, disabled))
      }
      ltl_or(no_obligation, LRelease(LFalse, LUntil(LTrue, taken)))
    }
    Unary(Not, e) => ltl_not(self.to_nnf(scope, e, depth + 1))
    Unary(Always, e) => LRelease(LFalse, self.to_nnf(scope, e, depth + 1))
    Unary(Eventually, e) => LUntil(LTrue, self.to_nnf(scope, e, depth + 1))
    Bin(And, a, b) =>
      ltl_and(
        self.to_nnf(scope, a, depth + 1),
        self.to_nnf(scope, b, depth + 1),
      )
    Bin(Or, a, b) =>
      ltl_or(self.to_nnf(scope, a, depth + 1), self.to_nnf(scope, b, depth + 1))
    Bin(Implies, a, b) =>
      ltl_or(
        ltl_not(self.to_nnf(scope, a, depth + 1)),
        self.to_nnf(scope, b, depth + 1),
      )
    Bin(Iff, a, b) => {
      let la = self.to_nnf(scope, a, depth + 1)
      let lb = self.to_nnf(scope, b, depth + 1)
      ltl_and(ltl_or(ltl_not(la), lb), ltl_or(ltl_not(lb), la))
    }
    IfThenElse(cond, then_e, else_e) => {
      let condition = self.to_nnf(scope, cond, depth + 1)
      let yes = self.to_nnf(scope, then_e, depth + 1)
      let no = self.to_nnf(scope, else_e, depth + 1)
      ltl_or(ltl_and(condition, yes), ltl_and(ltl_not(condition), no))
    }
    Bin(LeadsTo, a, b) => {
      let la = self.to_nnf(scope, a, depth + 1)
      let lb = self.to_nnf(scope, b, depth + 1)
      LRelease(LFalse, ltl_or(ltl_not(la), LUntil(LTrue, lb)))
    }
    ConjList(xs) => {
      let mut acc : Ltl = LTrue
      for x in xs {
        acc = ltl_and(acc, self.to_nnf(scope, x, depth + 1))
      }
      acc
    }
    DisjList(xs) => {
      let mut acc : Ltl = LFalse
      for x in xs {
        acc = ltl_or(acc, self.to_nnf(scope, x, depth + 1))
      }
      acc
    }
    _ =>
      raise CheckError("unsupported expression form inside propositional LTL")
  }
}

///|
fn ltl_list_contains(xs : Array[Ltl], f : Ltl) -> Bool {
  for x in xs {
    if x == f {
      return true
    }
  }
  false
}

///|
fn ltl_list_add_unique(xs : Array[Ltl], f : Ltl) -> Unit {
  if !ltl_list_contains(xs, f) {
    xs.push(f)
  }
}

///|
fn ltl_list_same_set(a : Array[Ltl], b : Array[Ltl]) -> Bool {
  if a.length() != b.length() {
    return false
  }
  for x in a {
    if !ltl_list_contains(b, x) {
      return false
    }
  }
  true
}

///|
fn collect_until_subformulas(f : Ltl, out : Array[(Ltl, Ltl)]) -> Unit {
  match f {
    LUntil(a, b) => {
      let mut exists = false
      for p in out {
        if p.0 == f {
          exists = true
          break
        }
      }
      if !exists {
        out.push((f, b))
      }
      collect_until_subformulas(a, out)
      collect_until_subformulas(b, out)
    }
    LRelease(a, b) | LAnd(a, b) | LOr(a, b) => {
      collect_until_subformulas(a, out)
      collect_until_subformulas(b, out)
    }
    _ => ()
  }
}

///|
priv struct TableauNode {
  id : Int32
  incoming : Array[Int32] // -1 denotes initial marker
  old : Array[Ltl]
  next : Array[Ltl]
}

///|
priv struct Gba {
  num_states : Int32
  init_states : Array[Int32]
  transitions : Array[Array[Int32]] // q -> next q's
  pos_atoms : Array[Array[Int32]] // required true atoms at q
  neg_atoms : Array[Array[Int32]] // required false atoms at q
  accept_sets : Array[Array[Bool]] // accept_sets[k][q]
}

///|
fn gpvw_expand(
  incoming : Array[Int32],
  new_f : Array[Ltl],
  old_f : Array[Ltl],
  next_f : Array[Ltl],
  nodes : Array[TableauNode],
  next_id : Ref[Int32],
) -> Unit {
  if new_f.is_empty() {
    // Check if an existing node has the exact same `old_f` and `next_f`
    for nd in nodes {
      if ltl_list_same_set(nd.old, old_f) && ltl_list_same_set(nd.next, next_f) {
        for inc in incoming {
          if !nd.incoming.contains(inc) {
            nd.incoming.push(inc)
          }
        }
        return
      }
    }
    let id = next_id.val
    next_id.val = id + 1
    let nd : TableauNode = {
      id,
      incoming: incoming.copy(),
      old: old_f.copy(),
      next: next_f.copy(),
    }
    nodes.push(nd)
    gpvw_expand([id], next_f.copy(), [], [], nodes, next_id)
    return
  }

  let cur_new = new_f.copy()
  let eta = cur_new.unsafe_pop()
  if ltl_list_contains(old_f, eta) {
    gpvw_expand(incoming, cur_new, old_f, next_f, nodes, next_id)
    return
  }

  match eta {
    LFalse => () // contradiction, prune branch
    LTrue => {
      let next_old = old_f.copy()
      next_old.push(eta)
      gpvw_expand(incoming, cur_new, next_old, next_f, nodes, next_id)
    }
    LAtom(k) =>
      if ltl_list_contains(old_f, LNotAtom(k)) {
        ()
      } else {
        let next_old = old_f.copy()
        next_old.push(eta)
        gpvw_expand(incoming, cur_new, next_old, next_f, nodes, next_id)
      }
    LNotAtom(k) =>
      if ltl_list_contains(old_f, LAtom(k)) {
        ()
      } else {
        let next_old = old_f.copy()
        next_old.push(eta)
        gpvw_expand(incoming, cur_new, next_old, next_f, nodes, next_id)
      }
    LAnd(a, b) => {
      let next_old = old_f.copy()
      next_old.push(eta)
      if !ltl_list_contains(next_old, a) {
        ltl_list_add_unique(cur_new, a)
      }
      if !ltl_list_contains(next_old, b) {
        ltl_list_add_unique(cur_new, b)
      }
      gpvw_expand(incoming, cur_new, next_old, next_f, nodes, next_id)
    }
    LOr(a, b) => {
      let next_old = old_f.copy()
      next_old.push(eta)
      let n1 = cur_new.copy()
      if !ltl_list_contains(next_old, a) {
        ltl_list_add_unique(n1, a)
      }
      gpvw_expand(incoming, n1, next_old, next_f, nodes, next_id)

      let n2 = cur_new.copy()
      if !ltl_list_contains(next_old, b) {
        ltl_list_add_unique(n2, b)
      }
      gpvw_expand(incoming, n2, next_old, next_f, nodes, next_id)
    }
    LUntil(a, b) => {
      let next_old = old_f.copy()
      next_old.push(eta)
      // Branch 1: `a` now and `a U b` next
      let n1 = cur_new.copy()
      if !ltl_list_contains(next_old, a) {
        ltl_list_add_unique(n1, a)
      }
      let nx1 = next_f.copy()
      ltl_list_add_unique(nx1, eta)
      gpvw_expand(incoming, n1, next_old, nx1, nodes, next_id)

      // Branch 2: `b` now (discharges Until)
      let n2 = cur_new.copy()
      if !ltl_list_contains(next_old, b) {
        ltl_list_add_unique(n2, b)
      }
      gpvw_expand(incoming, n2, next_old, next_f, nodes, next_id)
    }
    LRelease(a, b) => {
      let next_old = old_f.copy()
      next_old.push(eta)
      // Branch 1: `b` now and `a R b` next
      let n1 = cur_new.copy()
      if !ltl_list_contains(next_old, b) {
        ltl_list_add_unique(n1, b)
      }
      let nx1 = next_f.copy()
      ltl_list_add_unique(nx1, eta)
      gpvw_expand(incoming, n1, next_old, nx1, nodes, next_id)

      // Branch 2: `a` and `b` now
      let n2 = cur_new.copy()
      if !ltl_list_contains(next_old, a) {
        ltl_list_add_unique(n2, a)
      }
      if !ltl_list_contains(next_old, b) {
        ltl_list_add_unique(n2, b)
      }
      gpvw_expand(incoming, n2, next_old, next_f, nodes, next_id)
    }
  }
}

///|
fn build_gba(neg_phi : Ltl) -> Gba {
  let nodes : Array[TableauNode] = []
  let next_id : Ref[Int32] = { val: 0, }
  gpvw_expand([-1], [neg_phi], [], [], nodes, next_id)

  let qn = nodes.length()
  let init_states : Array[Int32] = []
  let transitions : Array[Array[Int32]] = Array::makei(qn, _ => [])
  let pos_atoms : Array[Array[Int32]] = Array::makei(qn, _ => [])
  let neg_atoms : Array[Array[Int32]] = Array::makei(qn, _ => [])

  for nd in nodes {
    for inc in nd.incoming {
      if inc == -1 {
        init_states.push(nd.id)
      } else if inc >= 0 && inc < qn {
        transitions[inc].push(nd.id)
      }
    }
    for f in nd.old {
      match f {
        LAtom(k) => pos_atoms[nd.id].push(k)
        LNotAtom(k) => neg_atoms[nd.id].push(k)
        _ => ()
      }
    }
  }

  let untils : Array[(Ltl, Ltl)] = []
  collect_until_subformulas(neg_phi, untils)
  let accept_sets : Array[Array[Bool]] = []
  for pair in untils {
    let u = pair.0
    let rhs = pair.1
    let acc = Array::make(qn, false)
    for nd in nodes {
      if !ltl_list_contains(nd.old, u) || ltl_list_contains(nd.old, rhs) {
        acc[nd.id] = true
      }
    }
    accept_sets.push(acc)
  }

  {
    num_states: qn,
    init_states,
    transitions,
    pos_atoms,
    neg_atoms,
    accept_sets,
  }
}

///|
priv enum LtlAtomValues {
  OnState(Array[Bool])
  OnEdge(Array[Array[Bool]])
}

///|
fn LtlAtomValues::matches(
  self : LtlAtomValues,
  s : Int32,
  edge : Int32?,
  expected : Bool,
) -> Bool {
  match self {
    OnState(values) => values[s] == expected
    OnEdge(values) => edge is None || values[s][edge.unwrap()] == expected
  }
}

///|
fn gba_state_matches_kripke(
  gba : Gba,
  q : Int32,
  s : Int32,
  atom_vals : Array[LtlAtomValues],
  edge? : Int32,
) -> Bool {
  for k in gba.pos_atoms[q] {
    if !atom_vals[k].matches(s, edge, true) {
      return false
    }
  }
  for k in gba.neg_atoms[q] {
    if !atom_vals[k].matches(s, edge, false) {
      return false
    }
  }
  true
}

///|
fn ltl_edge_target(
  states : Array[StoredState],
  adj : LiveGraph[String],
  view_targets : Map[(Int32, Int32), Array[TlaVal]]?,
  s : Int32,
  edge : Int32,
) -> Array[TlaVal] {
  if edge == adj.degree(s) {
    return states[s].vals
  }
  if view_targets is Some(targets) && targets.get((s, edge)) is Some(vals) {
    return vals
  }
  states[adj.targets[adj.start(s) + edge]].vals
}

///|
fn eval_ltl_atom(
  scope : EvalCtx,
  atom : LtlAtom,
  states : Array[StoredState],
  adj : LiveGraph[String],
  view_targets : Map[(Int32, Int32), Array[TlaVal]]?,
  var_names : Array[String],
  prop_name : String,
) -> LtlAtomValues raise TlaError {
  let edge_expr = match atom {
    Predicate(e) if expr_reads_next(scope, e) => e
    Predicate(e) => {
      let vals = []
      for st in states {
        vals.push(eval_state_pred_ctx(scope, st.vals, e, prop_name))
      }
      return OnState(vals)
    }
    FairEnabled(vars, action) => {
      let candidates = states.map(st => st.vals)
      let vals = []
      for st in states {
        vals.push(
          action_enabled(
            scope,
            st.vals,
            action,
            vars~,
            candidates~,
            names=var_names,
          ),
        )
      }
      return OnState(vals)
    }
    FairTaken(vars, action) =>
      Bin(And, Unary(Not, Unary(Unchanged, vars)), action)
  }
  // On a concrete graph the atom depends only on the endpoints. Preserve
  // every ordinal, but evaluate parallel edges (including stutters) once.
  // Under VIEW a single target ID can represent different concrete values.
  let last = FixedArray::make(
    if view_targets is None {
      states.length()
    } else {
      0
    },
    -1,
  )
  let vals = []
  for s in 0..<states.length() {
    let results = []
    let start = adj.start(s)
    for edge in 0..<=adj.degree(s) {
      if view_targets is None {
        let w = if edge == adj.degree(s) {
          s
        } else {
          adj.targets[start + edge]
        }
        if last[w] >= start {
          results.push(results[last[w] - start])
          continue
        }
        // Synthetic stutters are last and own no slot in adj.
        if edge < adj.degree(s) {
          last[w] = start + edge
        }
      }
      let target = ltl_edge_target(states, adj, view_targets, s, edge)
      results.push(
        eval_edge_pred_ctx(scope, states[s].vals, target, edge_expr, prop_name),
      )
    }
    vals.push(results)
  }
  OnEdge(vals)
}

///|
/// Check an arbitrary propositional LTL temporal property using GPVW GBA product graph
/// + Emerson-Lei iterative fair SCC pruning, returning a fair lasso counterexample if violated.
fn check_general_ltl_gba(
  ctx : EvalCtx,
  var_names : Array[String],
  states : Array[StoredState],
  adj : LiveGraph[String],
  init_ids : Array[Int32],
  prop_name : String,
  expr : Expr,
  fairness : Array[PreparedFairness],
  view_targets? : Map[(Int32, Int32), Array[TlaVal]],
  assumptions~ : Array[Expr] = [],
) -> (String, Array[TraceStep], Int32?, Int32)? raise TlaError {
  let n = states.length()
  let compiler : LtlCompiler = {
    atoms: [],
    names: { next: 0, },
    next_scope: 0,
  }
  let scope = { ctx, id: 0, }
  let mut neg_phi = ltl_not(compiler.to_nnf(scope, expr, 0))
  for assumption in assumptions {
    neg_phi = ltl_and(compiler.to_nnf(scope, assumption, 0), neg_phi)
  }
  let gba = build_gba(neg_phi)
  if gba.num_states == 0 || gba.init_states.is_empty() {
    return None
  }

  let atom_vals = []
  for (scope, atom) in compiler.atoms {
    atom_vals.push(
      eval_ltl_atom(
        scope.ctx,
        atom,
        states,
        adj,
        view_targets,
        var_names,
        prop_name,
      ),
    )
  }

  // Build reachable product graph via BFS from (s_init, q_init)
  // Keep the common small-tableau case on integer indexing. A sparse map
  // bounds index memory when the Cartesian product is large.
  let dense_index = if n <= 4_000_000 / gba.num_states {
    FixedArray::make(n * gba.num_states, -1)
  } else {
    FixedArray::make(0, -1)
  }
  let sparse_index : Map[(Int32, Int32), Int32] = Map([])
  let pid_to_s : Array[Int32] = []
  let pid_to_q : Array[Int32] = []
  let prod_adj : LiveGraph[Int32] = LiveGraph::new()
  let prod_inits : Array[Int32] = []
  // Cache state-only rejection in the existing dense index. Edge atoms
  // still depend on the outgoing ordinal and must be checked separately.
  fn intern(s : Int32, q : Int32) -> Int32 {
    let pid = pid_to_s.length()
    if dense_index.length() > 0 {
      let slot = q * n + s
      if dense_index[slot] != -1 {
        return dense_index[slot]
      }
      if !gba_state_matches_kripke(gba, q, s, atom_vals) {
        dense_index[slot] = -2
        return -2
      }
      dense_index[slot] = pid
    } else {
      let key = (s, q)
      if sparse_index.get(key) is Some(existing) {
        return existing
      }
      if !gba_state_matches_kripke(gba, q, s, atom_vals) {
        return -2
      }
      sparse_index[key] = pid
    }
    pid_to_s.push(s)
    pid_to_q.push(q)
    pid
  }

  for s in init_ids {
    for q in gba.init_states {
      let before = pid_to_s.length()
      let pid = intern(s, q)
      if pid == before {
        prod_inits.push(pid)
      }
    }
  }

  let has_edge_atoms = atom_vals.iter().any(atom => atom is OnEdge(_))
  let mut head = 0
  while head < pid_to_s.length() {
    let pid = head
    head += 1
    let s = pid_to_s[pid]
    let q = pid_to_q[pid]
    let next_qs = gba.transitions[q]

    // Tableau node q reads the current state and the outgoing edge.
    // Preserve parallel VIEW edges even when both use the same action label.
    for i in 0..<=adj.degree(s) {
      if has_edge_atoms &&
        !gba_state_matches_kripke(gba, q, s, atom_vals, edge=i) {
        continue
      }
      let stuttering = i == adj.degree(s)
      let s2 = if stuttering { s } else { adj.targets[adj.start(s) + i] }
      let ordinal = if stuttering { -1 } else { i }
      for q2 in next_qs {
        let pid2 = intern(s2, q2)
        if pid2 >= 0 {
          prod_adj.append(pid, pid2, ordinal)
        }
      }
    }
  }

  fn action_label(pid : Int32, ordinal : Int32) -> String {
    if ordinal < 0 {
      "Stuttering"
    } else {
      adj.labels[adj.start(pid_to_s[pid]) + ordinal]
    }
  }

  fn takes_edge(
    fc : PreparedFairness,
    source : Int32,
    edge : (Int32, Int32),
  ) -> Bool {
    if edge.1 < 0 {
      return false
    }
    let u = pid_to_s[source]
    fc.took(adj.start(u) + edge.1)
  }

  let p_len = pid_to_s.length()
  if p_len == 0 {
    return None
  }

  // Emerson-Lei iterative fair & accepting SCC search on the product graph
  let worklist = [Array::makei(p_len, i => i)]
  let search = SccSearch::new(p_len)
  let component_of = FixedArray::make(p_len, 0)
  let removed = FixedArray::make(p_len, 0)
  let mut tag = 0
  let mut witness_comp : Array[Int32]? = None

  while !worklist.is_empty() && witness_comp is None {
    let mask = worklist.unsafe_pop()
    search.visit_components(prod_adj, mask, comp => {

      // Check non-triviality (must have at least 1 edge inside comp)
      let mut has_edge = comp.length() >= 2
      if !has_edge {
        let p0 = comp[0]
        for i in prod_adj.start(p0)..<prod_adj.start(p0 + 1) {
          if prod_adj.targets[i] == p0 {
            has_edge = true
            break
          }
        }
      }
      if !has_edge {
        return true
      }

      // 1. Check all GBA acceptance sets F_k
      let mut gba_ok = true
      for acc in gba.accept_sets {
        let mut hit = false
        for p in comp {
          if acc[pid_to_q[p]] {
            hit = true
            break
          }
        }
        if !hit {
          gba_ok = false
          break
        }
      }
      if !gba_ok {
        return true
      }

      // 2. Check all WF / SF fairness obligations on projected Kripke states/edges
      let mut rejected = false
      let mut pruned = false
      tag += 1
      for p in comp {
        component_of[p] = tag
      }
      for fc in fairness {
        let mut taken = false
        for u_p in comp {
          if !fc.enabled[pid_to_s[u_p]] {
            continue
          }
          for i in prod_adj.start(u_p)..<prod_adj.start(u_p + 1) {
            let v_p = prod_adj.targets[i]
            if component_of[v_p] == tag && takes_edge(fc, u_p, prod_adj.edge(i)) {
              taken = true
              break
            }
          }
          if taken {
            break
          }
        }
        if taken {
          continue
        }
        match fc.kind {
          Weak => {
            let mut all_en = true
            for p in comp {
              if !fc.enabled[pid_to_s[p]] {
                all_en = false
                break
              }
            }
            if all_en {
              rejected = true
              break
            }
          }
          Strong => {
            let mut any_en = false
            for p in comp {
              if fc.enabled[pid_to_s[p]] {
                removed[p] = tag
                any_en = true
              }
            }
            if any_en {
              pruned = true
            }
          }
        }
      }

      if rejected {
        return true
      }
      if pruned {
        let remaining = remaining_scc(comp, removed, tag)
        if !remaining.is_empty() {
          worklist.push(remaining)
        }
      } else {
        witness_comp = Some(comp.copy())
        return false
      }
      true
    })
  }

  let comp = match witness_comp {
    Some(c) => c
    None => return None
  }

  // Reconstruct shortest prefix from prod_inits to `comp` + cycle inside `comp`
  let in_comp = Array::make(p_len, false)
  for p in comp {
    in_comp[p] = true
  }
  let all_allowed = Array::make(p_len, true)
  let prefix_path = match
    bfs_path_masked(p_len, prod_adj, all_allowed, prod_inits, in_comp, -1) {
    Some(p) => p
    None => return None
  }
  let entry_pid = prefix_path[prefix_path.length() - 1].0

  // Build a closed walk that visits each acceptance set and satisfies
  // fairness on the loop itself, not only somewhere in the enclosing SCC.
  let cycle_pids : Array[(Int32, Int32)] = []
  let mut cur = entry_pid
  fn visit(target : Int32) -> Unit {
    for step in bfs_shortest_in_scc(p_len, prod_adj, in_comp, cur, target) {
      cycle_pids.push(step)
    }
    cur = target
  }

  for acc in gba.accept_sets {
    if !acc[pid_to_q[entry_pid]] &&
      !cycle_pids.iter().any(step => acc[pid_to_q[step.0]]) {
      for node in comp {
        if acc[pid_to_q[node]] {
          visit(node)
          break
        }
      }
    }
  }
  for fc in fairness {
    let mut required_edge : (Int32, Int32, Int32)? = None
    let mut disabled : Int32? = None
    for u in comp {
      if !fc.enabled[pid_to_s[u]] {
        disabled = Some(u)
      }
      for i in prod_adj.start(u)..<prod_adj.start(u + 1) {
        let edge = prod_adj.edge(i)
        if in_comp[edge.0] && takes_edge(fc, u, edge) {
          required_edge = Some((u, edge.0, edge.1))
          break
        }
      }
      if required_edge is Some(_) {
        break
      }
    }
    match required_edge {
      Some((u, v, action)) => {
        visit(u)
        cycle_pids.push((v, action))
        cur = v
      }
      None if fc.kind == Weak => if disabled is Some(node) { visit(node) }
      None => ()
    }
  }
  if cycle_pids.is_empty() {
    for i in prod_adj.start(entry_pid)..<prod_adj.start(entry_pid + 1) {
      let edge = prod_adj.edge(i)
      if in_comp[edge.0] {
        cycle_pids.push(edge)
        cur = edge.0
        break
      }
    }
  }
  visit(entry_pid)

  // Replay the product walk, and check acceptance and fairness over its
  // periodic part. A reconstruction bug must never return a bogus witness.
  let mut previous : Int32? = None
  for step in prefix_path {
    if previous is Some(from) {
      if !prod_adj.has_step(from, step) {
        raise CheckError("internal error: invalid GBA prefix edge")
      }
    } else if !prod_inits.contains(step.0) {
      raise CheckError("internal error: invalid GBA initial state")
    }
    previous = Some(step.0)
  }
  let mut u = entry_pid
  let visited : Set[Int32] = Set([entry_pid])
  let periodic_edges : Set[(Int32, (Int32, Int32))] = Set([])
  for step in cycle_pids {
    if !prod_adj.has_step(u, step) {
      raise CheckError("internal error: invalid GBA cycle edge")
    }
    periodic_edges.insert((u, step))
    visited.insert(step.0)
    u = step.0
  }
  if cycle_pids.is_empty() || u != entry_pid {
    raise CheckError("internal error: GBA cycle does not close")
  }
  for acc in gba.accept_sets {
    if !visited.iter().any(node => acc[pid_to_q[node]]) {
      raise CheckError("internal error: GBA cycle misses an acceptance set")
    }
  }
  for fc in fairness {
    let taken = periodic_edges
      .iter()
      .any(edge => takes_edge(fc, edge.0, edge.1))
    let requires_action = match fc.kind {
      Weak => visited.iter().all(node => fc.enabled[pid_to_s[node]])
      Strong => visited.iter().any(node => fc.enabled[pid_to_s[node]])
    }
    if requires_action && !taken {
      raise CheckError("internal error: GBA cycle violates WF/SF fairness")
    }
  }

  // Project product path (prefix + cycle) onto Kripke TraceSteps
  let full_kripke : Array[(Int32, String)] = []
  for idx, pair in prefix_path {
    let act = if idx == 0 {
      "Init"
    } else {
      action_label(prefix_path[idx - 1].0, pair.1)
    }
    full_kripke.push((pid_to_s[pair.0], act))
  }
  let loop_start = full_kripke.length()
  let mut pred = entry_pid
  for pair in cycle_pids {
    full_kripke.push((pid_to_s[pair.0], action_label(pred, pair.1)))
    pred = pair.0
  }
  // An accepting walk can change tableau states while the concrete word
  // stays constant. Collapse that witness to a single stuttering step.
  if view_targets is None &&
    has_edge_atoms &&
    full_kripke.iter().all(step => step.0 == full_kripke[0].0) {
    let only = full_kripke[0]
    let steps = build_trace_from_ids(var_names, states, [
      only,
      (only.0, "Stuttering"),
    ])
    return Some((prop_name, steps, Some(1), only.0))
  }
  let steps = build_trace_from_ids(var_names, states, full_kripke)
  Some((prop_name, steps, Some(loop_start), pid_to_s[entry_pid]))
}
