///|
// TLC normalizes CHOOSE domains by size before comparing the contents
// of compound values. Keep this separate from the storage order used by
// binary search, fingerprints and the action solver's candidate stream.
fn choice_order(items : Array[TlaVal]) -> Array[TlaVal] {
  if items.length() < 2 || !items.any(is_compound_value) {
    return items
  }
  let ordered = items.copy()
  ordered.sort_by(compare_choice)
  ordered
}

///|
fn is_compound_value(value : TlaVal) -> Bool {
  match value {
    Set(_) | Tuple(_) | Func(_) => true
    _ => false
  }
}

///|
fn function_choice_order(
  entries : Array[(TlaVal, TlaVal)],
) -> Array[(TlaVal, TlaVal)] {
  if entries.length() < 2 || !entries.any(pair => is_compound_value(pair.0)) {
    return entries
  }
  let ordered = entries.copy()
  ordered.sort_by((x, y) => compare_choice(x.0, y.0))
  ordered
}

///|
fn compare_choice(a : TlaVal, b : TlaVal) -> Int32 {
  if physical_equal(a, b) {
    return 0
  }
  match (a, b) {
    (Set(xs), Set(ys)) | (Tuple(xs), Tuple(ys)) => {
      if xs.length() != ys.length() {
        return xs.length().compare(ys.length())
      }
      let (left, right) = if a is Set(_) {
        (choice_order(xs), choice_order(ys))
      } else {
        (xs, ys)
      }
      for i, x in left {
        let c = compare_choice(x, right[i])
        if c != 0 {
          return c
        }
      }
      0
    }
    (Func(xs), Func(ys)) => {
      if xs.length() != ys.length() {
        return xs.length().compare(ys.length())
      }
      let right = function_choice_order(ys)
      for i, x in function_choice_order(xs) {
        let k = compare_choice(x.0, right[i].0)
        if k != 0 {
          return k
        }
        let v = compare_choice(x.1, right[i].1)
        if v != 0 {
          return v
        }
      }
      0
    }
    _ => compare_val(a, b)
  }
}

///|
fn EvalCtx::apply_unary(
  self : EvalCtx,
  op : OperatorArg,
  value : TlaVal,
) -> TlaVal raise TlaError {
  self.with_local("$item", value).call_arg(op, [Ident("$item")])
}

///|
/// MapThenFoldSet chooses the outermost operand first. Accumulate from
/// the inside out to avoid recursive evaluation or a power-set domain.
fn eval_fold(
  ctx : EvalCtx,
  name : String,
  args : Array[Expr],
) -> TlaVal raise TlaError {
  let op = ctx.operator_arg(args[0], 2)
  let right = name == "FoldRight"
  let mut acc = eval_expr(ctx, args[if right { 2 } else { 1 }])
  let input = eval_expr(ctx, args[if right { 1 } else { args.length() - 1 }])
  let items = match name {
    "FoldSet" => choice_order(expect_set(input, name))
    "FoldFunction" =>
      match input {
        Tuple(items) => items
        _ =>
          function_choice_order(val_to_func_entries(input, name)).map(entry => {
            entry.1
          })
      }
    "FoldFunctionOnSet" => {
      let f = eval_expr(ctx, args[2])
      guard f is Func(_) || f is Tuple(_) else {
        raise EvalError("FoldFunctionOnSet expected a function")
      }
      choice_order(expect_set(input, name)).map(key => {
        guard func_lookup(f, key) is Some(item) else {
          raise EvalError(
            "FoldFunctionOnSet key \{format_val(key)} outside function domain",
          )
        }
        item
      })
    }
    "MapThenFoldSet" => {
      let mapper = ctx.operator_arg(args[2], 1)
      let choose = ctx.operator_arg(args[3], 1)
      let mut rest = expect_set(input, name)
      guard rest.length() <= 4096 else {
        raise EvalError(
          "MapThenFoldSet exceeds 4096 elements (successive remainder sets)",
        )
      }
      let mapped = []
      while !rest.is_empty() {
        let x = ctx.apply_unary(choose, Set(rest))
        guard set_contains(rest, x) else {
          raise EvalError(
            "MapThenFoldSet choose returned a non-member: \{format_val(x)}",
          )
        }
        mapped.push(ctx.apply_unary(mapper, x))
        rest = rest.filter(y => y != x)
      }
      mapped
    }
    _ => expect_tuple(input, name)
  }
  let left = name == "FoldLeft"
  for i in 0..<items.length() {
    let (x, y) = if left {
      (acc, items[i])
    } else {
      (items[items.length() - 1 - i], acc)
    }
    acc = ctx
      .with_local("$left", x)
      .with_local("$right", y)
      .call_arg(op, [Ident("$left"), Ident("$right")])
  }
  acc
}

///|
/// Enumerate increasing index vectors directly, including the unique 0-subset.
fn k_subsets(items : Array[TlaVal], size : Int64) -> TlaVal raise TlaError {
  let n = items.length()
  if size < 0L || size > n.to_int64() {
    return Set([])
  }
  let k = size.to_int()
  let mut count = 1L
  for i in 0..<Int32::min(k, n - k) {
    count = count * (n - i).to_int64() / (i + 1).to_int64()
    guard count <= 50000L && count * size <= 1000000L else {
      raise EvalError("Ksubsets exceeds 50000 subsets or 1000000 entries")
    }
  }
  let indices = Array::makei(k, i => i)
  let out = []
  while true {
    out.push(TlaVal::Set(indices.map(i => items[i])))
    let mut j = k - 1
    while j >= 0 && indices[j] == n - k + j {
      j -= 1
    }
    if j < 0 {
      break
    }
    indices[j] += 1
    for i in (j + 1)..<k {
      indices[i] = indices[i - 1] + 1
    }
  }
  Set(out)
}

///|
/// The caller bounds n before generating n! permutations. Permutations
/// uses the input as domain, whereas SetToSeqs uses 1..n.
fn permutation_values(items : Array[TlaVal], sequences : Bool) -> Array[TlaVal] {
  let out = []
  let used = Array::make(items.length(), false)
  let current = []
  fn visit() -> Unit {
    if current.length() == items.length() {
      out.push(
        if sequences {
          TlaVal::Tuple(current.copy())
        } else {
          make_func(items.mapi((i, key) => (key, current[i])))
        },
      )
      return
    }
    for i, item in items {
      if !used[i] {
        used[i] = true
        current.push(item)
        visit()
        ignore(current.pop())
        used[i] = false
      }
    }
  }
  visit()
  out
}
