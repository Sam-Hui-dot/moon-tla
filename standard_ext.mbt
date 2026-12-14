///|
pub fn is_extension_module(name : String) -> Bool {
  match name {
    "Folds" | "SequencesExt" | "FiniteSetsExt" | "Functions" | "Relation" =>
      true
    _ => false
  }
}

///|
fn extension_arity(name : String) -> Int32? {
  match name {
    "MapThenFoldSet" => Some(5)
    "FoldFunctionOnSet" | "SelectInSubSeq" | "SelectLastInSubSeq" => Some(4)
    "FoldSet"
    | "FoldFunction"
    | "FoldSeq"
    | "FoldLeft"
    | "FoldRight"
    | "Inverse"
    | "InsertAt"
    | "ReplaceAll"
    | "ReduceSet"
    | "ReplaceAt" => Some(3)
    "RemoveAt"
    | "SelectLastInSeq"
    | "MapThenSumSet"
    | "Injection"
    | "Surjection"
    | "Bijection"
    | "ExistsInjection"
    | "ExistsSurjection"
    | "ExistsBijection" => Some(2)
    "Ksubsets" | "kSubset" | "Quantify" | "SelectInSeq" | "Remove" => Some(2)
    "FlattenSet"
    | "Suffixes"
    | "SubSeqs"
    | "AntiFunction"
    | "SetToSeqs"
    | "ToSet"
    | "Reverse"
    | "Front"
    | "Last"
    | "Prefixes"
    | "LongestCommonPrefix"
    | "Min"
    | "Max"
    | "SumSet"
    | "ProductSet"
    | "Range"
    | "IsInjective" => Some(1)
    "BoundedSeq"
    | "SeqOf"
    | "TupleOf"
    | "Contains"
    | "Cons"
    | "Snoc"
    | "IsPrefix"
    | "IsStrictPrefix"
    | "IsSuffix"
    | "IsStrictSuffix"
    | "SymDiff"
    | "Restrict"
    | "IsRestriction"
    | "IsReflexive"
    | "IsIrreflexive"
    | "IsSymmetric"
    | "IsAsymmetric"
    | "IsTransitive"
    | "IsConnected"
    | "TransitiveClosure"
    | "ReflexiveTransitiveClosure" => Some(2)
    _ => None
  }
}

