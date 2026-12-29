///|
type SearchValue = (Array[TlaVal]) -> TlaVal raise TlaError

///|
type SearchPredicate = (Array[TlaVal]) -> Bool raise TlaError

///|
// Statically bound keys recur across states. Cache the position, never the
// value: a different domain can move or drop a key on the very next edge.
fn fixed_search_lookup(
  ctx : EvalCtx,
  target : Expr,
  key : TlaVal,
  field : String?,
) -> SearchValue? {
  guard compile_search_value(ctx, target) is Some(read) else { return None }
  let mut position = 0
  Some(state => {
    let base = if target is VarSlot(slot) { state[slot] } else { read(state) }
    match base {
      Func(entries) => {
        if position < entries.length() && entries[position].0 == key {
          return entries[position].1
        }
        let i = func_entry_index(entries, key)
        if i >= 0 {
          position = i
          return entries[i].1
        }
      }
      Tuple(items) if key is Int(i) && i >= 1L && i <= items.length().to_int64() =>
        return items[i.to_int() - 1]
      _ => ()
    }
    if field is Some(name) {
      raise EvalError(
        "field '\{name}' not present in record \{format_val(base)}",
      )
    }
    raise EvalError(
      "key \{format_val(key)} not in domain of \{format_val(base)}",
    )
  })
}

///|
// Lower state reads and statically bound constants to closures. In a search,
// these expressions run once per state or per enabled action. Unsupported
// expressions stay on the ordinary evaluator or constraint solver.
fn compile_search_value(ctx : EvalCtx, expr : Expr) -> SearchValue? {
  match expr {
    IntLit(n) => {
      let value = TlaVal::Int(n)
      Some(_ => value)
    }
    BoolLit(b) => {
      let value = Bool(b)
      Some(_ => value)
    }
    StrLit(s) => {
      let value = TlaVal::Str(s)
      Some(_ => value)
    }
    VarSlot(slot) => Some(state => state[slot])
    SetEnum(_) if static_set(ctx, expr) is Some(items) => {
      let value = TlaVal::Set(items)
      Some(_ => value)
    }
    Bin(SetInter | SetDiff | SetUnion as op, lhs, rhs) => {
      guard compile_search_value(ctx, lhs) is Some(a) &&
        compile_search_value(ctx, rhs) is Some(b) else {
        return None
      }
      let label = match op {
        SetInter => "\\cap"
        SetDiff => "\\"
        _ => "\\cup"
      }
      Some(state => {
        let xs = expect_set(a(state), label)
        let ys = expect_set(b(state), label)
        if op == SetUnion {
          return set_union_sorted(xs, ys)
        }
        Set(xs.filter(x => set_contains(ys, x) == (op == SetInter)))
      })
    }
    Ident(name) => {
      guard search_constant(ctx, name) is Some(value) else { return None }
      Some(_ => value)
    }
    FuncApply(target, [index]) if static_scalar(ctx, index) is Some(key) =>
      fixed_search_lookup(ctx, target, key, None)
    FuncApply(target, [key]) => {
      guard compile_search_value(ctx, target) is Some(f) &&
        compile_search_value(ctx, key) is Some(k) else {
        return None
      }
      Some(state => {
        let target = f(state)
        let key = k(state)
        match func_lookup(target, key) {
          Some(value) => value
          None =>
            raise EvalError(
              "key \{format_val(key)} not in domain of \{format_val(target)}",
            )
        }
      })
    }
    RecordField(target, field) =>
      fixed_search_lookup(ctx, target, Str(field), Some(field))
    Except(VarSlot(slot), [{ path: [Index([index])], value, }]) if static_scalar(
        ctx, index,
      )
      is Some(key) => {
      let update : (Array[TlaVal], TlaVal) -> TlaVal raise TlaError = match
        value {
        Bin(SetDiff | SetUnion as op, At, right) => {
          guard compile_search_value(ctx, right) is Some(rhs) else {
            return None
          }
          let label = if op == SetUnion { "\\cup" } else { "\\" }
          (state, old) => {
            let xs = expect_set(old, label)
            let ys = expect_set(rhs(state), label)
            if op == SetUnion {
              set_union_sorted(xs, ys)
            } else {
              Set(xs.filter(x => !set_contains(ys, x)))
            }
          }
        }
        _ => {
          guard compile_search_value(ctx, value) is Some(rhs) else {
            return None
          }
          (state, _) => rhs(state)
        }
      }
      // Domains may change on any edge. Validate the hinted slot before
      // bypassing key lookup; missing keys retain the evaluator's error.
      let mut pos = 0
      Some(state => {
        let base = state[slot]
        if base is Func(entries) {
          if pos >= entries.length() || entries[pos].0 != key {
            let index = func_entry_index(entries, key)
            if index < 0 {
              raise EvalError(
                "EXCEPT key \{format_val(key)} not in function domain",
              )
            }
            pos = index
          }
          let (k, old) = entries[pos]
          let next = update(state, old)
          if next == old {
            return base
          }
          let copy = entries.copy()
          copy[pos] = (k, next)
          return Func(copy)
        }
        replace_function_value(base, key, old => update(state, old))
      })
    }
    Except(target, [{ path: [part], value, }]) => {
      guard compile_search_value(ctx, target) is Some(read) &&
        compile_search_value(ctx, value) is Some(rhs) else {
        return None
      }
      let key : SearchValue = match part {
        Field(name) => {
          let key = TlaVal::Str(name)
          _ => key
        }
        Index([expr]) => {
          guard compile_search_value(ctx, expr) is Some(index) else {
            return None
          }
          index
        }
        _ => return None
      }
      Some(state => {
        let base = read(state)
        let index = key(state)
        replace_function_value(base, index, _ => rhs(state))
      })
    }
    Bin(Add | Sub | Mod as op, lhs, rhs) => {
      guard compile_search_value(ctx, lhs) is Some(a) &&
        compile_search_value(ctx, rhs) is Some(b) else {
        return None
      }
      match op {
        Add =>
          Some(state => {
            Int(expect_int(a(state), "+") + expect_int(b(state), "+"))
          })
        Sub =>
          Some(state => {
            Int(expect_int(a(state), "-") - expect_int(b(state), "-"))
          })
        _ =>
          Some(state => {
            Int(
              tla_modulo(expect_int(a(state), "%"), expect_int(b(state), "%")),
            )
          })
      }
    }
    _ => None
  }
}

