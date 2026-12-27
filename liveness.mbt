///|
// Reuse the traversal workspace across strong-fairness pruning rounds.
priv struct SccSearch {
  indices : FixedArray[Int32]
  lowlink : FixedArray[Int32]
  membership : FixedArray[Int32]
  on_stack : FixedArray[Bool]
  mut epoch : Int32
}

///|
fn SccSearch::new(n : Int32) -> SccSearch {
  {
    indices: FixedArray::make(n, -1),
    lowlink: FixedArray::make(n, 0),
    membership: FixedArray::make(n, 0),
    on_stack: FixedArray::make(n, false),
    epoch: 0,
  }
}

///|
// The callback borrows a single scratch component in Tarjan pop order.
// Copy only components retained for a witness. Returning false ends the search.
fn[L] SccSearch::visit_components(
  self : SccSearch,
  adj : LiveGraph[L],
  allowed : Array[Int32],
  visit : (Array[Int32]) -> Bool,
) -> Unit {
  self.epoch += 1
  let epoch = self.epoch
  for v in allowed {
    self.membership[v] = epoch
    self.indices[v] = -1
  }
  let stack : Array[Int32] = []
  let path : Array[Int32] = []
  let offsets : Array[Int32] = []
  let component : Array[Int32] = []
  let mut index = 0
  fn enter(v : Int32) -> Unit {
    self.indices[v] = index
    self.lowlink[v] = index
    index += 1
    stack.push(v)
    self.on_stack[v] = true
    path.push(v)
    offsets.push(adj.start(v))
  }
  for root in allowed {
    if self.indices[root] != -1 {
      continue
    }
    enter(root)
    while !path.is_empty() {
      let frame = path.length() - 1
      let v = path[frame]
      let offset = offsets[frame]
      if offset < adj.start(v + 1) {
        offsets[frame] = offset + 1
        let w = adj.targets[offset]
        if self.membership[w] == epoch {
          if self.indices[w] == -1 {
            enter(w)
          } else if self.on_stack[w] {
            self.lowlink[v] = self.lowlink[v].min(self.indices[w])
          }
        }
        continue
      }
      ignore(path.unsafe_pop())
      ignore(offsets.unsafe_pop())
      if frame > 0 {
        let parent = path[frame - 1]
        self.lowlink[parent] = self.lowlink[parent].min(self.lowlink[v])
      }
      if self.lowlink[v] == self.indices[v] {
        component.clear()
        while true {
          let w = stack.unsafe_pop()
          self.on_stack[w] = false
          component.push(w)
          if w == v {
            break
          }
        }
        if !visit(component) {
          for w in stack {
            self.on_stack[w] = false
          }
          return
        }
      }
    }
  }
}

///|
fn remaining_scc(
  comp : Array[Int32],
  removed : FixedArray[Int32],
  tag : Int32,
) -> Array[Int32] {
  let remaining = comp.filter(v => removed[v] != tag)
  // Match the original graph-index order for lasso selection.
  remaining.sort()
  remaining
}

///|
/// Precomputed enabledness and non-stuttering taken transitions for one `WF_v(A)` / `SF_v(A)` obligation.
priv struct PreparedFairness {
  kind : FairnessKind
  enabled : Array[Bool]
  // One bit per concrete BFS edge, including parallel edges under VIEW.
  taken : FixedArray[UInt32]
}

///|
fn PreparedFairness::new(
  kind : FairnessKind,
  n : Int32,
  edges : Int32,
) -> PreparedFairness {
  {
    kind,
    enabled: Array::make(n, false),
    taken: FixedArray::make((edges + 31) >> 5, 0U),
  }
}

///|
fn PreparedFairness::mark(self : PreparedFairness, i : Int32) -> Unit {
  self.taken[i >> 5] = self.taken[i >> 5] | (1U << (i & 31))
}

///|
fn PreparedFairness::took(self : PreparedFairness, i : Int32) -> Bool {
  (self.taken[i >> 5] & (1U << (i & 31))) != 0U
}

///|
fn PreparedFairness::took_self_loop(
  self : PreparedFairness,
  adj : LiveGraph[String],
  v : Int32,
) -> Bool {
  for i in adj.start(v)..<adj.start(v + 1) {
    if adj.targets[i] == v && self.took(i) {
      return true
    }
  }
  false
}

///|
fn eval_vars_val(
  ctx : EvalCtx,
  state : Array[TlaVal],
  vars_expr : Expr,
) -> TlaVal raise TlaError {
  let sctx : EvalCtx = {
    defs: ctx.defs,
    action_params: ctx.action_params,
    consts: ctx.consts,
    var_index: ctx.var_index,
    curr: Some(state),
    next: None,
    locals: ctx.locals,
    local_ops: ctx.local_ops,
    at_val: None,
    final_stats: None,
    edge_cache: None,
    depth: 0,
  }
  eval_expr(sctx, vars_expr)
}

