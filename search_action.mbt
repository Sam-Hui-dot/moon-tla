///|
priv enum SearchOperation {
  Write(Int32, SearchValue)
  Guard(SearchPredicate)
  Witnesses(Array[SearchPredicate])
  ChooseUpdate(Int32, SearchValue, TlaVal, SearchValue)
}

///|
priv enum SearchAction {
  Direct(String, Array[SearchOperation])
  ProfiledDirect(Int32, String, Array[SearchOperation])
  Solve(ActionLabel, LocalEnv, Expr, Array[SearchPredicate])
}

///|
fn search_reads_current(ctx : EvalCtx, expr : Expr) -> Bool {
  match expr {
    IntLit(_) | BoolLit(_) | StrLit(_) | VarSlot(_) => true
    Ident(name) =>
      ctx.locals.contains(name) ||
      (ctx.consts.contains(name) && !ctx.var_index.contains(name))
    SetEnum(items) => items.all(item => search_reads_current(ctx, item))
    Bin(SubsetEq, lhs, Bin(SetInter, left, right)) if compile_set_source(
        ctx, left,
      )
      is Some(_) =>
      search_reads_current(ctx, lhs) && search_reads_current(ctx, right)
    FuncApply(target, keys) =>
      search_reads_current(ctx, target) &&
      keys.all(key => search_reads_current(ctx, key))
    RecordField(target, _) => search_reads_current(ctx, target)
    RecordLit(fields) => fields.all(field => search_reads_current(ctx, field.1))
    IfThenElse(cond, yes, no) =>
      search_reads_current(ctx, cond) &&
      search_reads_current(ctx, yes) &&
      search_reads_current(ctx, no)
    Except(base, clauses) =>
      search_reads_current(ctx, base) &&
      clauses.all(clause => {
        (
          search_reads_current(ctx, clause.value) ||
          (
            clause.value is Bin(SetDiff | SetUnion, At, rhs) &&
            search_reads_current(ctx, rhs)
          )
        ) &&
        clause.path.all(part => {
          match part {
            Index(keys) => keys.all(key => search_reads_current(ctx, key))
            Field(_) => true
          }
        })
      })
    ForAll(groups, body) | Exists(groups, body) => {
      let mut scope = ctx
      for group in groups {
        if !search_reads_current(scope, group.domain) {
          return false
        }
        for pattern in group.pats {
          match pattern {
            Single(name) => scope = scope.with_local(name, Bool(false))
            TuplePat(names) =>
              for name in names {
                scope = scope.with_local(name, Bool(false))
              }
          }
        }
      }
      search_reads_current(scope, body)
    }
    Bin(Compose, _, _) => false
    Bin(_, left, right) =>
      search_reads_current(ctx, left) && search_reads_current(ctx, right)
    Unary(Neg | Not, inner) => search_reads_current(ctx, inner)
    _ => false
  }
}

///|
fn search_single_guard(expr : Expr) -> Bool {
  match expr {
    Exists(_, _) | Bin(Or, _, _) | DisjList(_) => false
    // An IF in action position may enumerate several witnesses.
    IfThenElse(_, yes, no) =>
      search_single_guard(yes) && search_single_guard(no)
    ForAll(_, body) | Bin(Implies, _, body) => search_single_guard(body)
    ConjList(items) => items.all(search_single_guard)
    Bin(And, left, right) =>
      search_single_guard(left) && search_single_guard(right)
    _ => true
  }
}