///|
fn static_search_bindings(
  ctx : EvalCtx,
  groups : Array[BoundGroup],
) -> Array[Array[(String, TlaVal)]]? {
  // Refuse dynamic domains and bound expansion before allocating a large
  // plan. Sets referred to by name are already evaluated by build_eval_ctx.
  guard groups.length() == 1 else { return None }
  let mut budget = 64
  let scope = ctx
  for group in groups {
    guard static_set(scope, group.domain) is Some(items) else { return None }
    for pat in group.pats {
      guard pat is Single(_) && items.length() <= budget else { return None }
      if !items.is_empty() {
        budget /= items.length()
      }
    }
  }
  let bindings = expand_bound_groups(ctx, groups) catch { _ => return None }
  if bindings.length() <= 64 {
    Some(bindings.map(binding => binding.0))
  } else {
    None
  }
}

///|
fn compile_search_predicate(
  ctx : EvalCtx,
  expr : Expr,
  label : String,
  budget : Ref[Int32],
) -> SearchPredicate? {
  if budget.val <= 0 {
    return None
  }
  budget.val -= 1
  match expr {
    Ident(name) if !is_reserved_value(name) &&
      search_constant(ctx, name) is None &&
      ctx.lookup_op(name) is Some({ params: [], body, .. }) &&
      ctx.depth < 64 =>
      compile_search_predicate(
        { ..ctx, depth: ctx.depth + 1, },
        body,
        label,
        budget,
      )
    Bin(In | NotIn as op, target, domain) => {
      guard compile_search_value(ctx, target) is Some(read) &&
        search_membership(ctx, domain, budget) is Some(accepts) else {
        return None
      }
      Some(state => accepts(read(state)) == (op == In))
    }
    Bin(Eq, Bin(SetInter, lhs, rhs), SetEnum([])) => {
      guard compile_search_value(ctx, lhs) is Some(a) &&
        compile_search_value(ctx, rhs) is Some(b) else {
        return None
      }
      Some(state => {
        let xs = expect_set(a(state), "\\cap")
        let ys = expect_set(b(state), "\\cap")
        for x in xs {
          if set_contains(ys, x) {
            return false
          }
        }
        true
      })
    }
    Bin(SubsetEq, lhs, Bin(SetInter, left, right)) => {
      guard compile_search_value(ctx, lhs) is Some(a) &&
        compile_search_value(ctx, right) is Some(b) &&
        compile_set_source(ctx, left) is Some(source) else {
        return None
      }
      Some(state => {
        let xs = expect_set(a(state), "\\subseteq")
        let ys = expect_set(source(state), "\\cap")
        let zs = expect_set(b(state), "\\cap")
        for x in xs {
          if !set_contains(ys, x) || !set_contains(zs, x) {
            return false
          }
        }
        true
      })
    }
    Bin(And | Or | Implies as op, lhs, rhs) => {
      let where_ = match op {
        And => "/\\"
        Or => "\\/"
        _ => "=>"
      }
      guard compile_search_predicate(ctx, lhs, where_, budget) is Some(a) &&
        compile_search_predicate(ctx, rhs, where_, budget) is Some(b) else {
        return None
      }
      match op {
        And => Some(state => a(state) && b(state))
        Or => Some(state => a(state) || b(state))
        _ => Some(state => !a(state) || b(state))
      }
    }
    Unary(Not, inner) => {
      guard compile_search_predicate(ctx, inner, "~", budget) is Some(p) else {
        return None
      }
      Some(state => !p(state))
    }
    ConjList(items) | DisjList(items) => {
      let conjunction = expr is ConjList(_)
      let predicates = []
      for item in items {
        let op = if conjunction { "/\\" } else { "\\/" }
        guard compile_search_predicate(ctx, item, op, budget) is Some(p) else {
          return None
        }
        predicates.push(p)
      }
      Some(state => {
        for predicate in predicates {
          if predicate(state) != conjunction {
            return !conjunction
          }
        }
        conjunction
      })
    }
    ForAll(groups, body) | Exists(groups, body) => {
      let conjunction = expr is ForAll(_, _)
      let label = if conjunction { "\\A body" } else { "\\E body" }
      guard static_search_bindings(ctx, groups) is Some(bindings) else {
        return None
      }
      let predicates = []
      for bindings in bindings {
        guard compile_search_predicate(
            ctx.with_locals(bindings),
            body,
            label,
            budget,
          )
          is Some(p) else {
          return None
        }
        predicates.push(p)
      }
      Some(state => {
        for predicate in predicates {
          if predicate(state) != conjunction {
            return !conjunction
          }
        }
        conjunction
      })
    }
    Bin(Eq | Neq | Lt | Le | Gt | Ge as op, lhs, rhs) => {
      guard compile_search_value(ctx, lhs) is Some(a) &&
        compile_search_value(ctx, rhs) is Some(b) else {
        return None
      }
      match op {
        Eq => Some(state => a(state) == b(state))
        Neq => Some(state => a(state) != b(state))
        Lt =>
          Some(state => expect_int(a(state), "<") < expect_int(b(state), "<"))
        Le =>
          Some(state => expect_int(a(state), "<=") <= expect_int(b(state), "<="))
        Gt =>
          Some(state => expect_int(a(state), ">") > expect_int(b(state), ">"))
        _ =>
          Some(state => expect_int(a(state), ">=") >= expect_int(b(state), ">="))
      }
    }
    _ =>
      compile_search_value(ctx, expr).map(read => {
        state => expect_bool(read(state), label)
      })
  }
}