///|
fn prepare_fairness(
  ctx : EvalCtx,
  states : Array[StoredState],
  var_names : Array[String],
  fp_to_id : SearchIndex,
  sym_spec : SymmetrySpec,
  view : Expr?,
  adj : LiveGraph[String],
  view_targets : Map[(Int32, Int32), Array[TlaVal]]?,
  constraints : Array[Expr],
  action_constraints : Array[Expr],
  next_expr : Expr,
  fairness : Array[FairnessClause],
  branches : FairBranches?,
) -> Array[PreparedFairness] raise TlaError {
  let n = states.length()
  let prepared : Array[PreparedFairness] = []
  let plans = []
  let concrete = view is None && sym_spec.groups.is_empty()
  for fi, fc in fairness {
    let fctx = ctx.with_locals(fc.bindings)
    let slots = []
    let projection = try {
      collect_unchanged_vars(fctx, fc.vars_expr, slots, pure_value=true)
      Some(slots)
    } catch {
      _ => None
    }
    let obligation = PreparedFairness::new(fc.kind, n, adj.targets.length())
    prepared.push(obligation)
    // Edges from a complete unfiltered branch prove enabledness. Taking
    // an action is relational: mark other branches reaching the same state
    // too, including parallel edges with different labels.
    if branches is Some(b) &&
      b.ranges.get(fi) is Some((lo, hi)) &&
      projection is Some(indices) {
      let taken = FixedArray::make(n, -1)
      for u in 0..<n {
        let start = adj.start(u)
        let end = adj.start(u + 1)
        for k in start..<end {
          let origin = b.edges[k]
          if origin >= lo && origin < hi {
            let w = adj.targets[k]
            if indices.any(slot => states[u].vals[slot] != states[w].vals[slot]) {
              obligation.enabled[u] = true
              taken[w] = u
            }
          }
        }
        if obligation.enabled[u] {
          for k in start..<end {
            if taken[adj.targets[k]] == u {
              obligation.mark(k)
            }
          }
        }
      }
      continue
    }
    // A subaction without a proven branch can have successors outside Next.
    if concrete &&
      constraints.is_empty() &&
      action_constraints.is_empty() &&
      fc.bindings.is_empty() &&
      fc.action_expr == next_expr &&
      projection is Some(indices) {
      for u in 0..<n {
        let curr = states[u].vals
        for k in adj.start(u)..<adj.start(u + 1) {
          let target = states[adj.targets[k]].vals
          if indices.any(slot => curr[slot] != target[slot]) {
            obligation.enabled[u] = true
            obligation.mark(k)
          }
        }
      }
      continue
    }
    // Specialize a state-parameterized action once per obligation. Keep
    // flexible arguments as expressions, including under prime. A failed
    // specialization must still use the original solver and error order.
    let (scope, action) = if projection is Some(_) &&
      fc.action_expr is Call(name, args) &&
      fctx.lookup_op(name) is Some(op) &&
      op.operator_params.is_empty() &&
      args.length() == op.params.length() &&
      fctx.substitute_args(op, args) {
      bind_action_expr(fctx, op, args) catch {
        _ => (fctx, fc.action_expr)
      }
    } else {
      (fctx, fc.action_expr)
    }
    let plan = prepare_search_actions(
      scope,
      action,
      var_names.length(),
      compile_guards=true,
    )
    plans.push((fc, fctx, projection, plan, obligation))
  }
  if plans.is_empty() {
    return prepared
  }
  let candidates = if plans.any(p => p.2 is None) {
    states.map(st => st.vals)
  } else {
    []
  }
  // Stamp targets once per large concrete row, then intersect with Next
  // in linear time. Small rows need neither fingerprints nor a target map.
  let marked = FixedArray::make(if concrete { n } else { 0 }, 0)
  let mut stamp = 0
  for u in 0..<n {
    let curr = states[u].vals
    let start = adj.start(u)
    let end = adj.start(u + 1)
    let wide = concrete && end - start > 12
    let mut previous : StateFingerprints? = None
    for (fc, fctx, slots, plan, obligation) in plans {
      guard slots is Some(indices) else {
        // A projection may not determine a complete concrete successor.
        let taken = Bin(
          And,
          Unary(Not, Unary(Unchanged, fc.vars_expr)),
          fc.action_expr,
        )
        for k in start..<end {
          let target = ltl_edge_target(states, adj, view_targets, u, k - start)
          if eval_edge_pred_ctx(fctx, curr, target, taken, "fairness action") {
            obligation.enabled[u] = true
            obligation.mark(k)
          }
        }
        if !obligation.enabled[u] {
          obligation.enabled[u] = action_enabled(
            fctx,
            curr,
            fc.action_expr,
            vars=fc.vars_expr,
            candidates~,
            names=var_names,
          )
        }
        continue
      }
      if wide {
        stamp += 1
      }
      visit_search_actions(plan, fctx, curr, fc.action_expr, var_names, (
        _,
        next_vals,
      ) => {
        if indices.any(slot => curr[slot] != next_vals[slot]) {
          // ENABLED is existential even when a constraint removes every edge.
          obligation.enabled[u] = true
          if constraints_hold(ctx, next_vals, constraints) &&
            action_constraints_hold(ctx, curr, next_vals, action_constraints) {
            if wide {
              if previous is None {
                previous = cache_state_components(curr)
              }
              let fp = model_fingerprint(
                ctx,
                next_vals,
                sym_spec,
                view,
                previous?,
              )
              if fp_to_id.get(fp) is Some(w) {
                marked[w] = stamp
              }
            } else if concrete {
              // Once a value matches, equal parallel transitions have the
              // same ID. Avoid further structural comparisons for this result.
              let mut found = -1
              for k in start..<end {
                let w = adj.targets[k]
                if found < 0 && states[w].vals == next_vals {
                  found = w
                }
                if found == w {
                  obligation.mark(k)
                }
              }
            } else {
              for k in start..<end {
                let target = ltl_edge_target(
                  states,
                  adj,
                  view_targets,
                  u,
                  k - start,
                )
                if target == next_vals {
                  obligation.mark(k)
                }
              }
            }
          }
        }
        true
      })
      if wide && obligation.enabled[u] {
        for k in start..<end {
          if marked[adj.targets[k]] == stamp {
            obligation.mark(k)
          }
        }
      }
    }
  }
  prepared
}

