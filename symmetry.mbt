///|
/// Symmetry reduction groups extracted from `SYMMETRY SymName` (e.g. `Permutations(RM)`).
priv struct SymmetrySpec {
  groups : Array[Array[String]]
  slots : Map[String, Int32]
  atoms : Array[TlaVal]
  starts : Array[Int32]
}

///|
fn symmetry_spec(groups : Array[Array[String]]) -> SymmetrySpec {
  let slots = Map([])
  let atoms = []
  let starts = []
  for group in groups {
    starts.push(atoms.length())
    for name in group {
      slots[name] = atoms.length()
      atoms.push(TlaVal::ModelVal(name))
    }
  }
  { groups, slots, atoms, starts, }
}

///|
fn empty_symmetry_spec() -> SymmetrySpec {
  symmetry_spec([])
}

///|
fn collect_symmetry_expr(
  ctx : EvalCtx,
  expr : Expr,
  groups : Array[Array[String]],
  depth : Int32,
) -> Unit raise TlaError {
  if depth > 16 {
    raise CfgError("SYMMETRY definition recursion limit exceeded")
  }
  match expr {
    Call("Permutations", args) if args.length() == 1 => {
      let elems = expect_set(
        eval_expr(ctx, args[0]),
        "SYMMETRY Permutations argument",
      )
      let names : Array[String] = []
      for el in elems {
        match el {
          ModelVal(m) => names.push(m)
          _ =>
            raise CfgError(
              "SYMMETRY Permutations requires a set of model values, got \{format_val(el)}",
            )
        }
      }
      if names.length() >= 2 {
        names.sort()
        if !groups.contains(names) {
          groups.push(names)
        }
      }
    }
    Bin(SetUnion, a, b) => {
      collect_symmetry_expr(ctx, a, groups, depth + 1)
      collect_symmetry_expr(ctx, b, groups, depth + 1)
    }
    Ident(name) =>
      match ctx.lookup_op(name) {
        Some(op) if op.params.is_empty() =>
          collect_symmetry_expr(ctx, op.body, groups, depth + 1)
        _ =>
          raise CfgError(
            "unsupported SYMMETRY expression '\{name}' (expected Permutations(S))",
          )
      }
    _ =>
      raise CfgError(
        "unsupported SYMMETRY expression (expected Permutations(S) or union of Permutations)",
      )
  }
}

///|
fn extract_symmetry_spec(
  ctx : EvalCtx,
  sym_name : String?,
) -> SymmetrySpec raise TlaError {
  match sym_name {
    None => empty_symmetry_spec()
    Some(name) => {
      let groups : Array[Array[String]] = []
      match ctx.lookup_op(name) {
        Some(op) if op.params.is_empty() =>
          collect_symmetry_expr(ctx, op.body, groups, 0)
        _ => raise CfgError("SYMMETRY operator '\{name}' not found in module")
      }
      let members : Set[String] = Set([])
      for group in groups {
        for item in group {
          if members.contains(item) {
            raise CfgError("overlapping SYMMETRY groups at '\{item}'")
          }
          members.insert(item)
        }
      }
      if members.length() > 16 {
        raise CfgError("SYMMETRY supports at most 16 model values in total")
      }
      symmetry_spec(groups)
    }
  }
}

///|
// A lower bound can collapse distinct keys. Keep multiplicity, breaking
// ties by value. Never mutate shared input arrays or normalize a bound.
fn permute_val(sym : SymmetrySpec, v : TlaVal, dest : Array[Int32]) -> TlaVal {
  match v {
    ModelVal(m) if sym.slots.get(m) is Some(i) && dest[i] != i =>
      sym.atoms[dest[i]]
    Set(xs) | Tuple(xs) => {
      let mut out = xs
      for i, x in xs {
        let y = permute_val(sym, x, dest)
        if !physical_equal(x, y) {
          if physical_equal(out, xs) {
            out = xs.copy()
          }
          out[i] = y
        }
      }
      if physical_equal(out, xs) {
        return v
      }
      if v is Tuple(_) {
        return Tuple(out)
      }
      if out.length() > 1 {
        out.sort_by(compare_val)
      }
      Set(out)
    }
    Func(xs) => {
      let mut out = xs
      let mut rekey = false
      for i, (k, x) in xs {
        let key = permute_val(sym, k, dest)
        let y = permute_val(sym, x, dest)
        if !physical_equal(k, key) || !physical_equal(x, y) {
          if physical_equal(out, xs) {
            out = xs.copy()
          }
          rekey = rekey || !physical_equal(k, key)
          out[i] = (key, y)
        }
      }
      if physical_equal(out, xs) {
        return v
      }
      if rekey {
        out.sort_by(fn(a, b) {
          let c = compare_val(a.0, b.0)
          if c == 0 {
            compare_val(a.1, b.1)
          } else {
            c
          }
        })
      }
      Func(out)
    }
    _ => v
  }
}

///|
// A group that occurs ONLY as complete function domains in fixed order
// (no outer set, permuted key or self-reference) can be minimized exactly
// by sorting its rows. The first column fixes the order up to equal values,
// the second breaks those ties, and so on in compare_val traversal order.
fn symmetry_columns(
  sym : SymmetrySpec,
  vals : Array[TlaVal],
  gi : Int32,
) -> Array[Array[(TlaVal, TlaVal)]]? {
  let columns = []
  let start = sym.starts[gi]
  let n = sym.groups[gi].length()
  fn collect(v : TlaVal, ordered : Bool) -> Bool {
    match v {
      ModelVal(x) if sym.slots.get(x) is Some(i) => i < start || i >= start + n
      Set(xs) => xs.all(x => collect(x, false))
      Tuple(xs) => xs.all(x => collect(x, ordered))
      Func(xs) => {
        let domain = ordered && xs.length() == n && xs[0].0 == sym.atoms[start]
        if domain {
          columns.push(xs)
        }
        for i, (k, x) in xs {
          if domain {
            if k != sym.atoms[start + i] {
              return false
            }
          } else if (
              ordered &&
              sym.groups.length() > 1 &&
              !(k is Str(_) || k is Int(_) || k is Bool(_))
            ) ||
            !collect(k, false) {
            return false
          }
          if !collect(x, ordered && !domain) {
            return false
          }
        }
        true
      }
      _ => true
    }
  }
  if vals.all(v => collect(v, true)) {
    Some(columns)
  } else {
    None
  }
}