///|
fn search_operations(
  ctx : EvalCtx,
  expr : Expr,
  writes : FixedArray[Bool],
  operations : Array[SearchOperation],
) -> Bool {
  match expr {
    ConjList(items) =>
      items.all(item => search_operations(ctx, item, writes, operations))
    Bin(And, left, right) =>
      search_operations(ctx, left, writes, operations) &&
      search_operations(ctx, right, writes, operations)
    Bin(Eq, NextVarSlot(slot), rhs) | Bin(Eq, rhs, NextVarSlot(slot)) if search_reads_current(
        ctx, rhs,
      ) => {
      if writes[slot] {
        return false
      }
      writes[slot] = true
      let value : SearchValue = match compile_search_value(ctx, rhs) {
        Some(value) => value
        None => state => eval_expr({ ..ctx, curr: Some(state), }, rhs)
      }
      operations.push(Write(slot, value))
      true
    }
    Unary(Unchanged, target) => {
      let slots = []
      collect_unchanged_vars(ctx, target, slots) catch {
        _ => return false
      }
      for slot in slots {
        if writes[slot] {
          return false
        }
        writes[slot] = true
      }
      true
    }
    // A single bound value written to a fixed path needs no PartialState
    // or per-witness environment. Resume the suffix once per element.
    Exists(
      [{ pats: [Single(name)], domain, }],
      Bin(
        Eq,
        NextVarSlot(slot),
        Except(base, [{ path: [Index([key])], value: Ident(value), }]),
      ),
    ) if name == value &&
      !writes[slot] &&
      base is VarSlot(_) &&
      !(key is Ident(k) && k == name) &&
      (key is Ident(_) || key is IntLit(_) || key is StrLit(_)) &&
      static_scalar(ctx, key) is Some(index) &&
      compile_search_value(ctx, domain) is Some(read) &&
      compile_search_value(ctx, base) is Some(target) => {
      writes[slot] = true
      operations.push(ChooseUpdate(slot, target, index, read))
      true
    }
    Exists(groups, body) if search_single_guard(body) => {
      // A solution of an action-level existential emits once per witness.
      // Keep both the original witness order and early termination by emit.
      guard static_search_bindings(ctx, groups) is Some(bindings) else {
        return false
      }
      let predicates = []
      let budget : Ref[Int32] = { val: 512, }
      for binding in bindings {
        guard search_reads_current(ctx.with_locals(binding), body) &&
          compile_search_predicate(
            ctx.with_locals(binding),
            body,
            "action guard",
            budget,
          )
          is Some(predicate) else {
          return false
        }
        predicates.push(predicate)
      }
      operations.push(Witnesses(predicates))
      true
    }
    _ if search_single_guard(expr) && search_reads_current(ctx, expr) => {
      let predicate : SearchPredicate = match
        compile_search_predicate(ctx, expr, "action guard", { val: 512, }) {
        Some(predicate) => predicate
        None =>
          state => {
            expect_bool(
              eval_expr({ ..ctx, curr: Some(state), }, expr),
              "action guard",
            )
          }
      }
      operations.push(Guard(predicate))
      true
    }
    _ => false
  }
}

///|
// Quantifiers in separate INSTANCE definitions can have different bound
// names. For a rigid call, compare argument values and every other binding
// its body can read, including through helper operators.
fn same_fair_call(
  ctx : EvalCtx,
  expr : Expr,
  target : Expr,
  locals : LocalEnv,
) -> Bool {
  if expr == target && ctx.locals == locals {
    return true
  }
  guard expr is Call(name, args) &&
    target is Call(other, params) &&
    name == other &&
    args.length() == params.length() else {
    return false
  }
  for i, arg in args {
    guard arg is Ident(x) &&
      params[i] is Ident(y) &&
      !is_reserved_value(x) &&
      !is_reserved_value(y) &&
      ctx.locals.get(x) is Some(v) &&
      locals.get(y) == Some(v) else {
      return false
    }
  }
  let seen : Set[String] = Set([])
  let todo = [name]
  while !todo.is_empty() {
    let op = todo.unsafe_pop()
    if seen.contains(op) {
      continue
    }
    seen.insert(op)
    if ctx.lookup_op(op) is Some(def) {
      let refs : Set[String] = Set([])
      collect_expr_ident_names(def.body, refs)
      for key in refs {
        if ctx.locals.get(key) != locals.get(key) {
          return false
        }
        todo.push(key)
      }
    }
  }
  true
}

///|
// A named, unguarded subexpression of Next expands to a contiguous
// interval in the action plan. Track its origin by index, never by label.
priv struct FairBranches {
  expected : Array[(Expr, LocalEnv)]
  ranges : Map[Int32, (Int32, Int32)]
  edges : Array[Int32]
  mut current : Int32
}

