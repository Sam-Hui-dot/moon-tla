///|
// BFS expands sources in increasing ID order. Store each row as a range
// in parallel buffers, preserving duplicate edges and their local ordinals.
// Unexpanded states (including an early failure) have empty trailing rows.
priv struct LiveGraph[L] {
  offsets : Array[Int32]
  targets : Array[Int32]
  labels : Array[L]
}

///|
fn[L] LiveGraph::new() -> LiveGraph[L] {
  { offsets: [0], targets: [], labels: [], }
}

///|
fn[L] LiveGraph::start(self : LiveGraph[L], u : Int32) -> Int32 {
  if u < self.offsets.length() {
    self.offsets[u]
  } else {
    self.targets.length()
  }
}

///|
fn[L] LiveGraph::degree(self : LiveGraph[L], u : Int32) -> Int32 {
  self.start(u + 1) - self.start(u)
}

///|
fn[L] LiveGraph::append(
  self : LiveGraph[L],
  u : Int32,
  v : Int32,
  label : L,
) -> Unit {
  while self.offsets.length() <= u {
    self.offsets.push(self.targets.length())
  }
  self.targets.push(v)
  self.labels.push(label)
}

///|
fn[L] LiveGraph::edge(self : LiveGraph[L], i : Int32) -> (Int32, L) {
  (self.targets[i], self.labels[i])
}

///|
fn[L : Eq] LiveGraph::has_step(
  self : LiveGraph[L],
  u : Int32,
  step : (Int32, L),
) -> Bool {
  for i in self.start(u)..<self.start(u + 1) {
    if self.targets[i] == step.0 && self.labels[i] == step.1 {
      return true
    }
  }
  false
}

///|
priv struct SearchStorage {
  compact : Bool
  prefix : Int32
  states : Array[StoredState]
  adj : LiveGraph[String]
  values : Array[Array[TlaVal]?]
  parents : Array[Int32]
  ordinals : Array[Int32]
  depths : Array[Int32]
  replayed : Map[Int32, StoredState]
}

///|
fn SearchStorage::size(self : SearchStorage) -> Int32 {
  if self.compact {
    self.parents.length()
  } else {
    self.states.length()
  }
}

///|
fn SearchStorage::push(
  self : SearchStorage,
  state : StoredState,
  ordinal : Int32,
) -> Unit {
  if self.compact {
    self.values.push(Some(state.vals))
    self.parents.push(state.parent)
    self.ordinals.push(ordinal)
    self.depths.push(state.depth)
  } else {
    self.states.push(state)
  }
}

///|
fn SearchStorage::values_at(self : SearchStorage, id : Int32) -> Array[TlaVal] {
  if self.compact {
    self.values[id].unwrap()
  } else {
    self.states[id].vals
  }
}

///|
fn SearchStorage::depth_at(self : SearchStorage, id : Int32) -> Int32 {
  if self.compact {
    self.depths[id]
  } else {
    self.states[id].depth
  }
}

///|
fn SearchStorage::record_edge(
  self : SearchStorage,
  from : Int32,
  to : Int32,
  action : String,
) -> Unit {
  if !self.compact {
    self.adj.append(from, to, action)
  }
}

///|
fn SearchStorage::graph_state(self : SearchStorage, id : Int32) -> StoredState {
  if !self.compact {
    return self.states[id]
  }
  match self.replayed.get(id) {
    Some(state) => state
    None => {
      let parent = self.parents[id]
      {
        vals: self.values_at(id),
        depth: self.depths[id],
        parent,
        is_init: parent < 0,
        action: "",
      }
    }
  }
}

///|
fn SearchStorage::replay(
  self : SearchStorage,
  end_id : Int32,
  excluded : StoredState?,
  ctx : EvalCtx,
  spec : ExtractedSpec,
  names : Array[String],
  init_solver : StateSolver,
  plan : Array[SearchAction]?,
) -> Array[(Int32, String)] raise TlaError {
  let path = []
  let mut id = end_id
  while id >= 0 {
    path.push(id)
    id = self.parents[id]
  }
  path.rev_in_place()
  let trace = []
  let mut last : StoredState? = None
  for id in path {
    let mut found : StoredState? = None
    let mut ordinal = 0
    fn collect(label : String, vals : Array[TlaVal]) -> Bool {
      ordinal += 1
      if ordinal == self.ordinals[id] {
        let parent = self.parents[id]
        found = Some({
          vals,
          parent,
          depth: self.depths[id],
          is_init: parent < 0,
          action: label,
        })
        false
      } else {
        true
      }
    }
    let state = match excluded {
      Some(state) if id == self.size() - 1 => state
      _ => {
        match last {
          None =>
            ignore(
              init_solver.run(ctx, spec.init_expr, (_, vals) => {
                collect("Initial predicate", vals)
              }),
            )
          Some(parent) =>
            visit_search_actions(
              plan,
              ctx,
              parent.vals,
              spec.next_expr,
              names,
              (label, vals) => collect(label, vals),
            )
        }
        guard found is Some(state) else {
          raise CheckError("internal error: unable to replay BFS state \{id}")
        }
        state
      }
    }
    self.replayed[id] = state
    trace.push((id, state.action))
    last = Some(state)
  }
  trace
}
