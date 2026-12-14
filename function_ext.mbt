///|
/// Evaluate CHOOSE in TLC order. For targets outside Range(f) the
/// implication is vacuous, so even the first candidate is a witness.
fn inverse_function(
  f : TlaVal,
  domain : Array[TlaVal],
  targets : Array[TlaVal],
  range : Array[TlaVal],
) -> TlaVal raise TlaError {
  if targets.is_empty() {
    return Tuple([])
  }
  let ordered = choice_order(domain)
  guard ordered.get(0) is Some(first) else {
    raise EvalError("Inverse has no CHOOSE witness in the empty set")
  }
  let witnesses : Map[TlaVal, TlaVal] = Map([])
  let mut cursor = 0
  let result = []
  for t in targets {
    if !set_contains(range, t) {
      result.push((t, first))
      continue
    }
    while !witnesses.contains(t) {
      guard ordered.get(cursor) is Some(s) else {
        raise EvalError("Inverse has no CHOOSE witness for \{format_val(t)}")
      }
      guard func_lookup(f, s) is Some(v) else {
        raise EvalError("Inverse key \{format_val(s)} outside function domain")
      }
      if !witnesses.contains(v) {
        witnesses[v] = s
      }
      cursor += 1
    }
    result.push((t, witnesses[t]))
  }
  make_func(result)
}

///|
/// Enumerate only feasible prefixes. Count images to prune branches that
/// cannot cover the remaining targets, without building [S -> T] first.
fn function_family(
  name : String,
  domain : Array[TlaVal],
  target : Array[TlaVal],
) -> TlaVal raise TlaError {
  let n = domain.length()
  let m = target.length()
  let injective = name == "Injection" || name == "ExistsInjection"
  let onto = name == "Surjection" || name == "ExistsSurjection"
  let possible = if injective {
    n <= m
  } else if onto {
    n >= m && (m > 0 || n == 0)
  } else {
    n == m
  }
  if name.has_prefix("Exists") {
    return Bool(possible)
  }
  if !possible {
    return Set([])
  }
  if n == 0 {
    return Set([Tuple([])])
  }
  if m == 1 {
    guard n <= 1000000 else {
      raise EvalError("function family exceeds 1000000 entries")
    }
    return Set([make_func(domain.map(k => (k, target[0])))])
  }
  // With at least two targets, even the smallest nonempty family at
  // n >= 16 exceeds 50000 (2^16 - 2 surjections onto two elements).
  guard n < 16 else { raise EvalError("\{name} exceeds 50000 functions") }
  let mut count = 1L
  if onto && n > m {
    // C(i,j) counts onto maps from i keys to j labelled values.
    let counts = Array::make(m + 1, 0L)
    counts[0] = 1L
    for i in 1..<(n + 1) {
      for j = Int32::min(i, m); j > 0; j = j - 1 {
        counts[j] = j.to_int64() * (counts[j] + counts[j - 1])
      }
      counts[0] = 0L
    }
    count = counts[m]
  } else {
    for i in 0..<n {
      count *= (m - i).to_int64()
      if count > 50000L {
        break
      }
    }
  }
  guard count <= 50000L else {
    raise EvalError("\{name} exceeds 50000 functions")
  }
  let used = Array::make(m, 0)
  let entries = []
  let out = []
  fn visit(i : Int32, missing : Int32) -> Unit {
    if i == n {
      out.push(make_func(entries))
      return
    }
    for j, v in target {
      let fresh = used[j] == 0
      if !fresh && (!onto || missing == n - i) {
        continue
      }
      entries.push((domain[i], v))
      used[j] += 1
      visit(i + 1, if fresh { missing - 1 } else { missing })
      used[j] -= 1
      ignore(entries.pop())
    }
  }
  visit(0, m)
  normalize_set(out)
}