///|
fn has_taken_edge_in_comp(
  adj : LiveGraph[String],
  comp : Array[Int32],
  in_comp : FixedArray[Int32],
  tag : Int32,
  fairness : PreparedFairness,
) -> Bool {
  for u in comp {
    if !fairness.enabled[u] {
      continue
    }
    for i in adj.start(u)..<adj.start(u + 1) {
      let w = adj.targets[i]
      if in_comp[w] == tag && fairness.took(i) {
        return true
      }
    }
  }
  false
}

///|
/// Emerson-Lei iterative SCC fairness pruning.
/// Returns all maximal SCCs inside `allowed` that admit an infinite execution
/// satisfying every `WF_v(A)` and `SF_v(A)` obligation.
fn find_fair_sccs(
  n : Int32,
  adj : LiveGraph[String],
  allowed : Array[Bool],
  fairness : Array[PreparedFairness],
) -> Array[Array[Int32]] {
  let fair_sccs : Array[Array[Int32]] = []
  let seeds = []
  for v, yes in allowed {
    if yes {
      seeds.push(v)
    }
  }
  let worklist = [seeds]
  let search = SccSearch::new(n)
  let in_comp = FixedArray::make(n, 0)
  let removed = FixedArray::make(n, 0)
  let mut tag = 0

  while !worklist.is_empty() {
    let mask = worklist.unsafe_pop()
    search.visit_components(adj, mask, comp => {
      if comp.length() == 1 {
        let v = comp[0]
        // A VIEW quotient can have a non-stuttering edge back to the same node.
        let mut blocked_by_fairness = false
        for fc in fairness {
          if fc.enabled[v] && !fc.took_self_loop(adj, v) {
            blocked_by_fairness = true
            break
          }
        }
        if !blocked_by_fairness {
          fair_sccs.push(comp.copy())
        }
        return true
      }

      // Multi-state SCC (|C| >= 2)
      tag += 1
      for v in comp {
        in_comp[v] = tag
      }

      let mut rejected = false
      let mut pruned = false

      for fc in fairness {
        if has_taken_edge_in_comp(adj, comp, in_comp, tag, fc) {
          continue
        }
        match fc.kind {
          Weak => {
            // WF fails iff EVERY state in C has the action enabled
            let mut all_enabled = true
            for v in comp {
              if !fc.enabled[v] {
                all_enabled = false
                break
              }
            }
            if all_enabled {
              rejected = true
              break
            }
          }
          Strong => {
            // SF fails if ANY state in C has the action enabled without being taken;
            // prune all enabled states and re-run Tarjan on the remaining subgraph.
            let mut any_enabled = false
            for v in comp {
              if fc.enabled[v] {
                removed[v] = tag
                any_enabled = true
              }
            }
            if any_enabled {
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
        fair_sccs.push(comp.copy())
      }
      true
    })
  }
  fair_sccs
}

///|
/// Find shortest path inside `allowed` subgraph from any state in `starts` to any state in `targets`.
fn[L] bfs_path_masked(
  n : Int32,
  adj : LiveGraph[L],
  allowed : Array[Bool],
  starts : Array[Int32],
  is_target : Array[Bool],
  initial_label : L,
) -> Array[(Int32, L)]? {
  let visited : Array[Bool] = Array::make(n, false)
  let parent : Array[Int32] = Array::make(n, -1)
  let parent_act : Array[L] = Array::make(n, initial_label)
  let queue : Array[Int32] = []
  for s in starts {
    if allowed[s] && !visited[s] {
      visited[s] = true
      if is_target[s] {
        return Some([(s, initial_label)])
      }
      queue.push(s)
    }
  }
  let mut head = 0
  let mut found = -1
  while head < queue.length() {
    let u = queue[head]
    head += 1
    for i in adj.start(u)..<adj.start(u + 1) {
      let w = adj.targets[i]
      let act = adj.labels[i]
      if allowed[w] && !visited[w] {
        visited[w] = true
        parent[w] = u
        parent_act[w] = act
        if is_target[w] {
          found = w
          break
        }
        queue.push(w)
      }
    }
    if found >= 0 {
      break
    }
  }
  if found < 0 {
    return None
  }
  let rev : Array[(Int32, L)] = []
  let mut cur = found
  while cur >= 0 {
    rev.push((cur, parent_act[cur]))
    cur = parent[cur]
  }
  let path : Array[(Int32, L)] = []
  for i = rev.length() - 1; i >= 0; i = i - 1 {
    path.push(rev[i])
  }
  Some(path)
}

///|
/// Find shortest path inside `in_scc` from `src` to `dst` (excluding `src` itself).
fn[L] bfs_shortest_in_scc(
  n : Int32,
  adj : LiveGraph[L],
  in_scc : Array[Bool],
  src : Int32,
  dst : Int32,
) -> Array[(Int32, L)] {
  if src == dst {
    return []
  }
  let visited : Array[Bool] = Array::make(n, false)
  let parent : Array[Int32] = Array::make(n, -1)
  let parent_act : Array[L?] = Array::make(n, None)
  let queue : Array[Int32] = [src]
  visited[src] = true
  let mut head = 0
  let mut found = false
  while head < queue.length() && !found {
    let u = queue[head]
    head += 1
    for i in adj.start(u)..<adj.start(u + 1) {
      let w = adj.targets[i]
      if in_scc[w] && !visited[w] {
        visited[w] = true
        parent[w] = u
        parent_act[w] = Some(adj.labels[i])
        if w == dst {
          found = true
          break
        }
        queue.push(w)
      }
    }
  }
  if !found {
    return []
  }
  let rev : Array[(Int32, L)] = []
  let mut cur = dst
  while cur != src && cur >= 0 {
    rev.push((cur, parent_act[cur].unwrap()))
    cur = parent[cur]
  }
  let out : Array[(Int32, L)] = []
  for i = rev.length() - 1; i >= 0; i = i - 1 {
    out.push(rev[i])
  }
  out
}

///|
/// Find a fair cycle starting and ending at `anchor` inside `comp`.
/// Visits a taken edge or a disabling state for each fairness obligation
/// that needs a witness, otherwise choosing a short cycle or stuttering loop.
fn find_fair_cycle_in_scc(
  n : Int32,
  adj : LiveGraph[String],
  comp : Array[Int32],
  in_scc : Array[Bool],
  anchor : Int32,
  fairness : Array[PreparedFairness],
) -> Array[(Int32, String)] {
  let cycle : Array[(Int32, String)] = []
  let mut cur = anchor
  fn visit(target : Int32) -> Unit {
    for step in bfs_shortest_in_scc(n, adj, in_scc, cur, target) {
      cycle.push(step)
    }
    cur = target
  }
  for fc in fairness {
    let mut disabled = None
    let mut picked : (Int32, Int32, String)? = None
    for u in comp {
      if disabled is None && !fc.enabled[u] {
        disabled = Some(u)
      }
      for i in adj.start(u)..<adj.start(u + 1) {
        let w = adj.targets[i]
        if in_scc[w] && fc.took(i) {
          picked = Some((u, w, adj.labels[i]))
          break
        }
      }
      if picked is Some(_) {
        break
      }
    }
    match picked {
      Some((u, w, action)) => {
        visit(u)
        cycle.push((w, action))
        cur = w
      }
      None if fc.kind == Weak => if disabled is Some(u) { visit(u) }
      None => ()
    }
  }

  if !cycle.is_empty() {
    visit(anchor)
    return cycle
  }

  if comp.length() == 1 {
    for i in adj.start(anchor)..<adj.start(anchor + 1) {
      if adj.targets[i] == anchor {
        return [(anchor, adj.labels[i])]
      }
    }
    return [(anchor, "Stutter")]
  }

  // Shortest non-empty cycle from anchor back to anchor
  let visited : Array[Bool] = Array::make(n, false)
  let parent : Array[Int32] = Array::make(n, -1)
  let parent_act : Array[String] = Array::make(n, "")
  let queue : Array[Int32] = []
  for i in adj.start(anchor)..<adj.start(anchor + 1) {
    let w = adj.targets[i]
    if in_scc[w] && !visited[w] {
      visited[w] = true
      parent[w] = anchor
      parent_act[w] = adj.labels[i]
      queue.push(w)
    }
  }
  let mut head = 0
  let mut back_from = -1
  let mut back_act = ""
  while head < queue.length() {
    let u = queue[head]
    head += 1
    for i in adj.start(u)..<adj.start(u + 1) {
      let w = adj.targets[i]
      if w == anchor {
        back_from = u
        back_act = adj.labels[i]
        break
      }
      if in_scc[w] && !visited[w] {
        visited[w] = true
        parent[w] = u
        parent_act[w] = adj.labels[i]
        queue.push(w)
      }
    }
    if back_from >= 0 {
      break
    }
  }
  if back_from < 0 {
    return [(anchor, "Stutter")]
  }
  let rev : Array[(Int32, String)] = []
  let mut cur = back_from
  while cur != anchor && cur >= 0 {
    rev.push((cur, parent_act[cur]))
    cur = parent[cur]
  }
  let cycle : Array[(Int32, String)] = []
  for i = rev.length() - 1; i >= 0; i = i - 1 {
    cycle.push(rev[i])
  }
  cycle.push((anchor, back_act))
  cycle
}

///|
/// Check for a fair infinite execution avoiding `goal` starting from any state in `start_ids`.
fn find_avoidance_lasso(
  var_names : Array[String],
  states : Array[StoredState],
  adj : LiveGraph[String],
  start_ids : Array[Int32],
  goal_holds : Array[Bool],
  fairness : Array[PreparedFairness],
) -> (Array[TraceStep], Int32?, Int32)? {
  let n = states.length()
  let allowed : Array[Bool] = Array::make(n, false)
  for i = 0; i < n; i = i + 1 {
    allowed[i] = !goal_holds[i]
  }
  if start_ids.is_empty() {
    return None
  }
  let fair_sccs = find_fair_sccs(n, adj, allowed, fairness)
  if fair_sccs.is_empty() {
    return None
  }
  let bad_target : Array[Bool] = Array::make(n, false)
  let scc_of : Array[Int32] = Array::make(n, -1)
  for ci = 0; ci < fair_sccs.length(); ci = ci + 1 {
    for v in fair_sccs[ci] {
      bad_target[v] = true
      scc_of[v] = ci
    }
  }
  match bfs_path_masked(n, adj, allowed, start_ids, bad_target, "") {
    None => None
    Some(suffix) => {
      let start_id = suffix[0].0
      let anchor = suffix[suffix.length() - 1].0
      let rev_prefix : Array[(Int32, String)] = []
      let mut cur = start_id
      while cur >= 0 {
        rev_prefix.push((cur, states[cur].action))
        cur = states[cur].parent
      }
      let combined : Array[(Int32, String)] = []
      for i = rev_prefix.length() - 1; i >= 0; i = i - 1 {
        combined.push(rev_prefix[i])
      }
      for i = 1; i < suffix.length(); i = i + 1 {
        combined.push(suffix[i])
      }
      let loop_step = combined.length()
      let ci = scc_of[anchor]
      let comp = if ci >= 0 { fair_sccs[ci] } else { [anchor] }
      let in_scc : Array[Bool] = Array::make(n, false)
      for v in comp {
        in_scc[v] = true
      }
      let cycle = find_fair_cycle_in_scc(n, adj, comp, in_scc, anchor, fairness)
      for step in cycle {
        combined.push(step)
      }
      let trace = build_trace_from_ids(var_names, states, combined)
      Some((trace, Some(loop_step), anchor))
    }
  }
}

///|
/// Check for a fair infinite execution that visits `~stable` infinitely often
/// (violating `<>[]stable` or `[](trigger => <>[]stable)`).
fn find_instability_lasso(
  var_names : Array[String],
  states : Array[StoredState],
  adj : LiveGraph[String],
  start_ids : Array[Int32],
  stable_holds : Array[Bool],
  fairness : Array[PreparedFairness],
) -> (Array[TraceStep], Int32?, Int32)? {
  let n = states.length()
  let all_allowed : Array[Bool] = Array::make(n, true)
  let fair_sccs = find_fair_sccs(n, adj, all_allowed, fairness)
  let bad_target : Array[Bool] = Array::make(n, false)
  let scc_of : Array[Int32] = Array::make(n, -1)
  for ci = 0; ci < fair_sccs.length(); ci = ci + 1 {
    let comp = fair_sccs[ci]
    let mut has_unstable = false
    for v in comp {
      if !stable_holds[v] {
        has_unstable = true
        break
      }
    }
    if has_unstable {
      for v in comp {
        if !stable_holds[v] {
          bad_target[v] = true
          scc_of[v] = ci
        }
      }
    }
  }
  match bfs_path_masked(n, adj, all_allowed, start_ids, bad_target, "") {
    None => None
    Some(suffix) => {
      let start_id = suffix[0].0
      let anchor = suffix[suffix.length() - 1].0
      let rev_prefix : Array[(Int32, String)] = []
      let mut cur = start_id
      while cur >= 0 {
        rev_prefix.push((cur, states[cur].action))
        cur = states[cur].parent
      }
      let combined : Array[(Int32, String)] = []
      for i = rev_prefix.length() - 1; i >= 0; i = i - 1 {
        combined.push(rev_prefix[i])
      }
      for i = 1; i < suffix.length(); i = i + 1 {
        combined.push(suffix[i])
      }
      let loop_step = combined.length()
      let ci = scc_of[anchor]
      let comp = if ci >= 0 { fair_sccs[ci] } else { [anchor] }
      let in_scc : Array[Bool] = Array::make(n, false)
      for v in comp {
        in_scc[v] = true
      }
      let cycle = find_fair_cycle_in_scc(n, adj, comp, in_scc, anchor, fairness)
      for step in cycle {
        combined.push(step)
      }
      let trace = build_trace_from_ids(var_names, states, combined)
      Some((trace, Some(loop_step), anchor))
    }
  }
}

///|
fn temporal_predicate(
  ctx : EvalCtx,
  expr : Expr,
  label : String,
) -> SearchPredicate {
  match compile_search_predicate(ctx, expr, label, { val: 512, }) {
    Some(predicate) => predicate
    None => state => eval_state_pred_ctx(ctx, state, expr, label)
  }
}

///|
fn eval_state_pred_ctx(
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
    locals: ctx.locals,
    local_ops: ctx.local_ops,
    at_val: None,
    final_stats: None,
    edge_cache: None,
    depth: 0,
  }
  expect_bool(eval_expr(sctx, expr), label)
}

///|
fn eval_edge_pred_ctx(
  ctx : EvalCtx,
  source : Array[TlaVal],
  target : Array[TlaVal],
  expr : Expr,
  label : String,
) -> Bool raise TlaError {
  let slots = target.map(v => Some(v))
  let edge = {
    ..ctx,
    curr: Some(source),
    edge_cache: Some({
      slots,
      target,
      projections: Array::make(2 * target.length(), None),
    }),
    next: Some(slots),
    depth: 0,
  }
  expect_bool(eval_expr(edge, expr), label)
}

///|
fn expr_requires_ltl_graph(ctx : EvalCtx, expr : Expr) -> Bool {
  expr_contains_temporal(ctx, expr, 0) || expr_reads_next(ctx, expr)
}

///|
fn check_temporal_expr(
  ctx : EvalCtx,
  var_names : Array[String],
  states : Array[StoredState],
  adj : LiveGraph[String],
  init_ids : Array[Int32],
  all_ids : Array[Int32],
  prop_name : String,
  expr : Expr,
  fairness : Array[PreparedFairness],
  depth : Int32,
  view_targets : Map[(Int32, Int32), Array[TlaVal]]?,
) -> (String, Array[TraceStep], Int32?, Int32)? raise TlaError {
  if depth > 16 {
    raise CheckError("temporal property '\{prop_name}' nesting depth exceeded")
  }
  let n = states.length()
  match expr {
    ForAll(groups, body) => {
      let combos = expand_bound_groups(ctx, groups)
      for combo in combos {
        let sub = ctx.with_locals(combo.0)
        match
          check_temporal_expr(
            sub,
            var_names,
            states,
            adj,
            init_ids,
            all_ids,
            prop_name,
            body,
            fairness,
            depth + 1,
            view_targets,
          ) {
          Some(res) => return Some(res)
          None => ()
        }
      }
      None
    }
    Bin(And, a, b) => {
      match
        check_temporal_expr(
          ctx,
          var_names,
          states,
          adj,
          init_ids,
          all_ids,
          prop_name,
          a,
          fairness,
          depth + 1,
          view_targets,
        ) {
        Some(res) => return Some(res)
        None => ()
      }
      check_temporal_expr(
        ctx,
        var_names,
        states,
        adj,
        init_ids,
        all_ids,
        prop_name,
        b,
        fairness,
        depth + 1,
        view_targets,
      )
    }
    ConjList(items) => {
      for it in items {
        match
          check_temporal_expr(
            ctx,
            var_names,
            states,
            adj,
            init_ids,
            all_ids,
            prop_name,
            it,
            fairness,
            depth + 1,
            view_targets,
          ) {
          Some(res) => return Some(res)
          None => ()
        }
      }
      None
    }
    Ident(alias_name) =>
      match ctx.lookup_op(alias_name) {
        Some(d) if d.params.is_empty() =>
          check_temporal_expr(
            ctx,
            var_names,
            states,
            adj,
            init_ids,
            all_ids,
            prop_name,
            d.body,
            fairness,
            depth + 1,
            view_targets,
          )
        _ => {
          for i = 0; i < n; i = i + 1 {
            if !eval_state_pred_ctx(ctx, states[i].vals, expr, prop_name) {
              let trace = reconstruct_bfs_trace(var_names, states, i)
              return Some((prop_name, trace, None, i))
            }
          }
          None
        }
      }
    // <>[]P => []<>Q (strong fairness / persistence-to-recurrence implication)
    Bin(
      Implies,
      Unary(Eventually, Unary(Always, p)),
      Unary(Always, Unary(Eventually, q)),
    ) => {
      if expr_requires_ltl_graph(ctx, p) || expr_requires_ltl_graph(ctx, q) {
        return check_general_ltl_gba(
          ctx,
          var_names,
          states,
          adj,
          init_ids,
          prop_name,
          expr,
          fairness,
          view_targets?,
        )
      }
      let goal_holds : Array[Bool] = Array::make(n, false)
      for i = 0; i < n; i = i + 1 {
        let ph = eval_state_pred_ctx(ctx, states[i].vals, p, prop_name)
        let qh = eval_state_pred_ctx(ctx, states[i].vals, q, prop_name)
        // Violated iff a fair SCC stays in (P /\ ~Q) forever
        goal_holds[i] = !(ph && !qh)
      }
      match
        find_avoidance_lasso(
          var_names, states, adj, all_ids, goal_holds, fairness,
        ) {
        Some((trace, loop_idx, anchor)) =>
          Some((prop_name, trace, loop_idx, anchor))
        None => None
      }
    }
    // [](P => <>[]Q) (triggered eventual stability)
    Unary(Always, Bin(Implies, p, Unary(Eventually, Unary(Always, q)))) => {
      if expr_requires_ltl_graph(ctx, p) || expr_requires_ltl_graph(ctx, q) {
        return check_general_ltl_gba(
          ctx,
          var_names,
          states,
          adj,
          init_ids,
          prop_name,
          expr,
          fairness,
          view_targets?,
        )
      }
      let triggers : Array[Int32] = []
      let q_holds : Array[Bool] = Array::make(n, false)
      for i = 0; i < n; i = i + 1 {
        q_holds[i] = eval_state_pred_ctx(ctx, states[i].vals, q, prop_name)
        if eval_state_pred_ctx(ctx, states[i].vals, p, prop_name) {
          triggers.push(i)
        }
      }
      match
        find_instability_lasso(
          var_names, states, adj, triggers, q_holds, fairness,
        ) {
        Some((trace, loop_idx, anchor)) =>
          Some((prop_name, trace, loop_idx, anchor))
        None => None
      }
    }
    // <>[]P (eventual stability / convergence)
    Unary(Eventually, Unary(Always, p)) => {
      if expr_requires_ltl_graph(ctx, p) {
        return check_general_ltl_gba(
          ctx,
          var_names,
          states,
          adj,
          init_ids,
          prop_name,
          expr,
          fairness,
          view_targets?,
        )
      }
      let predicate = temporal_predicate(ctx, p, prop_name)
      let p_holds = states.map(st => predicate(st.vals))
      match
        find_instability_lasso(
          var_names, states, adj, init_ids, p_holds, fairness,
        ) {
        Some((trace, loop_idx, anchor)) =>
          Some((prop_name, trace, loop_idx, anchor))
        None => None
      }
    }
    // []<>Q (infinitely often Q)
    Unary(Always, Unary(Eventually, q)) => {
      if expr_requires_ltl_graph(ctx, q) {
        return check_general_ltl_gba(
          ctx,
          var_names,
          states,
          adj,
          init_ids,
          prop_name,
          expr,
          fairness,
          view_targets?,
        )
      }
      let predicate = temporal_predicate(ctx, q, prop_name)
      let q_holds = states.map(st => predicate(st.vals))
      match
        find_avoidance_lasso(var_names, states, adj, all_ids, q_holds, fairness) {
        Some((trace, loop_idx, anchor)) =>
          Some((prop_name, trace, loop_idx, anchor))
        None => None
      }
    }
    // [](P => <>Q) is equivalent to P ~> Q
    Unary(Always, Bin(Implies, p, Unary(Eventually, q))) | Bin(LeadsTo, p, q) => {
      if expr_requires_ltl_graph(ctx, p) || expr_requires_ltl_graph(ctx, q) {
        return check_general_ltl_gba(
          ctx,
          var_names,
          states,
          adj,
          init_ids,
          prop_name,
          expr,
          fairness,
          view_targets?,
        )
      }
      let triggers : Array[Int32] = []
      let q_holds : Array[Bool] = Array::make(n, false)
      let goal = temporal_predicate(ctx, q, prop_name)
      let trigger = temporal_predicate(ctx, p, prop_name)
      for i = 0; i < n; i = i + 1 {
        let values = states[i].vals
        q_holds[i] = goal(values)
        if !q_holds[i] && trigger(values) {
          triggers.push(i)
        }
      }
      match
        find_avoidance_lasso(
          var_names, states, adj, triggers, q_holds, fairness,
        ) {
        Some((trace, loop_idx, anchor)) =>
          Some((prop_name, trace, loop_idx, anchor))
        None => None
      }
    }
    // <>Q
    Unary(Eventually, q) => {
      if expr_requires_ltl_graph(ctx, q) {
        return check_general_ltl_gba(
          ctx,
          var_names,
          states,
          adj,
          init_ids,
          prop_name,
          expr,
          fairness,
          view_targets?,
        )
      }
      let predicate = temporal_predicate(ctx, q, prop_name)
      let q_holds = states.map(st => predicate(st.vals))
      match
        find_avoidance_lasso(
          var_names, states, adj, init_ids, q_holds, fairness,
        ) {
        Some((trace, loop_idx, anchor)) =>
          Some((prop_name, trace, loop_idx, anchor))
        None => None
      }
    }
    // [][Action]_vars (step/refinement action property)
    Unary(Always, StutterAction(act, vars_e)) => {
      for u in 0..<n {
        for edge in 0..<adj.degree(u) {
          let (w, action) = adj.edge(adj.start(u) + edge)
          let target = ltl_edge_target(states, adj, view_targets, u, edge)
          let ok = eval_edge_pred_ctx(
            ctx,
            states[u].vals,
            target,
            StutterAction(act, vars_e),
            prop_name,
          )
          if !ok {
            let trace = reconstruct_bfs_trace(
              var_names,
              states,
              u,
              last_step=(w, action),
            )
            return Some((prop_name, trace, None, w))
          }
        }
      }
      None
    }
    // []P (box invariant property)
    Unary(Always, p) => {
      if expr_requires_ltl_graph(ctx, p) {
        return check_general_ltl_gba(
          ctx,
          var_names,
          states,
          adj,
          init_ids,
          prop_name,
          expr,
          fairness,
          view_targets?,
        )
      }
      for i = 0; i < n; i = i + 1 {
        if !eval_state_pred_ctx(ctx, states[i].vals, p, prop_name) {
          let trace = reconstruct_bfs_trace(var_names, states, i)
          return Some((prop_name, trace, None, i))
        }
      }
      None
    }
    // General LTL fallback via GPVW GBA product graph, or initial-state predicate
    other =>
      if expr_requires_ltl_graph(ctx, other) {
        check_general_ltl_gba(
          ctx,
          var_names,
          states,
          adj,
          init_ids,
          prop_name,
          other,
          fairness,
          view_targets?,
        )
      } else {
        for i in init_ids {
          if !eval_state_pred_ctx(ctx, states[i].vals, other, prop_name) {
            let trace = reconstruct_bfs_trace(var_names, states, i)
            return Some((prop_name, trace, None, i))
          }
        }
        None
      }
  }
}

///|
/// Check temporal safety/liveness properties (`[]P`, `<>P`, `[]<>P`, `P ~> Q`, `\A x \in S : ...`)
/// over the complete finite state graph using Emerson-Lei iterative SCC fairness pruning.
fn check_liveness_properties(
  ctx : EvalCtx,
  var_names : Array[String],
  states : Array[StoredState],
  adj : LiveGraph[String],
  fp_to_id : SearchIndex,
  sym_spec : SymmetrySpec,
  view : Expr?,
  constraints : Array[Expr],
  action_constraints : Array[Expr],
  properties : Array[String],
  next_expr : Expr,
  fairness : Array[FairnessClause],
  assumptions : Array[Expr],
  view_targets : Map[(Int32, Int32), Array[TlaVal]]?,
  branches : FairBranches?,
) -> (String, Array[TraceStep], Int32?, Int32)? raise TlaError {
  let n = states.length()
  let init_ids : Array[Int32] = []
  let all_ids : Array[Int32] = []
  for i = 0; i < n; i = i + 1 {
    all_ids.push(i)
    if states[i].is_init {
      init_ids.push(i)
    }
  }
  let prepared = prepare_fairness(
    ctx, states, var_names, fp_to_id, sym_spec, view, adj, view_targets, constraints,
    action_constraints, next_expr, fairness, branches,
  )

  for prop_name in properties {
    let def = match ctx.lookup_op(prop_name) {
      Some(d) => d
      None => raise CheckError("PROPERTY '\{prop_name}' not found")
    }
    let result = if assumptions.is_empty() {
      check_temporal_expr(
        ctx,
        var_names,
        states,
        adj,
        init_ids,
        all_ids,
        prop_name,
        def.body,
        prepared,
        0,
        view_targets,
      )
    } else {
      check_general_ltl_gba(
        ctx,
        var_names,
        states,
        adj,
        init_ids,
        prop_name,
        def.body,
        prepared,
        view_targets?,
        assumptions~,
      )
    }
    match result {
      Some(res) => return Some(res)
      None => ()
    }
  }
  None
}