///|
fn eval_extension_call(
  ctx : EvalCtx,
  name : String,
  args : Array[Expr],
) -> TlaVal? raise TlaError {
  guard extension_arity(name) == Some(args.length()) ||
    (name == "SelectInSubSeq" && args.length() == 2) else {
    return None
  }
  match name {
    "ReduceSet" =>
      return Some(eval_fold(ctx, "FoldSet", [args[0], args[2], args[1]]))
    "FlattenSet" => return Some(eval_expr(ctx, Unary(Union, args[0])))
    "MapThenSumSet" => {
      let mapper = ctx.operator_arg(args[0], 1)
      let items = expect_set(eval_expr(ctx, args[1]), name)
      let mut total = 0L
      for item in choice_order(items) {
        total += expect_int(ctx.apply_unary(mapper, item), name)
      }
      return Some(Int(total))
    }
    "MapThenFoldSet"
    | "FoldSet"
    | "FoldFunction"
    | "FoldFunctionOnSet"
    | "FoldSeq"
    | "FoldLeft"
    | "FoldRight" => return Some(eval_fold(ctx, name, args))
    _ => ()
  }
  let first = eval_expr(ctx, args[0])
  let result : TlaVal = match name {
    "Quantify" => {
      let items = expect_set(first, name)
      let pred = ctx.operator_arg(args[1], 1)
      let mut total = 0L
      for item in items {
        if expect_bool(ctx.apply_unary(pred, item), name) {
          total += 1L
        }
      }
      Int(total)
    }
    "Ksubsets" | "kSubset" => {
      let other = eval_expr(ctx, args[1])
      let (set, size) = if name == "Ksubsets" {
        (first, other)
      } else {
        (other, first)
      }
      k_subsets(expect_set(set, name), expect_int(size, name))
    }
    "SetToSeqs" => {
      let items = expect_set(first, name)
      guard items.length() <= 8 else {
        raise EvalError("SetToSeqs exceeds permutation limit (8 elements)")
      }
      normalize_set(permutation_values(items, true))
    }
    "Remove" => {
      let seq = expect_tuple(first, name)
      let item = eval_expr(ctx, args[1])
      Tuple(seq.filter(x => x != item))
    }
    "RemoveAt" | "InsertAt" => {
      let seq = expect_tuple(first, name)
      let i = expect_int(eval_expr(ctx, args[1]), name)
      let n = seq.length().to_int64()
      // RemoveAt uses SubSeq(s,1,i-1) followed by SubSeq(s,i+1,n).
      if name == "RemoveAt" && (i == 0L || i == n + 1L) {
        return Some(first)
      }
      guard i >= 1L && i <= n + 1L else {
        raise EvalError("\{name} index \{i} out of range")
      }
      let index = i.to_int() - 1
      let out = seq[:index].to_owned()
      if name == "InsertAt" {
        out.push(eval_expr(ctx, args[2]))
        out.append(seq[index:].to_owned())
      } else {
        out.append(seq[index + 1:].to_owned())
      }
      Tuple(out)
    }
    "ReplaceAll" => {
      let seq = expect_tuple(first, name)
      let old = eval_expr(ctx, args[1])
      let replacement = eval_expr(ctx, args[2])
      Tuple(seq.map(x => if x == old { replacement } else { x }))
    }
    "ReplaceAt" => {
      let seq = expect_tuple(first, name)
      let index = expect_int(eval_expr(ctx, args[1]), name)
      let item = eval_expr(ctx, args[2])
      // Like TLC's EXCEPT, an absent index leaves the function unchanged.
      if index < 1L || index > seq.length().to_int64() {
        return Some(first)
      }
      replace_function_value(first, Int(index), _ => item)
    }
    "SelectInSeq"
    | "SelectInSubSeq"
    | "SelectLastInSeq"
    | "SelectLastInSubSeq" => {
      let seq = expect_tuple(first, name)
      let n = seq.length().to_int64()
      let (lo, hi) = if args.length() == 4 {
        (
          expect_int(eval_expr(ctx, args[1]), name),
          expect_int(eval_expr(ctx, args[2]), name),
        )
      } else {
        (1L, n)
      }
      let pred = ctx.operator_arg(args[args.length() - 1], 1)
      if lo > hi {
        return Some(Int(0L))
      }
      guard lo >= 1L && hi <= n else {
        raise EvalError(
          "\{name} range \{lo}..\{hi} outside sequence domain 1..\{n}",
        )
      }
      let last = name == "SelectLastInSeq" || name == "SelectLastInSubSeq"
      let mut found = 0L
      for i in (lo.to_int() - 1)..<hi.to_int() {
        if expect_bool(ctx.apply_unary(pred, seq[i]), name) &&
          (last || found == 0L) {
          found = i.to_int64() + 1L
        }
      }
      Int(found)
    }
    "ToSet" => make_set(expect_tuple(first, name))
    "Reverse" => Tuple(expect_tuple(first, name).rev())
    "Suffixes" | "SubSeqs" | "Prefixes" => {
      let seq = expect_tuple(first, name)
      let n = seq.length().to_int64()
      let all = name == "SubSeqs"
      guard n <= 1413L && (!all || n * (n + 1L) * (n + 2L) / 6L <= 1000000L) else {
        raise EvalError("\{name} exceeds 1000000 sequence entries")
      }
      let out : Array[TlaVal] = [Tuple([])]
      for i in 0..<seq.length() {
        if all {
          for j in (i + 1)..<(seq.length() + 1) {
            out.push(Tuple(seq[i:j].to_owned()))
          }
        } else if name == "Suffixes" {
          out.push(Tuple(seq[i:].to_owned()))
        } else {
          out.push(Tuple(seq[:i + 1].to_owned()))
        }
      }
      normalize_set(out)
    }
    "Front" | "Last" => {
      let seq = expect_tuple(first, name)
      match name {
        "Last" => {
          guard seq.last() is Some(value) else {
            raise EvalError("Last applied to empty sequence")
          }
          value
        }
        _ => Tuple(seq[:Int32::max(0, seq.length() - 1)].to_owned())
      }
    }
    "LongestCommonPrefix" => {
      let sequences = expect_set(first, name)
      guard sequences.get(0) is Some(initial) else {
        raise EvalError("LongestCommonPrefix applied to empty set")
      }
      let sequence = expect_tuple(initial, name)
      let mut common = sequence.length()
      for element in sequences {
        let other = expect_tuple(element, name)
        common = Int32::min(common, other.length())
        let mut i = 0
        while i < common && sequence[i] == other[i] {
          i += 1
        }
        common = i
      }
      Tuple(sequence[:common].to_owned())
    }
    "Contains" => {
      let seq = expect_tuple(first, name)
      let element = eval_expr(ctx, args[1])
      Bool(seq.contains(element))
    }
    "Cons" | "Snoc" => {
      let seq = expect_tuple(eval_expr(ctx, args[1]), name)
      if name == "Cons" {
        Tuple([first, ..seq])
      } else {
        Tuple([..seq, first])
      }
    }
    "IsPrefix" | "IsStrictPrefix" | "IsSuffix" | "IsStrictSuffix" => {
      let prefix = expect_tuple(first, name)
      let seq = expect_tuple(eval_expr(ctx, args[1]), name)
      let delta = seq.length() - prefix.length()
      let strict = name == "IsStrictPrefix" || name == "IsStrictSuffix"
      let offset = if name == "IsSuffix" || name == "IsStrictSuffix" {
        delta
      } else {
        0
      }
      if delta < 0 || (strict && delta == 0) {
        return Some(Bool(false))
      }
      for i, item in prefix {
        if item != seq[i + offset] {
          return Some(Bool(false))
        }
      }
      Bool(true)
    }
    "BoundedSeq" | "SeqOf" | "TupleOf" =>
      bounded_sequences(
        expect_set(first, name),
        expect_int(eval_expr(ctx, args[1]), name),
        exact=name == "TupleOf",
      )
    "Min" | "Max" | "SumSet" | "ProductSet" => {
      let items = expect_set(first, name)
      if name == "Min" || name == "Max" {
        guard !items.is_empty() else {
          raise EvalError("\{name} applied to empty set")
        }
        for item in items {
          ignore(expect_int(item, name))
        }
        if name == "Min" {
          items[0]
        } else {
          items[items.length() - 1]
        }
      } else {
        let mut result = if name == "SumSet" { 0L } else { 1L }
        for item in items {
          let n = expect_int(item, name)
          result = if name == "SumSet" { result + n } else { result * n }
        }
        Int(result)
      }
    }
    "SymDiff" => {
      let left = expect_set(first, name)
      let right = expect_set(eval_expr(ctx, args[1]), name)
      normalize_set(
        [
          ..left.filter(v => !set_contains(right, v)),
          ..right.filter(v => !set_contains(left, v)),
        ],
      )
    }
    "Injection"
    | "Surjection"
    | "Bijection"
    | "ExistsInjection"
    | "ExistsSurjection"
    | "ExistsBijection" =>
      function_family(
        name,
        expect_set(first, name),
        expect_set(eval_expr(ctx, args[1]), name),
      )
    "Inverse" | "AntiFunction" => {
      let entries = val_to_func_entries(first, name)
      let range = expect_set(normalize_set(entries.map(pair => pair.1)), name)
      if name == "AntiFunction" {
        inverse_function(first, entries.map(pair => pair.0), range, range)
      } else {
        inverse_function(
          first,
          expect_set(eval_expr(ctx, args[1]), name),
          expect_set(eval_expr(ctx, args[2]), name),
          range,
        )
      }
    }
    "Range" | "IsInjective" => {
      let entries = val_to_func_entries(first, name)
      let range = normalize_set(entries.map(pair => pair.1))
      if name == "Range" {
        range
      } else {
        Bool(expect_set(range, name).length() == entries.length())
      }
    }
    "Restrict" => {
      let domain = expect_set(eval_expr(ctx, args[1]), name)
      let entries = []
      for key in domain {
        guard func_lookup(first, key) is Some(value) else {
          raise EvalError(
            "Restrict key \{format_val(key)} outside function domain",
          )
        }
        entries.push((key, value))
      }
      make_func(entries)
    }
    "IsRestriction" => {
      let wide = eval_expr(ctx, args[1])
      ignore(val_to_func_entries(wide, name))
      Bool(
        val_to_func_entries(first, name)
        .iter()
        .all(pair => func_lookup(wide, pair.0) == Some(pair.1)),
      )
    }
    _ => eval_relation(name, first, expect_set(eval_expr(ctx, args[1]), name))
  }
  Some(result)
}