///|
// Use straight-line code only for complete, independent assignments. The
// general constraint solver handles primes on the RHS and nondeterminism.
fn prepare_search_actions(
  ctx : EvalCtx,
  expr : Expr,
  slots : Int32,
  compile_guards~ : Bool = false,
  branches? : FairBranches,
) -> Array[SearchAction]? {
  let root = if expr is Ident(name) { name } else { "" }
  let actions = []
  let mut optimized = false
  fn compile(
    scope : EvalCtx,
    expr : Expr,
    action : ActionLabel,
    level : Int32,
    row : Int32,
    guards : Array[SearchPredicate],
  ) -> Bool {
    if level > 32 || actions.length() >= 256 {
      return false
    }
    let first = actions.length()
    let ok = match expr {
      ProfileBranch(id, body) => compile(scope, body, action, level, id, guards)
      Ident(name) if scope.lookup_op(name) is Some(op) &&
        op.params.is_empty() &&
        !scope.locals.contains(name) &&
        !scope.consts.contains(name) &&
        !scope.var_index.contains(name) => {
        let action = if action is Unnamed && name != root {
          Named(name)
        } else {
          action
        }
        compile(scope, op.body, action, level + 1, row, guards)
      }
      Call(name, args) if scope.lookup_op(name) is Some(op) &&
        op.operator_params.is_empty() &&
        op.params.length() == args.length() => {
        let values = args.map(arg => eval_expr(scope, arg)) catch {
          _ => return false
        }
        let mut bound = scope
        for i, param in op.params {
          bound = bound.with_local(param, values[i])
        }
        let action = if action is Unnamed && name != root {
          Parameterized(name, values)
        } else {
          action
        }
        compile(bound, op.body, action, level + 1, row, guards)
      }
      Exists(groups, body) => {
        // Specialize only small statically bound domains.
        let combinations = expand_bound_groups(scope, groups) catch {
          _ => return false
        }
        if combinations.length() > 128 {
          return false
        }
        combinations.all(combo => {
          compile(
            scope.with_locals(combo.0),
            body,
            action,
            level + 1,
            row,
            guards,
          )
        })
      }
      DisjList(items) =>
        items.all(item => compile(scope, item, action, level + 1, row, guards))
      Bin(Or, left, right) =>
        compile(scope, left, action, level + 1, row, guards) &&
        compile(scope, right, action, level + 1, row, guards)
      Bin(And, lhs, rhs) if compile_guards &&
        search_single_guard(lhs) &&
        search_reads_current(scope, lhs) &&
        compile_search_predicate(scope, lhs, "action guard", { val: 64, })
        is Some(check_guard) => {
        let guarded = guards.copy()
        guarded.push(check_guard)
        compile(scope, rhs, action, level + 1, row, guarded)
      }
      _ => {
        let writes = FixedArray::make(slots, false)
        let operations = guards.map(check_guard => {
          SearchOperation::Guard(check_guard)
        })
        if !search_operations(scope, expr, writes, operations) ||
          !writes.iter().all(x => x) {
          let mut body = expr
          let tests = guards.copy()
          // A pure leading guard can reject this branch before allocating
          // the solver's partial state or evaluating any assignments.
          if compile_guards {
            let prefix = match expr {
              ConjList(items) => items
              Bin(And, first, _) => [first]
              _ => []
            }
            for item in prefix {
              guard search_single_guard(item) &&
                search_reads_current(scope, item) &&
                compile_search_predicate(scope, item, "action guard", {
                  val: 64,
                })
                is Some(check_guard) else {
                break
              }
              tests.push(check_guard)
            }
            // These leading conjuncts were compiled only when they read the
            // current state and have at most one witness. Don't solve them twice.
            let count = tests.length() - guards.length()
            if count > 0 {
              match expr {
                ConjList(items) if count < items.length() =>
                  body = ConjList(items[count:].to_owned())
                Bin(And, _, rest) => body = rest
                _ => ()
              }
            }
          }
          if row >= 0 {
            body = ProfileBranch(row, body)
          }
          optimized = optimized || !tests.is_empty()
          actions.push(Solve(action, scope.locals, body, tests))
          return true
        }
        let label = match action {
          Unnamed => "Action"
          Named(name) => name
          Parameterized(name, values) => format_action_call(name, values)
        }
        if row < 0 {
          actions.push(Direct(label, operations))
        } else {
          actions.push(ProfiledDirect(row, label, operations))
        }
        optimized = true
        true
      }
    }
    // An enclosing guard would prove only a subset of the action.
    // Identical binding chains also exclude captures under quantifiers.
    if ok &&
      guards.is_empty() &&
      branches is Some(b) &&
      (expr is Ident(_) || expr is Call(_, _)) {
      for i, (target, locals) in b.expected {
        if same_fair_call(scope, expr, target, locals) {
          b.ranges[i] = (first, actions.length())
        }
      }
    }
    ok
  }
  if compile(ctx, expr, Unnamed, 0, -1, []) && optimized {
    Some(actions)
  } else {
    None
  }
}

