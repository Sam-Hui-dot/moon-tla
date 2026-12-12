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
    Ident(name) => {
      guard search_constant(ctx, name) is Some(value) else { return None }
      Some(_ => value)
    }
    FuncApply(target, [Ident(name)]) if search_constant(ctx, name) is Some(key) =>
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
    guard group.domain is Ident(name) &&
      search_constant(scope, name) is Some(Set(items)) else {
      return None
    }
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
  match ctx.locals.get(name) {
    Some(_) as value => value
    None => ctx.consts.get(name)
  }
}