///|
fn bounded_sequences(
  items : Array[TlaVal],
  bound : Int64,
  exact~ : Bool,
) -> TlaVal raise TlaError {
  // TupleOf(S,n) is [1..n -> S]. An empty domain has one function,
  // even for an empty codomain or a negative n.
  if bound <= 0L {
    return if exact || bound == 0L { Set([Tuple([])]) } else { Set([]) }
  }
  if items.is_empty() {
    return if !exact { Set([Tuple([])]) } else { Set([]) }
  }
  // Each generated tuple materializes its complete sequence. Bound both the
  // cardinality and the total number of elements, including singleton bases.
  guard bound <= 50000L else {
    raise EvalError("bounded sequence domain too large")
  }
  let mut layer_size = 1L
  let mut entries = 0L
  for length in 1..<(bound.to_int() + 1) {
    layer_size *= items.length().to_int64()
    if !exact || length.to_int64() == bound {
      entries += layer_size * length.to_int64()
    }
    guard layer_size <= 50000L && entries <= 1000000L else {
      raise EvalError("bounded sequence domain too large")
    }
  }
  if exact && items.length() == 1 {
    return Set([Tuple(Array::make(bound.to_int(), items[0]))])
  }
  let mut layer : Array[Array[TlaVal]] = [[]]
  let all : Array[TlaVal] = if exact { [] } else { [Tuple([])] }
  for length in 1..<(bound.to_int() + 1) {
    let next = []
    for prefix in layer {
      for item in items {
        let sequence = [..prefix, item]
        next.push(sequence)
        if !exact || length.to_int64() == bound {
          all.push(Tuple(sequence))
        }
      }
    }
    layer = next
  }
  normalize_set(all)
}