///|
fn search_constant(ctx : EvalCtx, name : String) -> TlaVal? {
  if is_reserved_value(name) {
    return Some(Tuple([]))
  }
  match ctx.locals.get(name) {
    Some(_) as value => value
    None => ctx.consts.get(name)
  }
}

///|
fn static_scalar(ctx : EvalCtx, expr : Expr) -> TlaVal? {
  match expr {
    Ident(name) => search_constant(ctx, name)
    SetEnum([]) => Some(Set([]))
    IntLit(_) | BoolLit(_) | StrLit(_) | Bin(Add | Sub | Mod, _, _) if search_reads_current(
        ctx, expr,
      ) =>
      Some(eval_expr({ ..ctx, curr: None, next: None, }, expr)) catch {
        _ => None
      }
    _ => None
  }
}

///|
fn static_set(ctx : EvalCtx, expr : Expr) -> Array[TlaVal]? {
  match expr {
    Ident(name) if search_constant(ctx, name) is Some(Set(xs)) => Some(xs)
    SetEnum(items) if items.all(e => static_scalar(ctx, e) is Some(_)) => {
      let value = eval_expr(ctx, expr) catch { _ => return None }
      if value is Set(xs) {
        Some(xs)
      } else {
        None
      }
    }
    Bin(Range, lo, hi) if static_scalar(ctx, lo) is Some(Int(a)) &&
      static_scalar(ctx, hi) is Some(Int(b)) &&
      (b < a || b.reinterpret_as_uint64() - a.reinterpret_as_uint64() <= 1024UL) =>
      if b < a {
        Some([])
      } else {
        Some(Array::makei((b - a).to_int() + 1, i => Int(a + i.to_int64())))
      }
    _ => None
  }
}

