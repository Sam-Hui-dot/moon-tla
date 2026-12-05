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
fn expr_contains_temporal(ctx : EvalCtx, expr : Expr, depth : Int32) -> Bool {
  if depth > 24 {
    return false
  }
  match expr {
    Unary(Always, _)
    | Unary(Eventually, _)
    | Bin(LeadsTo, _, _)
    | StutterAction(_, _) => true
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
    Ident(name) =>
      match ctx.lookup_op(name) {
        Some(d) if d.params.is_empty() =>
          expr_contains_temporal(ctx, d.body, depth + 1)
        _ => false
      }
    _ => false
  }
}

///|
fn intern_ltl_atom(atoms : Array[Expr], expr : Expr) -> Int32 {
  for i, a in atoms {
    if a == expr {
      return i
    }
  }
  let idx = atoms.length()
  atoms.push(expr)
  idx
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
fn expr_to_ltl_nnf(
  ctx : EvalCtx,
  expr : Expr,
  atoms : Array[Expr],
  depth : Int32,
) -> Ltl raise TlaError {
  if depth > 32 {
    raise CheckError("LTL formula nesting depth exceeded")
  }
  if !expr_contains_temporal(ctx, expr, 0) {
    return LAtom(intern_ltl_atom(atoms, expr))
  }
  match expr {
    BoolLit(b) => if b { LTrue } else { LFalse }
    Ident(name) =>
      match ctx.lookup_op(name) {
        Some(d) if d.params.is_empty() =>
          expr_to_ltl_nnf(ctx, d.body, atoms, depth + 1)
        _ => LAtom(intern_ltl_atom(atoms, expr))
      }
    Unary(Not, e) => ltl_not(expr_to_ltl_nnf(ctx, e, atoms, depth + 1))
    Unary(Always, e) =>
      LRelease(LFalse, expr_to_ltl_nnf(ctx, e, atoms, depth + 1))
    Unary(Eventually, e) =>
      LUntil(LTrue, expr_to_ltl_nnf(ctx, e, atoms, depth + 1))
    Bin(And, a, b) =>
      ltl_and(
        expr_to_ltl_nnf(ctx, a, atoms, depth + 1),
        expr_to_ltl_nnf(ctx, b, atoms, depth + 1),
      )
    Bin(Or, a, b) =>
      ltl_or(
        expr_to_ltl_nnf(ctx, a, atoms, depth + 1),
        expr_to_ltl_nnf(ctx, b, atoms, depth + 1),
      )
    Bin(Implies, a, b) =>
      ltl_or(
        ltl_not(expr_to_ltl_nnf(ctx, a, atoms, depth + 1)),
        expr_to_ltl_nnf(ctx, b, atoms, depth + 1),
      )
    Bin(Iff, a, b) => {
      let la = expr_to_ltl_nnf(ctx, a, atoms, depth + 1)
      let lb = expr_to_ltl_nnf(ctx, b, atoms, depth + 1)
      ltl_and(ltl_or(ltl_not(la), lb), ltl_or(ltl_not(lb), la))
    }
    IfThenElse(cond, then_e, else_e) => {
      let condition = expr_to_ltl_nnf(ctx, cond, atoms, depth + 1)
      let yes = expr_to_ltl_nnf(ctx, then_e, atoms, depth + 1)
      let no = expr_to_ltl_nnf(ctx, else_e, atoms, depth + 1)
      ltl_or(ltl_and(condition, yes), ltl_and(ltl_not(condition), no))
    }
    Bin(LeadsTo, a, b) => {
      let la = expr_to_ltl_nnf(ctx, a, atoms, depth + 1)
      let lb = expr_to_ltl_nnf(ctx, b, atoms, depth + 1)
      LRelease(LFalse, ltl_or(ltl_not(la), LUntil(LTrue, lb)))
    }
    ConjList(xs) => {
      let mut acc : Ltl = LTrue
      for x in xs {
        acc = ltl_and(acc, expr_to_ltl_nnf(ctx, x, atoms, depth + 1))
      }
      acc
    }
    DisjList(xs) => {
      let mut acc : Ltl = LFalse
      for x in xs {
        acc = ltl_or(acc, expr_to_ltl_nnf(ctx, x, atoms, depth + 1))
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
fn gba_state_matches_kripke(
  gba : Gba,
  q : Int32,
  s : Int32,
  atom_vals : Array[Array[Bool]],
) -> Bool {
  for k in gba.pos_atoms[q] {
    if !atom_vals[k][s] {
      return false
    }
  }
  for k in gba.neg_atoms[q] {
    if atom_vals[k][s] {
      return false
    }
  }
  true
}

///|
/// Check an arbitrary propositional LTL temporal property using GPVW GBA product graph
/// + Emerson-Lei iterative fair SCC pruning, returning a fair lasso counterexample if violated.
fn check_general_ltl_gba(
  ctx : EvalCtx,
  var_names : Array[String],
  states : Array[StoredState],
  adj : Array[Array[(Int32, String)]],
  init_ids : Array[Int32],
  prop_name : String,
  expr : Expr,
  fairness : Array[PreparedFairness],
) -> (String, Array[TraceStep], Int32?, Int32)? raise TlaError {
  let n = states.length()
  let atoms : Array[Expr] = []
  let phi_ltl = expr_to_ltl_nnf(ctx, expr, atoms, 0)
  let neg_phi = ltl_not(phi_ltl)
  let gba = build_gba(neg_phi)
  if gba.num_states == 0 || gba.init_states.is_empty() {
    return None
  }

  // Evaluate each unique atomic state predicate once per Kripke state
  let atom_vals : Array[Array[Bool]] = []
  for a in atoms {
    let vals = Array::make(n, false)
    for s = 0; s < n; s = s + 1 {
      vals[s] = eval_state_pred_ctx(ctx, states[s].vals, a, prop_name)
    }
    atom_vals.push(vals)
  }

  // Build reachable product graph via BFS from (s_init, q_init)
  let pair_to_pid : Map[(Int32, Int32), Int32] = Map([])
  let pid_to_s : Array[Int32] = []
  let pid_to_q : Array[Int32] = []
  let prod_adj : Array[Array[(Int32, String)]] = []
  let prod_inits : Array[Int32] = []
  let queue : Array[Int32] = []

  for s in init_ids {
    for q in gba.init_states {
      if gba_state_matches_kripke(gba, q, s, atom_vals) {
        let key = (s, q)
        if !pair_to_pid.contains(key) {
          let pid = pid_to_s.length()
          pair_to_pid[key] = pid
          pid_to_s.push(s)
          pid_to_q.push(q)
          prod_adj.push([])
          prod_inits.push(pid)
          queue.push(pid)
        }
      }
    }
  }

  let mut head = 0
  while head < queue.length() {
    let pid = queue[head]
    head += 1
    let s = pid_to_s[pid]
    let q = pid_to_q[pid]
    let next_qs = gba.transitions[q]

    // Real Kripke transitions
    for edge in adj[s] {
      let s2 = edge.0
      let act = edge.1
      for q2 in next_qs {
        if gba_state_matches_kripke(gba, q2, s2, atom_vals) {
          let key = (s2, q2)
          let pid2 = match pair_to_pid.get(key) {
            Some(id) => id
            None => {
              let id = pid_to_s.length()
              pair_to_pid[key] = id
              pid_to_s.push(s2)
              pid_to_q.push(q2)
              prod_adj.push([])
              queue.push(id)
              id
            }
          }
          prod_adj[pid].push((pid2, act))
        }
      }
    }
    // TLA+ stuttering step (s -> s)
    for q2 in next_qs {
      if gba_state_matches_kripke(gba, q2, s, atom_vals) {
        let key = (s, q2)
        let pid2 = match pair_to_pid.get(key) {
          Some(id) => id
          None => {
            let id = pid_to_s.length()
            pair_to_pid[key] = id
            pid_to_s.push(s)
            pid_to_q.push(q2)
            prod_adj.push([])
            queue.push(id)
            id
          }
        }
        prod_adj[pid].push((pid2, "Stuttering"))
      }
    }
  }

  let p_len = pid_to_s.length()
  if p_len == 0 {
    return None
  }

  // Emerson-Lei iterative fair & accepting SCC search on the product graph
  let all_allowed = Array::make(p_len, true)
  let worklist : Array[Array[Bool]] = [all_allowed]
  let mut witness_comp : Array[Int32]? = None

  while !worklist.is_empty() && witness_comp is None {
    let mask = worklist.unsafe_pop()
    let sccs = tarjan_scc_masked(p_len, prod_adj, mask)
    for comp in sccs {
      let in_comp = Array::make(p_len, false)
      for p in comp {
        in_comp[p] = true
      }

      // Check non-triviality (must have at least 1 edge inside comp)
      let mut has_edge = comp.length() >= 2
      if !has_edge {
        let p0 = comp[0]
        for e in prod_adj[p0] {
          if e.0 == p0 {
            has_edge = true
            break
          }
        }
      }
      if !has_edge {
        continue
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
        continue
      }

      // 2. Check all WF / SF fairness obligations on projected Kripke states/edges
      let mut rejected = false
      let mut pruned = false
      let next_mask = in_comp.copy()
      for fc in fairness {
        let mut taken = false
        for u_p in comp {
          let su = pid_to_s[u_p]
          for e in prod_adj[u_p] {
            let v_p = e.0
            if in_comp[v_p] && fc.taken_edges.contains((su, pid_to_s[v_p])) {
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
                next_mask[p] = false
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
        continue
      }
      if pruned {
        let mut rem = 0
        for p in comp {
          if next_mask[p] {
            rem += 1
          }
        }
        if rem > 0 {
          worklist.push(next_mask)
        }
      } else {
        witness_comp = Some(comp)
        break
      }
    }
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
  let prefix_path = match
    bfs_path_masked(p_len, prod_adj, all_allowed, prod_inits, in_comp) {
    Some(p) => p
    None => return None
  }
  let entry_pid = prefix_path[prefix_path.length() - 1].0

  // Build a closed walk that visits each acceptance set and satisfies
  // fairness on the loop itself, not only somewhere in the enclosing SCC.
  let cycle_pids : Array[(Int32, String)] = []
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
    let mut required_edge : (Int32, Int32, String)? = None
    let mut disabled : Int32? = None
    for u in comp {
      if !fc.enabled[pid_to_s[u]] {
        disabled = Some(u)
      }
      for edge in prod_adj[u] {
        if in_comp[edge.0] &&
          fc.taken_edges.contains((pid_to_s[u], pid_to_s[edge.0])) {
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
    for edge in prod_adj[entry_pid] {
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
      if !prod_adj[from].contains(step) {
        raise CheckError("internal error: invalid GBA prefix edge")
      }
    } else if !prod_inits.contains(step.0) {
      raise CheckError("internal error: invalid GBA initial state")
    }
    previous = Some(step.0)
  }
  let mut u = entry_pid
  let visited : Set[Int32] = Set([entry_pid])
  let periodic_edges : Set[(Int32, Int32)] = Set([])
  for step in cycle_pids {
    if !prod_adj[u].contains(step) {
      raise CheckError("internal error: invalid GBA cycle edge")
    }
    periodic_edges.insert((pid_to_s[u], pid_to_s[step.0]))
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
    let taken = periodic_edges.iter().any(edge => fc.taken_edges.contains(edge))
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
    let act = if idx == 0 { "Init" } else { pair.1 }
    full_kripke.push((pid_to_s[pair.0], act))
  }
  let loop_start = full_kripke.length()
  for pair in cycle_pids {
    full_kripke.push((pid_to_s[pair.0], pair.1))
  }
  let steps = build_trace_from_ids(var_names, states, full_kripke)
  Some((prop_name, steps, Some(loop_start), pid_to_s[entry_pid]))
}