///|
fn eval_relation(
  name : String,
  relation : TlaVal,
  nodes : Array[TlaVal],
) -> TlaVal raise TlaError {
  fn edge(from : TlaVal, to : TlaVal) -> Bool raise TlaError {
    guard func_lookup(relation, Tuple([from, to])) is Some(value) else {
      raise EvalError("\{name} requires a Boolean function on the node pairs")
    }
    expect_bool(value, name)
  }
  match name {
    "IsReflexive" | "IsIrreflexive" => {
      for node in nodes {
        if edge(node, node) != (name == "IsReflexive") {
          return Bool(false)
        }
      }
      return Bool(true)
    }
    "IsSymmetric" | "IsAsymmetric" | "IsTransitive" => {
      for a in nodes {
        for b in nodes {
          let ab = edge(a, b)
          match name {
            "IsSymmetric" => if ab != edge(b, a) { return Bool(false) }
            "IsAsymmetric" => if ab && edge(b, a) { return Bool(false) }
            _ =>
              if ab {
                for c in nodes {
                  if edge(b, c) && !edge(a, c) {
                    return Bool(false)
                  }
                }
              }
          }
        }
      }
      return Bool(true)
    }
    _ => ()
  }
  let n = nodes.length()
  guard n <= 368 else { raise EvalError("relation closure exceeds 368 nodes") }
  let reachable = Array::makei(n, _ => FixedArray::make(n, false))
  for i in 0..<n {
    for j in 0..<n {
      reachable[i][j] = edge(nodes[i], nodes[j])
    }
    if name != "TransitiveClosure" {
      reachable[i][i] = true
    }
  }
  for k in 0..<n {
    for i in 0..<n {
      if reachable[i][k] {
        for j in 0..<n {
          if reachable[k][j] {
            reachable[i][j] = true
          }
        }
      }
    }
  }
  if name == "IsConnected" {
    for row in reachable {
      if !row.iter().all(value => value) {
        return Bool(false)
      }
    }
    return Bool(true)
  }
  let entries = []
  for i in 0..<n {
    for j in 0..<n {
      entries.push(
        (TlaVal::Tuple([nodes[i], nodes[j]]), TlaVal::Bool(reachable[i][j])),
      )
    }
  }
  make_func(entries)
}
