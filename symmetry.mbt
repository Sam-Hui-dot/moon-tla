///|
/// Symmetry reduction groups extracted from `SYMMETRY SymName` (e.g. `Permutations(RM)`).
priv struct SymmetrySpec {
  groups : Array[Array[String]]
}

///|
fn empty_symmetry_spec() -> SymmetrySpec {
  { groups: [], }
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
      { groups, }
    }
  }
}

///|
// A partial labelling may map several atoms to the same lower bound.
// Preserve multiplicity and sort function pairs by key *then* value:
// deduplication would invalidate lexicographic bounds. With a bijection
// the input's unique keys, set elements and tuple normalization are preserved.
fn permute_val(v : TlaVal, mapping : Map[String, String]) -> TlaVal {
  match v {
    Bool(_) | Int(_) | Str(_) => v
    ModelVal(m) =>
      match mapping.get(m) {
        Some(rep) => ModelVal(rep)
        None => v
      }
    Set(xs) => {
      let out : Array[TlaVal] = []
      for x in xs {
        out.push(permute_val(x, mapping))
      }
      out.sort_by(compare_val)
      Set(out)
    }
    Tuple(xs) => {
      let out : Array[TlaVal] = []
      for x in xs {
        out.push(permute_val(x, mapping))
      }
      Tuple(out)
    }
    Func(entries) => {
      let out : Array[(TlaVal, TlaVal)] = []
      for pair in entries {
        out.push((permute_val(pair.0, mapping), permute_val(pair.1, mapping)))
      }
      out.sort_by(fn(a, b) {
        let c = compare_val(a.0, b.0)
        if c == 0 {
          compare_val(a.1, b.1)
        } else {
          c
        }
      })
      Func(out)
    }
  }
}

///|
fn permute_state(
  vals : Array[TlaVal],
  mapping : Map[String, String],
) -> Array[TlaVal] {
  let out : Array[TlaVal] = []
  for v in vals {
    out.push(permute_val(v, mapping))
  }
  out
}

///|
fn compare_state_vals(a : Array[TlaVal], b : Array[TlaVal]) -> Int32 {
  let n = a.length()
  for i = 0; i < n; i = i + 1 {
    let c = compare_val(a[i], b[i])
    if c != 0 {
      return c
    }
  }
  0
}

///|
// A first-occurrence permutation gives a cheap upper bound. It is already
// minimal for ordered tuples, but the original traversal order of sets
// and function domains is name-dependent, so never assume it is final.
fn symmetry_seed(
  groups : Array[Array[String]],
  vals : Array[TlaVal],
) -> Map[String, String] {
  let owner : Map[String, Int32] = Map([])
  for i, group in groups {
    for x in group {
      owner.set(x, i)
    }
  }
  let mapping : Map[String, String] = Map([])
  let next = Array::make(groups.length(), 0)
  fn visit(v : TlaVal) -> Unit {
    match v {
      ModelVal(x) if owner.get(x) is Some(i) && !mapping.contains(x) => {
        mapping.set(x, groups[i][next[i]])
        next[i] += 1
      }
      Set(xs) | Tuple(xs) =>
        for x in xs {
          visit(x)
        }
      Func(entries) =>
        for (k, x) in entries {
          visit(k)
          visit(x)
        }
      _ => ()
    }
  }
  for v in vals {
    visit(v)
  }
  mapping
}

///|
// Assign target names in order. Every free source atom maps tentatively
// to the least remaining target of its own group. This bounds every leaf
// from below, including nested unordered values (sorted order statistics
// are monotone). Only complete permutations can replace the incumbent.
fn canonicalize_state(
  sym : SymmetrySpec,
  vals : Array[TlaVal],
) -> Array[TlaVal] raise TlaError {
  if sym.groups.is_empty() {
    return vals
  }
  let seed = permute_state(vals, symmetry_seed(sym.groups, vals))
  let mut best = if compare_state_vals(seed, vals) < 0 { seed } else { vals }
  let mapping : Map[String, String] = Map([])
  for group in sym.groups {
    for name in group {
      mapping.set(name, group[0])
    }
  }
  // Equal siblings may be skipped only when the transposition fixes the
  // entire input, including references in other variables and groups.
  let swaps : Map[(String, String), Bool] = Map([])
  fn interchangeable(x : String, y : String) -> Bool {
    if swaps.get((x, y)) is Some(hit) {
      return hit
    }
    let swapped = permute_state(vals, Map([(x, y), (y, x)]))
    let same = compare_state_vals(swapped, vals) == 0
    swaps.set((x, y), same)
    same
  }
  let mut budget = 200000
  fn search(
    gi : Int32,
    slot : Int32,
    free : Array[String],
  ) -> Unit raise TlaError {
    budget -= 1
    if budget < 0 {
      raise EvalError(
        "SYMMETRY exceeded 200000 search nodes per state; disable symmetry or reduce the model",
      )
    }
    let bound = permute_state(vals, mapping)
    if compare_state_vals(bound, best) >= 0 {
      return
    }
    if free.length() == 1 {
      if gi + 1 == sym.groups.length() {
        best = bound
      } else {
        search(gi + 1, 0, sym.groups[gi + 1])
      }
      return
    }
    let group = sym.groups[gi]
    let tried : Array[String] = []
    for x in free {
      if tried.any(y => interchangeable(y, x)) {
        continue
      }
      tried.push(x)
      let rest = free.filter(y => y != x)
      for y in rest {
        mapping.set(y, group[slot + 1])
      }
      search(gi, slot + 1, rest)
      for y in rest {
        mapping.set(y, group[slot])
      }
    }
  }
  search(0, 0, sym.groups[0])
  best
}