///|
fn visit_search_actions(
  plan : Array[SearchAction]?,
  ctx : EvalCtx,
  curr : Array[TlaVal],
  expr : Expr,
  names : Array[String],
  emit : (String, Array[TlaVal]) -> Bool raise TlaError,
  action_labels? : Map[String, Array[(Array[TlaVal], String)]],
  profile_cursor? : Ref[Int32],
  branches? : FairBranches,
) -> Unit raise TlaError {
  guard plan is Some(actions) else {
    return visit_action_states(
      ctx,
      curr,
      expr,
      names,
      emit,
      action_labels?,
      profile_cursor?,
    )
  }
  let scope = { ..ctx, curr: Some(curr), next: None, }
  for i, action in actions {
    if branches is Some(b) {
      b.current = i
    }
    match action {
      ProfiledDirect(row, label, operations) => {
        if profile_cursor is Some(cursor) {
          cursor.val = row
        }
        if !run_search_operations(curr, operations, 0, None, label, emit) {
          return
        }
      }
      Solve(action, locals, body, guards) => {
        let mut enabled = true
        for check_guard in guards {
          if !check_guard(curr) {
            enabled = false
            break
          }
        }
        if !enabled {
          continue
        }
        let solver : StateSolver = {
          var_names: names,
          is_init: false,
          top_next_name: if expr is Ident(name) {
            name
          } else {
            ""
          },
          action_labels,
          profile_cursor,
        }
        if !solver.run({ ..scope, locals, }, body, emit, action~) {
          return
        }
      }
      Direct(label, operations) =>
        if !run_search_operations(curr, operations, 0, None, label, emit) {
          return
        }
    }
  }
}

///|
fn run_search_operations(
  curr : Array[TlaVal],
  operations : Array[SearchOperation],
  offset : Int32,
  previous : Array[TlaVal]?,
  label : String,
  emit : (String, Array[TlaVal]) -> Bool raise TlaError,
) -> Bool raise TlaError {
  let mut next = previous
  for i in offset..<operations.length() {
    match operations[i] {
      Write(slot, rhs) => {
        let values = match next {
          Some(values) => values
          None => {
            let values = curr.copy()
            next = Some(values)
            values
          }
        }
        values[slot] = rhs(curr)
      }
      Guard(predicate) => if !predicate(curr) { return true }
      ChooseUpdate(slot, target, key, domain) => {
        let elements = expect_set(domain(curr), "quantifier domain")
        for element in elements {
          let values = next.unwrap_or(curr).copy()
          values[slot] = replace_function_value(target(curr), key, _ => element)
          if !run_search_operations(
              curr,
              operations,
              i + 1,
              Some(values),
              label,
              emit,
            ) {
            return false
          }
        }
        return true
      }
      Witnesses(tests) => {
        for predicate in tests {
          if predicate(curr) &&
            !run_search_operations(
              curr,
              operations,
              i + 1,
              next.map(values => values.copy()),
              label,
              emit,
            ) {
            return false
          }
        }
        return true
      }
    }
  }
  emit(label, next.unwrap_or(curr))
}