///|
// Precompile finite type predicates without constructing function spaces.
fn search_membership(
  ctx : EvalCtx,
  expr : Expr,
  budget : Ref[Int32],
) -> ((TlaVal) -> Bool)? {
  // Aliases can be recursive or form an exponentially branching DAG.
  guard budget.val > 0 && ctx.depth < 64 else { return None }
  budget.val -= 1
  match expr {
    Ident(name) if ctx.named_set_body(name) is Some(body) =>
      search_membership({ ..ctx, depth: ctx.depth + 1, }, body, budget)
    BuiltinSet("Nat") if ctx.builtin_set_available("Nat") =>
      Some(v => v is Int(n) && n >= 0L)
    Call("Seq", [inner]) if ctx.builtin_set_available("Seq") => {
      guard search_membership(ctx, inner, budget) is Some(accepts) else {
        return None
      }
      Some(v => v is Tuple(items) && items.all(accepts))
    }
    SetEnum([Unary(Neg, IntLit(n))]) => Some(v => v is Int(k) && k == -n)
    BuiltinSet("BOOLEAN") if ctx.builtin_set_available("BOOLEAN") =>
      Some(v => v is Bool(_))
    FuncSet(dom, cod) => {
      guard static_set(ctx, dom) is Some(keys) &&
        search_membership(ctx, cod, budget) is Some(accepts) else {
        return None
      }
      let mut seq = true
      for i, k in keys {
        if k != Int(i.to_int64() + 1L) {
          seq = false
          break
        }
      }
      Some(v => {
        match v {
          Tuple(xs) => seq && xs.length() == keys.length() && xs.all(accepts)
          Func(xs) => {
            if xs.length() != keys.length() {
              return false
            }
            for i, (k, x) in xs {
              if k != keys[i] || !accepts(x) {
                return false
              }
            }
            true
          }
          _ => false
        }
      })
    }
    RecordSet(fields) => {
      let checks : Array[(String, (TlaVal) -> Bool)] = []
      for (name, ty) in fields {
        guard search_membership(ctx, ty, budget) is Some(accepts) else {
          return None
        }
        checks.push((name, accepts))
      }
      checks.sort_by(fn(a, b) { a.0.compare(b.0) })
      Some(v => {
        if v is Tuple([]) {
          return checks.is_empty()
        }
        guard v is Func(xs) && xs.length() == checks.length() else {
          return false
        }
        for i, (key, x) in xs {
          let (name, accepts) = checks[i]
          if !(key is Str(k) && k == name) || !accepts(x) {
            return false
          }
        }
        true
      })
    }
    Unary(Subset, inner) => {
      guard search_membership(ctx, inner, budget) is Some(accepts) else {
        return None
      }
      Some(v => v is Set(xs) && xs.all(accepts))
    }
    Bin(SetDiff | SetUnion as op, a, b) => {
      guard search_membership(ctx, a, budget) is Some(left) &&
        search_membership(ctx, b, budget) is Some(right) else {
        return None
      }
      if op == SetUnion {
        Some(v => left(v) || right(v))
      } else {
        Some(v => left(v) && !right(v))
      }
    }
    _ if static_set(ctx, expr) is Some(xs) => Some(v => set_contains(xs, v))
    _ => None
  }
}

///|
// Fuse a difference with the union of a fixed family of sets. Preserve
// missing-key/type errors; memoize only for the same immutable function.
fn compile_set_source(ctx : EvalCtx, expr : Expr) -> SearchValue? {
  if compile_search_value(ctx, expr) is Some(read) {
    return Some(read)
  }
  guard expr is Ident(name) &&
    ctx.lookup_op(name) is Some({ params: [], body, .. }) &&
    body
    is Bin(
      SetDiff,
      base,
      Unary(
        Union,
        SetMap(
          FuncApply(VarSlot(slot), [Ident(key)]),
          [{ pats: [Single(p)], domain, }],
        ),
      ),
    ) &&
    p == key &&
    static_set(ctx, base) is Some(items) &&
    static_set(ctx, domain) is Some(keys) else {
    return None
  }
  let mut last : TlaVal? = None
  let mut result = TlaVal::Set([])
  Some(state => {
    let f = state[slot]
    if last is Some(prev) && physical_equal(prev, f) {
      return result
    }
    let remaining = items.copy()
    for k in keys {
      guard func_lookup(f, k) is Some(Set(xs)) else {
        return eval_expr({ ..ctx, curr: Some(state), }, expr)
      }
      for x in xs {
        for i, y in remaining {
          if x == y {
            ignore(remaining.remove(i))
            break
          }
        }
      }
    }
    last = Some(f)
    result = Set(remaining)
    result
  })
}