///|
fn canonicalize_state(
  sym : SymmetrySpec,
  vals : Array[TlaVal],
) -> Array[TlaVal] raise TlaError {
  if sym.groups.is_empty() {
    return vals
  }
  let n = sym.atoms.length()
  let identity = Array::makei(n, i => i)
  let mut best = vals
  // Reject on the first unequal component. Only a better complete
  // permutation has to materialize the remaining state.
  fn improves(dest : Array[Int32], complete : Bool) -> Bool {
    for i, v in vals {
      let x = permute_val(sym, v, dest)
      let c = compare_val(x, best[i])
      if c > 0 {
        return false
      }
      if c < 0 {
        if complete {
          best = best.copy()
          best[i] = x
          for j in (i + 1)..<vals.length() {
            best[j] = permute_val(sym, vals[j], dest)
          }
        }
        return true
      }
    }
    false
  }
  // Enumerate the small second factor before sorting the first one.
  // Its renaming may change the order of values inside the columns.
  if (
      sym.groups.length() == 1 ||
      (sym.groups.length() == 2 && sym.groups[1].length() == 2)
    ) &&
    symmetry_columns(sym, vals, 0) is Some(columns) {
    let width = sym.groups[0].length()
    let rows = Array::makei(width, i => i)
    let dest = identity.copy()
    for pass in 0..<sym.groups.length() {
      let data = if pass == 0 {
        columns
      } else {
        dest[width] = width + 1
        dest[width + 1] = width
        for i in 0..<width {
          dest[i] = i
        }
        columns.map(col => {
          col.map(pair => (pair.0, permute_val(sym, pair.1, dest)))
        })
      }
      rows.sort_by(fn(a, b) {
        for col in data {
          let c = compare_val(col[a].1, col[b].1)
          if c != 0 {
            return c
          }
        }
        0
      })
      for i, row in rows {
        dest[row] = i
      }
      if dest != identity {
        ignore(improves(dest, true))
      }
    }
    return best
  }
  // First occurrences give an attainable upper bound. With at most one
  // used source per group this is also the componentwise lower bound.
  let order : Array[Int32] = []
  let seen = FixedArray::make(n, false)
  fn visit(v : TlaVal) -> Unit {
    match v {
      ModelVal(x) if sym.slots.get(x) is Some(i) && !seen[i] => {
        seen[i] = true
        order.push(i)
      }
      Set(xs) | Tuple(xs) => xs.each(visit)
      Func(xs) =>
        for (k, x) in xs {
          visit(k)
          visit(x)
        }
      _ => ()
    }
  }
  vals.each(visit)
  if order.is_empty() {
    return vals
  }
  let dest = identity.copy()
  let active : Array[Array[Int32]] = []
  let starts = []
  for gi, group in sym.groups {
    let start = sym.starts[gi]
    let members = order.filter(i => i >= start && i < start + group.length())
    if !members.is_empty() {
      for j, i in members {
        dest[i] = start + j
      }
      active.push(members)
      starts.push(start)
    }
  }
  if dest != identity {
    ignore(improves(dest, true))
  }
  if active.all(xs => xs.length() == 1) {
    return best
  }
  for gi, xs in active {
    for i in xs {
      dest[i] = starts[gi]
    }
  }
  // In a minimum the used atoms occupy a prefix: replacing an unused
  // smaller name for any larger one can only decrease sorted statistics.
  let swaps = FixedArray::make(n * n, 0)
  fn interchangeable(x : Int32, y : Int32) -> Bool {
    let id = x * n + y
    if swaps[id] == 0 {
      identity[x] = y
      identity[y] = x
      let same = vals.all(v => permute_val(sym, v, identity) == v)
      identity[x] = x
      identity[y] = y
      swaps[id] = if same { 1 } else { -1 }
    }
    swaps[id] == 1
  }
  let mut budget = 200000
  fn search(gi : Int32, slot : Int32) -> Unit raise TlaError {
    budget -= 1
    if budget < 0 {
      raise EvalError(
        "SYMMETRY exceeded 200000 search nodes per state; disable symmetry or reduce the model",
      )
    }
    let free = active[gi]
    let last = slot + 1 == free.length()
    if !improves(dest, last && gi + 1 == active.length()) {
      return
    }
    if last {
      if gi + 1 < active.length() {
        search(gi + 1, 0)
      }
      return
    }
    let target = starts[gi] + slot
    for j in slot..<free.length() {
      let x = free[j]
      if free.length() > 3 {
        let mut skip = false
        for k in slot..<j {
          if interchangeable(free[k], x) {
            skip = true
            break
          }
        }
        if skip {
          continue
        }
      }
      free[j] = free[slot]
      free[slot] = x
      for k in (slot + 1)..<free.length() {
        dest[free[k]] = target + 1
      }
      search(gi, slot + 1)
      for k in (slot + 1)..<free.length() {
        dest[free[k]] = target
      }
      free[slot] = free[j]
      free[j] = x
    }
  }
  search(0, 0)
  best
}
