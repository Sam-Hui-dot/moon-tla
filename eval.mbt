///|
/// Zero-copy persistent lexical scope chain for bound variables and operator parameters.
#derive(Eq)
priv enum LocalEnv {
  Empty
  Bind(String, TlaVal, LocalEnv)
}

///|
fn LocalEnv::get(self : LocalEnv, name : String) -> TlaVal? {
  let mut cur = self
  while true {
    match cur {
      Empty => return None
      Bind(k, v, rest) => if k == name { return Some(v) } else { cur = rest }
    }
  }
  None
}

///|
fn LocalEnv::contains(self : LocalEnv, name : String) -> Bool {
  self.get(name) is Some(_)
}

///|
/// Zero-copy persistent lexical operator chain for `LET ... IN` definitions.
priv enum LocalOps {
  EmptyOps
  LetScope(Array[OpDef], LocalOps, LetMemo?)
  FunctionScope(String, LocalEnv, Array[TlaVal], LocalOps)
  BindOperatorArg(String, OperatorArg, LocalOps)
}

///|
// A value LET owns its memo only for the duration of eval_expr. Solver
// scopes can mutate partial successors between conjuncts and never get one.
priv struct LetMemo {
  outer : EvalCtx
  values : FixedArray[(Int32, TlaVal)?]
}

///|
priv struct OperatorArg {
  name : String
  arity : Int32
  definition : OpDef?
  locals : LocalEnv
  local_ops : LocalOps
}

///|
// Keep each LET block in its existing AST array. Resolve definitions and
// operator arguments together, stopping at the innermost binding of either kind.
priv enum OpBinding {
  Definition(OpDef, Int32)
  Argument(OperatorArg)
  Unbound
}

///|
fn LocalOps::resolve(self : LocalOps, name : String) -> OpBinding {
  let mut cur = self
  while true {
    match cur {
      EmptyOps => return Unbound
      FunctionScope(_, _, _, rest) => cur = rest
      LetScope(defs, rest, _) => {
        for i = defs.length() - 1; i >= 0; i = i - 1 {
          if defs[i].name == name {
            return Definition(defs[i], i)
          }
        }
        cur = rest
      }
      BindOperatorArg(k, arg, rest) => {
        if k == name {
          return Argument(arg)
        }
        cur = rest
      }
    }
  }
  Unbound
}

///|
fn LocalOps::get(self : LocalOps, name : String) -> OpDef? {
  match self.resolve(name) {
    Definition(d, _) => Some(d)
    _ => None
  }
}

///|
fn LocalOps::contains(self : LocalOps, name : String) -> Bool {
  !(self.resolve(name) is Unbound)
}

///|
fn LocalOps::get_arg(self : LocalOps, name : String) -> OperatorArg? {
  match self.resolve(name) {
    Argument(arg) => Some(arg)
    _ => None
  }
}

///|
/// Runtime evaluation environment for TLA+ expressions and operators.
// Only present during evaluation on a completed graph edge. A nested
// ENABLED or composition can install another successor, so prime must
// check the identity of the assigned slots before using the target.
priv struct Projection {
  rows : Array[(TlaVal, TlaVal)]
  field : String
  keys : Array[TlaVal]
  value : TlaVal
}

///|
priv struct EdgeCache {
  projections : Array[Projection?]
  slots : Array[TlaVal?]
  target : Array[TlaVal]
}

///|
priv struct EvalCtx {
  edge_cache : EdgeCache?
  defs : Map[String, OpDef]
  action_params : Set[String]
  consts : Map[String, TlaVal]
  var_index : Map[String, Int32]
  curr : Array[TlaVal]?
  next : Array[TlaVal?]?
  locals : LocalEnv
  local_ops : LocalOps
  at_val : TlaVal?
  final_stats : TlaVal?
  depth : Int32
}

///|
fn EvalCtx::with_local(self : EvalCtx, name : String, val : TlaVal) -> EvalCtx {
  {
    defs: self.defs,
    action_params: self.action_params,
    consts: self.consts,
    var_index: self.var_index,
    curr: self.curr,
    next: self.next,
    locals: Bind(name, val, self.locals),
    local_ops: self.local_ops,
    at_val: self.at_val,
    final_stats: self.final_stats,
    edge_cache: self.edge_cache,
    depth: self.depth + 1,
  }
}

///|
fn EvalCtx::with_pat(
  self : EvalCtx,
  pat : BoundPat,
  val : TlaVal,
) -> EvalCtx raise TlaError {
  match pat {
    Single(name) => self.with_local(name, val)
    TuplePat(names) => {
      let items = expect_tuple(val, "tuple pattern binding")
      if items.length() != names.length() {
        raise EvalError(
          "tuple pattern arity mismatch: expected \{names.length()}, got \{items.length()}",
        )
      }
      let mut env = self.locals
      for i = 0; i < names.length(); i = i + 1 {
        env = Bind(names[i], items[i], env)
      }
      {
        defs: self.defs,
        action_params: self.action_params,
        consts: self.consts,
        var_index: self.var_index,
        curr: self.curr,
        next: self.next,
        locals: env,
        local_ops: self.local_ops,
        at_val: self.at_val,
        final_stats: self.final_stats,
        edge_cache: self.edge_cache,
        depth: self.depth + 1,
      }
    }
  }
}

///|
fn EvalCtx::with_locals(
  self : EvalCtx,
  extra : Array[(String, TlaVal)],
) -> EvalCtx {
  let mut next_locals = self.locals
  for pair in extra {
    next_locals = Bind(pair.0, pair.1, next_locals)
  }
  {
    defs: self.defs,
    action_params: self.action_params,
    consts: self.consts,
    var_index: self.var_index,
    curr: self.curr,
    next: self.next,
    locals: next_locals,
    local_ops: self.local_ops,
    at_val: self.at_val,
    final_stats: self.final_stats,
    edge_cache: self.edge_cache,
    depth: self.depth + 1,
  }
}

///|
fn EvalCtx::with_local_ops(self : EvalCtx, ops : Array[OpDef]) -> EvalCtx {
  let next_ops = LetScope(ops, self.local_ops, None)
  {
    defs: self.defs,
    action_params: self.action_params,
    consts: self.consts,
    var_index: self.var_index,
    curr: self.curr,
    next: self.next,
    locals: self.locals,
    local_ops: next_ops,
    at_val: self.at_val,
    final_stats: self.final_stats,
    edge_cache: self.edge_cache,
    depth: self.depth + 1,
  }
}

///|
fn EvalCtx::with_at(self : EvalCtx, val : TlaVal) -> EvalCtx {
  {
    defs: self.defs,
    action_params: self.action_params,
    consts: self.consts,
    var_index: self.var_index,
    curr: self.curr,
    next: self.next,
    locals: self.locals,
    local_ops: self.local_ops,
    at_val: Some(val),
    final_stats: self.final_stats,
    edge_cache: self.edge_cache,
    depth: self.depth,
  }
}

///|
fn EvalCtx::lookup_op(self : EvalCtx, name : String) -> OpDef? {
  match self.local_ops.resolve(name) {
    Definition(d, _) => Some(d)
    Argument(_) => None
    Unbound => self.defs.get(name)
  }
}

///|
// Recursive applications evaluate their bounds and body in the function's
// defining scope. In particular, the previous call's arguments cannot leak
// into evaluations of the next call's bounds.
fn EvalCtx::function_scope(self : EvalCtx, name : String) -> EvalCtx {
  let mut scope = self.local_ops
  while true {
    match scope {
      EmptyOps =>
        return {
          ..self,
          locals: Empty,
          local_ops: FunctionScope(name, Empty, [], EmptyOps),
        }
      FunctionScope(bound, locals, _, parent) =>
        if name == bound {
          return { ..self, locals, local_ops: scope, }
        } else {
          scope = parent
        }
      LetScope(defs, parent, _) => {
        if defs.any(d => d.name == name) {
          break
        }
        scope = parent
      }
      BindOperatorArg(bound, _, parent) =>
        if name == bound {
          break
        } else {
          scope = parent
        }
    }
  }
  { ..self, local_ops: FunctionScope(name, self.locals, [], self.local_ops), }
}

///|
fn apply_func_definition(
  ctx : EvalCtx,
  name : String,
  groups : Array[BoundGroup],
  body : Expr,
  key : TlaVal,
) -> TlaVal raise TlaError {
  let single = groups is [{ pats: [_], .. }]
  let values = if single { [key] } else { expect_tuple(key, "function key") }
  let mut scope = ctx.function_scope(name)
  let mut offset = 0
  for group in groups {
    // All patterns in one group share the same, unextended domain scope.
    let domain_scope = scope
    for pat in group.pats {
      guard offset < values.length() &&
        eval_membership(domain_scope, values[offset], group.domain) else {
        raise EvalError("key \{format_val(key)} not in domain of \{name}")
      }
      scope = scope.with_pat(pat, values[offset])
      offset += 1
    }
  }
  guard offset == values.length() else {
    raise EvalError("key \{format_val(key)} not in domain of \{name}")
  }
  guard scope.local_ops is FunctionScope(_, _, active, _) else {
    abort("missing recursive function scope")
  }
  if active.iter().any(previous => previous == key) {
    raise EvalError(
      "recursive function '\{name}' revisits key \{format_val(key)}",
    )
  }
  active.push(key)
  defer ignore(active.pop())
  eval_expr(scope, body)
}

///|
fn builtin_arity(name : String) -> Int32? {
  match name {
    "Len"
    | "Head"
    | "Tail"
    | "Cardinality"
    | "IsFiniteSet"
    | "IsABag"
    | "BagToSet"
    | "SetToBag"
    | "BagCardinality"
    | "BagUnion"
    | "PrintT"
    | "TLCGet"
    | "ToString"
    | "Permutations"
    | "SubBag"
    | "TLCEval"
    | "$OpNot"
    | "$OpNeg"
    | "$OpSubset"
    | "$OpUnion"
    | "$OpDomain" => Some(1)
    "Append"
    | "SelectSeq"
    | "BagIn"
    | "CopiesIn"
    | "Print"
    | "Assert"
    | "BagOfAll"
    | "SortSeq"
    | "$InfixAdd"
    | "$OpSub"
    | "$OpMul"
    | "$OpIntDiv"
    | "$OpMod"
    | "$OpPow"
    | "$OpRange"
    | "$OpSetUnion"
    | "$OpSetInter"
    | "$OpSetDiff"
    | "$OpSubsetEq"
    | "$OpProperSubset"
    | "$OpIn"
    | "$OpNotIn"
    | "$OpConcat"
    | "$OpCross"
    | "$OpEq"
    | "$OpNeq"
    | "$OpLt"
    | "$OpLe"
    | "$OpGt"
    | "$OpGe"
    | "$OpAnd"
    | "$OpOr"
    | "$OpImplies"
    | "$OpIff"
    | "$OpMapTo"
    | "$OpMergeFunc"
    | "$OpBagAdd"
    | "$OpBagSubtract"
    | "$OpBagSubset" => Some(2)
    "SubSeq" => Some(3)
    _ => extension_arity(name)
  }
}

///|
fn EvalCtx::operator_arg(
  self : EvalCtx,
  expr : Expr,
  arity : Int32,
) -> OperatorArg raise TlaError {
  if expr is Lambda(params, body) && params.length() == arity {
    let def = {
      name: "LAMBDA",
      params,
      operator_params: [],
      body,
      is_local: true,
    }
    return {
      name: def.name,
      arity,
      definition: Some(def),
      locals: self.locals,
      local_ops: self.local_ops,
    }
  }
  guard expr is Ident(name) else {
    raise EvalError("expected an operator name with arity \{arity}")
  }
  if self.local_ops.get_arg(name) is Some(arg) {
    if arg.arity != arity {
      raise EvalError(
        "operator '\{name}' has arity \{arg.arity}, expected \{arity}",
      )
    }
    return arg
  }
  if self.local_ops.get(name) is Some(def) {
    if def.params.length() == arity && def.operator_params.is_empty() {
      return {
        name,
        arity,
        definition: Some(def),
        locals: self.locals,
        local_ops: self.local_ops,
      }
    }
  } else if self.defs.get(name) is Some(def) {
    if def.params.length() == arity && def.operator_params.is_empty() {
      return {
        name,
        arity,
        definition: Some(def),
        locals: Empty,
        local_ops: EmptyOps,
      }
    }
  } else if builtin_arity(name) == Some(arity) {
    return {
      name,
      arity,
      definition: None,
      locals: Empty,
      local_ops: EmptyOps,
    }
  }
  raise EvalError(
    "operator '\{name}' must have arity \{arity} and take value parameters",
  )
}

///|
/// Passing a state expression to an action is substitution, not a snapshot.
/// Ordinary rigid parameters (such as a quantified process ID) stay cheap.
fn EvalCtx::state_argument(self : EvalCtx, arg : Expr) -> Bool {
  match arg {
    BoolLit(_) | IntLit(_) | StrLit(_) | BuiltinSet(_) => false
    Ident(name) =>
      !self.locals.contains(name) &&
      (self.local_ops.contains(name) || !self.consts.contains(name))
    _ => true
  }
}

///|
fn EvalCtx::substitute_args(
  self : EvalCtx,
  op : OpDef,
  args : Array[Expr],
) -> Bool {
  if !args.any(arg => self.state_argument(arg)) {
    return false
  }
  if self.local_ops.get(op.name) is Some(_) {
    return expr_reads_next(self, op.body, active=Set([op.name]))
  }
  self.action_params.contains(op.name)
}

///|
// Keep ordinary state arguments as expressions when a higher-order
// action reads the next state. Operator arguments retain their caller scope.
fn EvalCtx::bind_higher_order(
  self : EvalCtx,
  op : OpDef,
  args : Array[Expr],
) -> (EvalCtx, Expr) raise TlaError {
  if !self.substitute_args(op, args) || args.length() != op.params.length() {
    return (self.bind_call(self, op, args), op.body)
  }
  let subst : Map[String, Expr] = Map([])
  let scope = self.bind_call(self, op, args, subst~)
  (
    scope,
    subst_instance_expr(op.body, subst, Map([]), [], Map([]), { next: 0, }),
  )
}

///|
fn EvalCtx::bind_call(
  self : EvalCtx,
  caller : EvalCtx,
  op : OpDef,
  args : Array[Expr],
  subst? : Map[String, Expr],
) -> EvalCtx raise TlaError {
  if op.params.length() != args.length() {
    raise EvalError(
      "operator '\{op.name}' expects \{op.params.length()} args, got \{args.length()}",
    )
  }
  let mut locals = self.locals
  let mut local_ops = self.local_ops
  for i, param in op.params {
    let mut arity = 0
    for pair in op.operator_params {
      if pair.0 == param {
        arity = pair.1
        break
      }
    }
    if arity == 0 {
      if subst is Some(bindings) && caller.state_argument(args[i]) {
        bindings[param] = args[i]
      } else {
        locals = Bind(param, eval_expr(caller, args[i]), locals)
      }
    } else {
      let arg = caller.operator_arg(args[i], arity)
      local_ops = BindOperatorArg(param, arg, local_ops)
    }
  }
  { ..self, locals, local_ops, depth: self.depth + 1, }
}

///|
fn EvalCtx::call_arg(
  self : EvalCtx,
  arg : OperatorArg,
  args : Array[Expr],
) -> TlaVal raise TlaError {
  if args.length() != arg.arity {
    raise EvalError(
      "operator '\{arg.name}' expects \{arg.arity} args, got \{args.length()}",
    )
  }
  match arg.definition {
    Some(def) => {
      let scope = { ..self, locals: arg.locals, local_ops: arg.local_ops, }
      eval_expr(scope.bind_call(self, def, args), def.body)
    }
    None =>
      match eval_builtin_call(self, arg.name, args) {
        Some(v) => v
        None =>
          raise EvalError(
            "unsupported built-in operator argument '\{arg.name}'",
          )
      }
  }
}

///|
fn expect_bool(v : TlaVal, where_label : String) -> Bool raise TlaError {
  match v {
    Bool(b) => b
    _ =>
      raise EvalError(
        "expected BOOLEAN in \{where_label}, got \{format_val(v)}",
      )
  }
}

///|
fn expect_int(v : TlaVal, where_label : String) -> Int64 raise TlaError {
  match v {
    Int(n) => n
    _ =>
      raise EvalError(
        "expected integer in \{where_label}, got \{format_val(v)}",
      )
  }
}

///|
fn expect_set(v : TlaVal, where_label : String) -> Array[TlaVal] raise TlaError {
  match v {
    Set(elems) => elems
    _ => raise EvalError("expected set in \{where_label}, got \{format_val(v)}")
  }
}

///|
fn expect_tuple(
  v : TlaVal,
  where_label : String,
) -> Array[TlaVal] raise TlaError {
  match v {
    Tuple(items) => items
    _ =>
      raise EvalError(
        "expected sequence/tuple in \{where_label}, got \{format_val(v)}",
      )
  }
}

///|
/// TLA+ floor/Euclidean integer division (`\div`) and modulo (`%`) matching Java TLC.
fn tla_floor_div_mod(a : Int64, b : Int64) -> (Int64, Int64) raise TlaError {
  if b == 0L {
    raise EvalError("division by zero")
  }
  let q0 = a / b
  let r0 = a % b
  if r0 != 0L && (r0 < 0L) != (b < 0L) {
    (q0 - 1L, r0 + b)
  } else {
    (q0, r0)
  }
}

///|
fn tla_modulo(a : Int64, b : Int64) -> Int64 raise TlaError {
  if b <= 0L {
    raise EvalError("modulo divisor must be positive, got \{b}")
  }
  let remainder = a % b
  if remainder < 0L {
    remainder + b
  } else {
    remainder
  }
}

///|
fn tla_pow(base : Int64, exp : Int64) -> Int64 raise TlaError {
  if exp < 0L {
    raise EvalError("negative exponent \{exp} in integer power")
  }
  let mut res = 1L
  let mut b = base
  let mut e = exp
  while e > 0L {
    if (e & 1L) == 1L {
      res = res * b
    }
    b = b * b
    e = e >> 1
  }
  res
}

///|
fn bind_pattern(
  pat : BoundPat,
  val : TlaVal,
  out : Array[(String, TlaVal)],
) -> Unit raise TlaError {
  match pat {
    Single(name) => out.push((name, val))
    TuplePat(names) => {
      let items = expect_tuple(val, "tuple pattern binding")
      if items.length() != names.length() {
        raise EvalError(
          "tuple pattern arity mismatch: expected \{names.length()}, got \{items.length()}",
        )
      }
      for i = 0; i < names.length(); i = i + 1 {
        out.push((names[i], items[i]))
      }
    }
  }
}

///|
/// Enumerate all binding combinations across a list of `BoundGroup`s.
fn expand_bound_groups(
  ctx : EvalCtx,
  groups : Array[BoundGroup],
) -> Array[(Array[(String, TlaVal)], Array[TlaVal])] raise TlaError {
  let flat_pats : Array[(BoundPat, Expr)] = []
  for g in groups {
    for p in g.pats {
      flat_pats.push((p, g.domain))
    }
  }
  let results : Array[(Array[(String, TlaVal)], Array[TlaVal])] = []
  fn dfs(
    idx : Int32,
    cur_ctx : EvalCtx,
    bindings : Array[(String, TlaVal)],
    raw_vals : Array[TlaVal],
  ) -> Unit raise TlaError {
    if idx == flat_pats.length() {
      results.push((bindings.copy(), raw_vals.copy()))
      return
    }
    let (pat, dom_expr) = flat_pats[idx]
    let dom_val = eval_expr(cur_ctx, dom_expr)
    let elems = expect_set(dom_val, "quantifier domain")
    for elem in elems {
      let added : Array[(String, TlaVal)] = []
      bind_pattern(pat, elem, added)
      let next_ctx = cur_ctx.with_locals(added)
      let next_bindings = bindings.copy()
      for pair in added {
        next_bindings.push(pair)
      }
      let next_raw = raw_vals.copy()
      next_raw.push(elem)
      dfs(idx + 1, next_ctx, next_bindings, next_raw)
    }
  }
  dfs(0, ctx, [], [])
  results
}

///|
fn visit_bound_contexts(
  ctx : EvalCtx,
  groups : Array[BoundGroup],
  visit : (EvalCtx) -> Bool raise TlaError,
) -> Bool raise TlaError {
  fn group(i : Int32, scope : EvalCtx) -> Bool raise TlaError {
    if i == groups.length() {
      return visit(scope)
    }
    let g = groups[i]
    let elems = expect_set(eval_expr(scope, g.domain), "bound domain")
    fn pattern(j : Int32, sub : EvalCtx) -> Bool raise TlaError {
      if j == g.pats.length() {
        return group(i + 1, sub)
      }
      for elem in elems {
        if !pattern(j + 1, sub.with_pat(g.pats[j], elem)) {
          return false
        }
      }
      true
    }
    pattern(0, scope)
  }
  group(0, ctx)
}

///|
fn EvalCtx::builtin_set_available(self : EvalCtx, name : String) -> Bool {
  !self.locals.contains(name) &&
  !self.local_ops.contains(name) &&
  !self.consts.contains(name) &&
  !self.var_index.contains(name) &&
  !self.defs.contains(name)
}

///|
/// Follow the same value and operator shadowing order as eval_expr.
fn EvalCtx::named_set_body(self : EvalCtx, name : String) -> Expr? {
  if self.locals.contains(name) {
    return None
  }
  match self.local_ops.get(name) {
    Some({ params: [], body, .. }) => Some(body)
    Some(_) => None
    None if self.consts.contains(name) || self.var_index.contains(name) => None
    None =>
      match self.lookup_op(name) {
        Some({ params: [], body, .. }) => Some(body)
        _ => None
      }
  }
}

///|
/// A name alone does not justify skipping evaluation for an empty LHS.
/// Leave cycles and excessive depth to the ordinary evaluator's diagnostics.
fn symbolic_subset_rhs(ctx : EvalCtx, rhs : Expr) -> Bool {
  let mut expr = rhs
  if rhs is Ident(_) {
    let seen : Set[String] = Set([])
    while expr is Ident(name) {
      if ctx.depth + seen.length() >= 256 || seen.contains(name) {
        return false
      }
      guard ctx.named_set_body(name) is Some(body) else { return false }
      seen.insert(name)
      expr = body
    }
  }
  match expr {
    BuiltinSet(name) => ctx.builtin_set_available(name)
    SetFilter(_, _, _)
    | FuncSet(_, _)
    | RecordSet(_)
    | Unary(Subset | Union, _)
    | Bin(Range | SetUnion | SetInter | SetDiff | Cross, _, _) => true
    Call("Seq", args) => args.length() == 1 && ctx.builtin_set_available("Seq")
    _ => false
  }
}

///|
/// Symbolic membership test `val \in set_expr` avoiding materialization of
/// infinite sets (`Nat`, `Int`, `STRING`, `Seq(S)`) or huge function/record/power sets.
fn eval_membership(
  ctx : EvalCtx,
  val : TlaVal,
  set_expr : Expr,
) -> Bool raise TlaError {
  guard ctx.depth <= 256 else {
    raise EvalError("maximum membership recursion depth (256) exceeded")
  }
  if set_expr is Ident(name) && ctx.named_set_body(name) is Some(body) {
    return eval_membership({ ..ctx, depth: ctx.depth + 1, }, val, body)
  }
  match set_expr {
    BuiltinSet(name) if !ctx.builtin_set_available(name) =>
      set_contains(expect_set(eval_expr(ctx, Ident(name)), name), val)
    BuiltinSet("BOOLEAN") =>
      match val {
        Bool(_) => true
        _ => false
      }
    BuiltinSet("Nat") =>
      match val {
        Int(n) => n >= 0L
        _ => false
      }
    BuiltinSet("Int") =>
      match val {
        Int(_) => true
        _ => false
      }
    BuiltinSet("STRING") =>
      match val {
        Str(_) => true
        _ => false
      }
    SetFilter(pat, domain, pred) =>
      eval_membership(ctx, val, domain) &&
      expect_bool(
        eval_expr(ctx.with_pat(pat, val), pred),
        "set filter predicate",
      )
    Bin(Range, lo_e, hi_e) => {
      let lo = expect_int(eval_expr(ctx, lo_e), "interval lower bound")
      let hi = expect_int(eval_expr(ctx, hi_e), "interval upper bound")
      match val {
        Int(n) => n >= lo && n <= hi
        _ => false
      }
    }
    Bin(SetUnion, a, b) =>
      eval_membership(ctx, val, a) || eval_membership(ctx, val, b)
    Bin(SetInter, a, b) =>
      eval_membership(ctx, val, a) && eval_membership(ctx, val, b)
    Bin(SetDiff, a, b) =>
      eval_membership(ctx, val, a) && !eval_membership(ctx, val, b)
    Bin(Cross, a, b) =>
      match val {
        Tuple(items) if items.length() == 2 =>
          eval_membership(ctx, items[0], a) && eval_membership(ctx, items[1], b)
        _ => false
      }
    // Distribute membership over an explicit family without enumerating
    // infinite members such as [Slots -> Int] in Disruptor's RingBuffer.
    Unary(Union, SetEnum(sets)) => {
      for item in sets {
        if eval_membership(ctx, val, item) {
          return true
        }
      }
      false
    }
    Unary(Union, SetMap(body, groups)) =>
      !visit_bound_contexts(ctx, groups, sub => !eval_membership(sub, val, body))
    Unary(Subset, inner) =>
      match val {
        Set(elems) => {
          for e in elems {
            if !eval_membership(ctx, e, inner) {
              return false
            }
          }
          true
        }
        _ => false
      }
    FuncSet(dom_e, cod_e) => {
      let dom_set = expect_set(eval_expr(ctx, dom_e), "function set domain")
      match val {
        Tuple(items) => {
          if dom_set.length() != items.length() {
            return false
          }
          for i = 0; i < items.length(); i = i + 1 {
            if compare_val(dom_set[i], Int((i + 1).to_int64())) != 0 {
              return false
            }
            if !eval_membership(ctx, items[i], cod_e) {
              return false
            }
          }
          true
        }
        Func(entries) => {
          if dom_set.length() != entries.length() {
            return false
          }
          for i = 0; i < entries.length(); i = i + 1 {
            if compare_val(dom_set[i], entries[i].0) != 0 {
              return false
            }
            if !eval_membership(ctx, entries[i].1, cod_e) {
              return false
            }
          }
          true
        }
        _ => false
      }
    }
    RecordSet(fields) => {
      let sorted_fields = fields.copy()
      sorted_fields.sort_by(fn(a, b) { a.0.compare(b.0) })
      match val {
        Func(entries) => {
          if entries.length() != sorted_fields.length() {
            return false
          }
          for i = 0; i < entries.length(); i = i + 1 {
            match entries[i].0 {
              Str(k) if k == sorted_fields[i].0 =>
                if !eval_membership(ctx, entries[i].1, sorted_fields[i].1) {
                  return false
                }
              _ => return false
            }
          }
          true
        }
        Tuple(items) if items.is_empty() && sorted_fields.is_empty() => true
        _ => false
      }
    }
    Call("Seq", args) if args.length() == 1 && ctx.builtin_set_available("Seq") =>
      match val {
        Tuple(items) => {
          for item in items {
            if !eval_membership(ctx, item, args[0]) {
              return false
            }
          }
          true
        }
        _ => false
      }
    Call(name, args) if ctx.lookup_op(name) is Some(op) => {
      if ctx.depth > 256 {
        raise EvalError("maximum expression recursion depth (256) exceeded")
      }
      eval_membership(ctx.bind_call(ctx, op, args), val, op.body)
    }
    _ => {
      let s = expect_set(eval_expr(ctx, set_expr), "\\in right-hand side")
      set_contains(s, val)
    }
  }
}

///|
fn eval_except_path(
  ctx : EvalCtx,
  cur : TlaVal,
  path : Array[ExceptStep],
  step_idx : Int32,
  rhs : Expr,
) -> TlaVal raise TlaError {
  if step_idx >= path.length() {
    return eval_expr(ctx.with_at(cur), rhs)
  }
  let key : TlaVal = match path[step_idx] {
    Field(fname) => Str(fname)
    Index(exprs) =>
      if exprs.length() == 1 {
        eval_expr(ctx, exprs[0])
      } else {
        let vals : Array[TlaVal] = []
        for e in exprs {
          vals.push(eval_expr(ctx, e))
        }
        Tuple(vals)
      }
  }
  replace_function_value(cur, key, old => {
    eval_except_path(ctx, old, path, step_idx + 1, rhs)
  })
}

///|
fn replace_function_value(
  cur : TlaVal,
  key : TlaVal,
  replace : (TlaVal) -> TlaVal raise TlaError,
) -> TlaVal raise TlaError {
  match cur {
    Tuple(items) =>
      match key {
        Int(idx) => {
          if idx < 1L || idx > items.length().to_int64() {
            raise EvalError(
              "EXCEPT index \{idx} out of bounds for tuple of length \{items.length()}",
            )
          }
          let i = idx.to_int() - 1
          let updated = replace(items[i])
          if updated == items[i] {
            return cur
          }
          let copy = items.copy()
          copy[i] = updated
          Tuple(copy)
        }
        _ =>
          raise EvalError("EXCEPT key \{format_val(key)} not in tuple domain")
      }
    Func(entries) => {
      let i = func_entry_index(entries, key)
      if i < 0 {
        raise EvalError("EXCEPT key \{format_val(key)} not in function domain")
      }
      let (k, old) = entries[i]
      let updated = replace(old)
      if updated == old {
        return cur
      }
      let copy = entries.copy()
      copy[i] = (k, updated)
      Func(copy)
    }
    _ =>
      raise EvalError(
        "EXCEPT target must be a function, record, or tuple, got \{format_val(cur)}",
      )
  }
}

///|
fn eval_builtin_call(
  ctx : EvalCtx,
  name : String,
  args : Array[Expr],
) -> TlaVal? raise TlaError {
  match name {
    "Len" if args.length() == 1 => {
      let items = expect_tuple(eval_expr(ctx, args[0]), "Len")
      Some(Int(items.length().to_int64()))
    }
    "Head" if args.length() == 1 => {
      let items = expect_tuple(eval_expr(ctx, args[0]), "Head")
      if items.is_empty() {
        raise EvalError("Head applied to empty sequence")
      }
      Some(items[0])
    }
    "Tail" if args.length() == 1 => {
      let items = expect_tuple(eval_expr(ctx, args[0]), "Tail")
      if items.is_empty() {
        raise EvalError("Tail applied to empty sequence")
      }
      let out : Array[TlaVal] = []
      for i = 1; i < items.length(); i = i + 1 {
        out.push(items[i])
      }
      Some(Tuple(out))
    }
    "Append" if args.length() == 2 => {
      let items = expect_tuple(eval_expr(ctx, args[0]), "Append")
      let elem = eval_expr(ctx, args[1])
      let out = items.copy()
      out.push(elem)
      Some(Tuple(out))
    }
    "SubSeq" if args.length() == 3 => {
      let items = expect_tuple(eval_expr(ctx, args[0]), "SubSeq")
      let m = expect_int(eval_expr(ctx, args[1]), "SubSeq start")
      let n = expect_int(eval_expr(ctx, args[2]), "SubSeq end")
      if m > n {
        return Some(Tuple([]))
      }
      if m < 1L || n > items.length().to_int64() {
        raise EvalError(
          "SubSeq bounds \{m}..\{n} out of range 1..\{items.length()}",
        )
      }
      let out : Array[TlaVal] = []
      for i = m.to_int() - 1; i < n.to_int(); i = i + 1 {
        out.push(items[i])
      }
      Some(Tuple(out))
    }
    "SelectSeq" if args.length() == 2 => {
      let items = expect_tuple(eval_expr(ctx, args[0]), "SelectSeq")
      let pred = ctx.operator_arg(args[1], 1)
      let out : Array[TlaVal] = []
      for item in items {
        let scope = ctx.with_local("$select_seq", item)
        if expect_bool(
            scope.call_arg(pred, [Ident("$select_seq")]),
            "SelectSeq predicate",
          ) {
          out.push(item)
        }
      }
      Some(Tuple(out))
    }
    "SortSeq" if args.length() == 2 => {
      let seq = expect_tuple(eval_expr(ctx, args[0]), "SortSeq").copy()
      let less = ctx.operator_arg(args[1], 2)
      let mut error : TlaError? = None
      seq.sort_by((a, b) => {
        if error is Some(_) {
          return 0
        }
        let scope = ctx.with_locals([("$sort_left", a), ("$sort_right", b)])
        let lhs : Expr = Ident("$sort_left")
        let rhs : Expr = Ident("$sort_right")
        try {
          if expect_bool(scope.call_arg(less, [lhs, rhs]), "SortSeq comparator") {
            -1
          } else if expect_bool(
              scope.call_arg(less, [rhs, lhs]),
              "SortSeq comparator",
            ) {
            1
          } else {
            0
          }
        } catch {
          err => {
            error = Some(err)
            0
          }
        }
      })
      if error is Some(err) {
        raise err
      }
      Some(Tuple(seq))
    }
    "TLCEval" if args.length() == 1 => Some(eval_expr(ctx, args[0]))
    "Cardinality" if args.length() == 1 => {
      let elems = expect_set(eval_expr(ctx, args[0]), "Cardinality")
      Some(Int(elems.length().to_int64()))
    }
    "IsFiniteSet" if args.length() == 1 =>
      match args[0] {
        BuiltinSet("Nat" | "Int" | "STRING" as name) if ctx.builtin_set_available(
            name,
          ) => Some(Bool(false))
        Call("Seq", [domain]) if ctx.builtin_set_available("Seq") =>
          Some(Bool(expect_set(eval_expr(ctx, domain), "Seq").is_empty()))
        _ => {
          let _ = expect_set(eval_expr(ctx, args[0]), "IsFiniteSet")
          Some(Bool(true))
        }
      }
    // Standard Bags module operators
    "IsABag" if args.length() == 1 => {
      let v = eval_expr(ctx, args[0])
      let entries = match v {
        Tuple(items) => {
          let mut ok = true
          for it in items {
            match it {
              Int(k) if k > 0L => ()
              _ => {
                ok = false
                break
              }
            }
          }
          return Some(Bool(ok))
        }
        Func(es) => es
        _ => return Some(Bool(false))
      }
      let mut ok = true
      for pair in entries {
        match pair.1 {
          Int(k) if k > 0L => ()
          _ => {
            ok = false
            break
          }
        }
      }
      Some(Bool(ok))
    }
    "BagToSet" if args.length() == 1 =>
      Some(func_domain(eval_expr(ctx, args[0])))
    "SetToBag" if args.length() == 1 => {
      let elems = expect_set(eval_expr(ctx, args[0]), "SetToBag")
      let entries : Array[(TlaVal, TlaVal)] = []
      for e in elems {
        entries.push((e, Int(1L)))
      }
      Some(make_func(entries))
    }
    "BagIn" if args.length() == 2 => {
      let e = eval_expr(ctx, args[0])
      let bag = eval_expr(ctx, args[1])
      match func_lookup(bag, e) {
        Some(Int(k)) if k > 0L => Some(Bool(true))
        _ => Some(Bool(false))
      }
    }
    "CopiesIn" if args.length() == 2 => {
      let e = eval_expr(ctx, args[0])
      let bag = eval_expr(ctx, args[1])
      match func_lookup(bag, e) {
        Some(Int(k)) => Some(Int(k))
        _ => Some(Int(0L))
      }
    }
    "BagCardinality" if args.length() == 1 => {
      let entries = val_to_func_entries(
        eval_expr(ctx, args[0]),
        "BagCardinality",
      )
      let mut sum = 0L
      for pair in entries {
        sum += expect_int(pair.1, "BagCardinality")
      }
      Some(Int(sum))
    }
    "BagOfAll" if args.length() == 2 => {
      let mapper = ctx.operator_arg(args[0], 1)
      let entries = val_to_func_entries(eval_expr(ctx, args[1]), "BagOfAll")
      let counts : Array[(TlaVal, Int64)] = []
      for (key, count) in entries {
        let scope = ctx.with_local("$bag_key", key)
        let mapped = scope.call_arg(mapper, [Ident("$bag_key")])
        add_bag_count(counts, mapped, bag_count(count, "BagOfAll"))
      }
      Some(make_func(counts.map(pair => (pair.0, Int(pair.1)))))
    }
    "SubBag" if args.length() == 1 => {
      let entries = val_to_func_entries(eval_expr(ctx, args[0]), "SubBag")
      let mut size = 1L
      for (_, multiplicity) in entries {
        let count = bag_count(multiplicity, "SubBag")
        if count >= 50000L || size > 50000L / (1L + count) {
          raise EvalError("SubBag enumeration exceeds limit (50000)")
        }
        size *= 1L + count
      }
      let out : Array[TlaVal] = []
      let selected : Array[(TlaVal, TlaVal)] = []
      fn visit(i : Int32) -> Unit {
        if i == entries.length() {
          out.push(make_func(selected))
          return
        }
        let (key, v) = entries[i]
        visit(i + 1)
        guard v is Int(count) else { return }
        for copies = 1L; copies <= count; copies = copies + 1L {
          selected.push((key, Int(copies)))
          visit(i + 1)
          ignore(selected.pop())
        }
      }
      visit(0)
      Some(normalize_set(out))
    }
    "SubBag" if args.length() == 2 => {
      let b1 = val_to_func_entries(eval_expr(ctx, args[0]), "SubBag")
      let b2 = eval_expr(ctx, args[1])
      for pair in b1 {
        let c1 = expect_int(pair.1, "SubBag")
        let c2 = match func_lookup(b2, pair.0) {
          Some(Int(k)) => k
          _ => 0L
        }
        if c1 > c2 {
          return Some(Bool(false))
        }
      }
      Some(Bool(true))
    }
    "BagUnion" if args.length() == 1 => {
      let bags = expect_set(eval_expr(ctx, args[0]), "BagUnion")
      let acc : Array[(TlaVal, Int64)] = []
      for b in bags {
        let entries = val_to_func_entries(b, "BagUnion")
        for pair in entries {
          let cnt = expect_int(pair.1, "BagUnion")
          let mut found = false
          for i = 0; i < acc.length(); i = i + 1 {
            if compare_val(acc[i].0, pair.0) == 0 {
              acc[i] = (acc[i].0, acc[i].1 + cnt)
              found = true
              break
            }
          }
          if !found && cnt > 0L {
            acc.push((pair.0, cnt))
          }
        }
      }
      let out : Array[(TlaVal, TlaVal)] = []
      for pair in acc {
        out.push((pair.0, Int(pair.1)))
      }
      Some(make_func(out))
    }
    "$OpNot" if args is [a] => Some(eval_expr(ctx, Unary(Not, a)))
    "$OpNeg" if args is [a] => Some(eval_expr(ctx, Unary(Neg, a)))
    "$OpSubset" if args is [a] => Some(eval_expr(ctx, Unary(Subset, a)))
    "$OpUnion" if args is [a] => Some(eval_expr(ctx, Unary(Union, a)))
    "$OpDomain" if args is [a] => Some(eval_expr(ctx, Unary(Domain, a)))
    "$InfixAdd" if args is [a, b] => Some(eval_expr(ctx, Bin(Add, a, b)))
    "$OpSub" if args is [a, b] => Some(eval_expr(ctx, Bin(Sub, a, b)))
    "$OpMul" if args is [a, b] => Some(eval_expr(ctx, Bin(Mul, a, b)))
    "$OpIntDiv" if args is [a, b] => Some(eval_expr(ctx, Bin(IntDiv, a, b)))
    "$OpMod" if args is [a, b] => Some(eval_expr(ctx, Bin(Mod, a, b)))
    "$OpPow" if args is [a, b] => Some(eval_expr(ctx, Bin(Pow, a, b)))
    "$OpRange" if args is [a, b] => Some(eval_expr(ctx, Bin(Range, a, b)))
    "$OpSetUnion" if args is [a, b] => Some(eval_expr(ctx, Bin(SetUnion, a, b)))
    "$OpSetInter" if args is [a, b] => Some(eval_expr(ctx, Bin(SetInter, a, b)))
    "$OpSetDiff" if args is [a, b] => Some(eval_expr(ctx, Bin(SetDiff, a, b)))
    "$OpSubsetEq" if args is [a, b] => Some(eval_expr(ctx, Bin(SubsetEq, a, b)))
    "$OpProperSubset" if args is [a, b] =>
      Some(eval_expr(ctx, Bin(ProperSubset, a, b)))
    "$OpIn" if args is [a, b] => Some(eval_expr(ctx, Bin(In, a, b)))
    "$OpNotIn" if args is [a, b] => Some(eval_expr(ctx, Bin(NotIn, a, b)))
    "$OpConcat" if args is [a, b] => Some(eval_expr(ctx, Bin(Concat, a, b)))
    "$OpCross" if args is [a, b] => Some(eval_expr(ctx, Bin(Cross, a, b)))
    "$OpEq" if args is [a, b] => Some(eval_expr(ctx, Bin(Eq, a, b)))
    "$OpNeq" if args is [a, b] => Some(eval_expr(ctx, Bin(Neq, a, b)))
    "$OpLt" if args is [a, b] => Some(eval_expr(ctx, Bin(Lt, a, b)))
    "$OpLe" if args is [a, b] => Some(eval_expr(ctx, Bin(Le, a, b)))
    "$OpGt" if args is [a, b] => Some(eval_expr(ctx, Bin(Gt, a, b)))
    "$OpGe" if args is [a, b] => Some(eval_expr(ctx, Bin(Ge, a, b)))
    "$OpAnd" if args is [a, b] => Some(eval_expr(ctx, Bin(And, a, b)))
    "$OpOr" if args is [a, b] => Some(eval_expr(ctx, Bin(Or, a, b)))
    "$OpImplies" if args is [a, b] => Some(eval_expr(ctx, Bin(Implies, a, b)))
    "$OpIff" if args is [a, b] => Some(eval_expr(ctx, Bin(Iff, a, b)))
    "$OpMapTo" if args is [a, b] => Some(eval_expr(ctx, Bin(MapTo, a, b)))
    "$OpMergeFunc" if args is [a, b] =>
      Some(eval_expr(ctx, Bin(MergeFunc, a, b)))
    "$OpBagAdd" if args is [a, b] => Some(eval_expr(ctx, Bin(BagAdd, a, b)))
    "$OpBagSubtract" if args is [a, b] =>
      Some(eval_expr(ctx, Bin(BagSubtract, a, b)))
    "$OpBagSubset" if args is [a, b] =>
      Some(eval_expr(ctx, Bin(BagSubset, a, b)))
    "TLCGet" if args.length() == 1 => {
      let argument = eval_expr(ctx, args[0])
      if argument == Str("-Dtlc2.tool.impl.Tool.cdot") {
        return Some(Str("true"))
      }
      guard ctx.final_stats is Some(stats) else {
        raise EvalError("TLCGet statistics require a completed model check")
      }
      match argument {
        Str("stats") => Some(stats)
        Str(key) =>
          match func_lookup(stats, Str(key)) {
            Some(value) => Some(value)
            None => raise EvalError("unsupported TLCGet statistic '\{key}'")
          }
        _ => raise EvalError("TLCGet expects a statistics name")
      }
    }
    "PrintT" if args.length() == 1 => {
      let _ = eval_expr(ctx, args[0])
      Some(Bool(true))
    }
    "Print" if args.length() == 2 => {
      let _ = eval_expr(ctx, args[0])
      Some(eval_expr(ctx, args[1]))
    }
    "Assert" if args.length() == 2 => {
      let cond = expect_bool(eval_expr(ctx, args[0]), "Assert")
      let msg = format_val(eval_expr(ctx, args[1]))
      if !cond {
        raise EvalError("TLC Assert failed: \{msg}")
      }
      Some(Bool(true))
    }
    "ToString" if args.length() == 1 =>
      Some(Str(format_val(eval_expr(ctx, args[0]))))
    "Permutations" if args.length() == 1 => {
      let elems = expect_set(eval_expr(ctx, args[0]), "Permutations")
      if elems.length() > 5 {
        raise EvalError(
          "Permutations of set with \{elems.length()} elements exceeds direct enumeration limit (5); use inside SYMMETRY",
        )
      }
      Some(normalize_set(permutation_values(elems, false)))
    }
    _ => eval_extension_call(ctx, name, args)
  }
}

///|
fn visit_init_domain(
  ctx : EvalCtx,
  expr : Expr,
  label : String,
  emit : (TlaVal) -> Bool raise TlaError,
) -> Bool raise TlaError {
  if ctx.depth > 256 {
    raise EvalError("maximum domain recursion depth (256) exceeded")
  }
  match expr {
    Ident(name) if !ctx.locals.contains(name) && !ctx.var_index.contains(name) =>
      if ctx.lookup_op(name) is Some(op) &&
        op.params.is_empty() &&
        // A cached constant definition has already lost its enumeration
        // order. Only recover literal order when the configured value agrees.
        (
          !ctx.consts.contains(name) ||
          (
            op.body is SetEnum(items) &&
            items.all(item => item is StrLit(_)) &&
            ctx.consts.get(name) == Some(eval_expr(ctx, op.body))
          )
        ) {
        return visit_init_domain(
          { ..ctx, depth: ctx.depth + 1, },
          op.body,
          label,
          emit,
        )
      }
    // TLC orders strings by intern ID. For fresh string literals their
    // first occurrence is the declaration order, not lexical order. Preserve
    // that order only while generating Init, never in canonical set values.
    SetEnum(items) if items.all(item => item is StrLit(_)) => {
      let seen : Set[String] = Set([])
      for item in items {
        if item is StrLit(s) && !seen.contains(s) {
          seen.insert(s)
          if !emit(Str(s)) {
            return false
          }
        }
      }
      return true
    }
    Bin(Range, lo, hi) => {
      let mut n = expect_int(eval_expr(ctx, lo), "interval lower bound")
      let end = expect_int(eval_expr(ctx, hi), "interval upper bound")
      while n <= end {
        if !emit(Int(n)) {
          return false
        }
        if n == end {
          break
        }
        n += 1L
      }
      return true
    }
    Bin(Cross, a, b) =>
      return visit_init_domain(ctx, a, label, x => {
        visit_init_domain(ctx, b, label, y => emit(Tuple([x, y])))
      })
    FuncSet(domain, codomain) => {
      let keys = expect_set(eval_expr(ctx, domain), "function set domain")
      let values = expect_set(eval_expr(ctx, codomain), "function set codomain")
      return visit_function_product(keys.map(key => (key, values)), emit)
    }
    RecordSet(fields) => {
      let axes = fields.map(field => {
        (
          TlaVal::Str(field.0),
          expect_set(eval_expr(ctx, field.1), "record set"),
        )
      })
      axes.sort_by((a, b) => compare_val(a.0, b.0))
      return visit_function_product(axes, emit)
    }
    _ => ()
  }
  for value in expect_set(eval_expr(ctx, expr), label) {
    if !emit(value) {
      return false
    }
  }
  true
}

///|
fn visit_function_product(
  axes : Array[(TlaVal, Array[TlaVal])],
  emit : (TlaVal) -> Bool raise TlaError,
) -> Bool raise TlaError {
  if axes.iter().any(axis => axis.1.is_empty()) {
    return true
  }
  let indices = Array::make(axes.length(), 0)
  while true {
    let entries = axes.mapi((i, axis) => (axis.0, axis.1[indices[i]]))
    if !emit(make_func(entries)) {
      return false
    }
    let mut i = axes.length() - 1
    while i >= 0 {
      indices[i] += 1
      if indices[i] < axes[i].1.length() {
        break
      }
      indices[i] = 0
      i -= 1
    }
    if i < 0 {
      return true
    }
  }
  true
}

///|
// This built-in takes precedence over locals during identifier lookup.
fn is_reserved_value(name : String) -> Bool {
  name == "EmptyBag"
}

///|
fn eval_expr(ctx : EvalCtx, expr : Expr) -> TlaVal raise TlaError {
  if ctx.depth > 256 {
    raise EvalError("maximum evaluation recursion depth (256) exceeded")
  }
  match expr {
    ProfileBranch(_, body) => eval_expr(ctx, body)
    BoolLit(b) => Bool(b)
    IntLit(n) => Int(n)
    StrLit(s) => Str(s)
    At =>
      match ctx.at_val {
        Some(v) => v
        None => raise EvalError("'@' used outside EXCEPT clause")
      }
    Lambda(_, _) =>
      raise EvalError("LAMBDA is only supported as an operator argument")
    BuiltinSet(name) =>
      match name {
        "$unbounded CHOOSE" =>
          raise EvalError(
            "cannot evaluate unbounded CHOOSE (assign its definition in .cfg)",
          )
        _ if !ctx.builtin_set_available(name) => eval_expr(ctx, Ident(name))
        "BOOLEAN" => make_set([Bool(false), Bool(true)])
        _ =>
          raise EvalError(
            "cannot enumerate infinite built-in set '\{name}' (use inside \\in)",
          )
      }
    VarSlot(idx) =>
      match ctx.curr {
        Some(st) => st[idx]
        None =>
          match ctx.next {
            Some(ns) =>
              match ns[idx] {
                Some(v) => v
                None => raise EvalError("UNASSIGNED_VAR:slot_\{idx}")
              }
            None => raise EvalError("UNASSIGNED_VAR:slot_\{idx}")
          }
      }
    NextVarSlot(idx) =>
      match ctx.next {
        Some(ns) =>
          match ns[idx] {
            Some(v) => v
            None => raise EvalError("UNASSIGNED_PRIMED:slot_\{idx}")
          }
        None =>
          raise EvalError(
            "primed variable slot '\{idx}' evaluated outside action context",
          )
      }
    Ident(name) => {
      if is_reserved_value(name) {
        return Tuple([])
      }
      match ctx.locals.get(name) {
        Some(v) => return v
        None => ()
      }
      if !(ctx.local_ops is EmptyOps) {
        match ctx.local_ops.resolve(name) {
          Definition({ params: [], body: FuncDef(_, _) as body, .. }, _) =>
            return eval_expr(ctx.function_scope(name), body)
          Definition(op, index) if op.params.is_empty() => {
            // Do not reuse across prime, ENABLED, binders, EXCEPT @ or
            // a more deeply nested call with less recursion budget.
            if ctx.local_ops is LetScope(defs, _, Some(memo)) &&
              index < defs.length() &&
              physical_equal(op, defs[index]) &&
              physical_equal(ctx.locals, memo.outer.locals) &&
              physical_equal(ctx.curr, memo.outer.curr) &&
              physical_equal(ctx.next, memo.outer.next) &&
              physical_equal(ctx.at_val, memo.outer.at_val) {
              if memo.values[index] is Some((depth, value)) &&
                ctx.depth <= depth {
                return value
              }
              let value = eval_expr({ ..ctx, depth: ctx.depth + 1, }, op.body)
              memo.values[index] = Some((ctx.depth, value))
              return value
            }
            return eval_expr({ ..ctx, depth: ctx.depth + 1, }, op.body)
          }
          Definition(_, _) =>
            raise EvalError("operator '\{name}' requires arguments")
          _ => ()
        }
      }
      match ctx.consts.get(name) {
        Some(v) => return v
        None => ()
      }
      match ctx.var_index.get(name) {
        Some(idx) =>
          match ctx.curr {
            Some(st) => return st[idx]
            None =>
              match ctx.next {
                Some(ns) =>
                  match ns[idx] {
                    Some(v) => return v
                    None => raise EvalError("UNASSIGNED_VAR:\{name}")
                  }
                None => raise EvalError("UNASSIGNED_VAR:\{name}")
              }
          }
        None => ()
      }
      match ctx.lookup_op(name) {
        Some({ params: [], body: FuncDef(_, _) as body, .. }) =>
          eval_expr(ctx.function_scope(name), body)
        Some(op) if op.params.is_empty() =>
          eval_expr({ ..ctx, depth: ctx.depth + 1, }, op.body)
        Some(_) => raise EvalError("operator '\{name}' requires arguments")
        None => raise EvalError("undefined identifier '\{name}'")
      }
    }
    Call(name, args) => {
      let definition = match ctx.local_ops.resolve(name) {
        Argument(arg) => return ctx.call_arg(arg, args)
        Definition(op, _) => Some(op)
        Unbound => ctx.defs.get(name)
      }
      match definition {
        Some(op) if !op.operator_params.is_empty() => {
          let (scope, body) = ctx.bind_higher_order(op, args)
          eval_expr(scope, body)
        }
        Some(op) if args.length() == op.params.length() &&
          ctx.substitute_args(op, args) => {
          let subst = Map([])
          for i, param in op.params {
            subst[param] = args[i]
          }
          let body = subst_instance_expr(op.body, subst, Map([]), [], Map([]), {
            next: 0,
          })
          eval_expr({ ..ctx, depth: ctx.depth + 1, }, body)
        }
        Some(op) => eval_expr(ctx.bind_call(ctx, op, args), op.body)
        None =>
          match eval_builtin_call(ctx, name, args) {
            Some(v) => v
            None => raise EvalError("undefined operator '\{name}'")
          }
      }
    }
    QualifiedCall(segments) => eval_expr(ctx, flatten_qualified_call(segments))
    Unary(Prime, inner) => {
      guard ctx.next is Some(ns) else {
        raise EvalError("prime operator evaluated outside action")
      }
      if inner is VarSlot(idx) {
        match ns[idx] {
          Some(v) => return v
          None => raise EvalError("UNASSIGNED_PRIMED:slot_\{idx}")
        }
      }
      if inner is Ident(name) &&
        !ctx.locals.contains(name) &&
        ctx.var_index.get(name) is Some(idx) {
        match ns[idx] {
          Some(v) => return v
          None => raise EvalError("UNASSIGNED_PRIMED:\{name}")
        }
      }
      // Named state expressions, such as BeanCount', read the next state
      // just like compound expressions under prime.
      if ctx.edge_cache is Some(cache) && physical_equal(cache.slots, ns) {
        return eval_expr(
          { ..ctx, curr: Some(cache.target), next: None, depth: ctx.depth + 1, },
          inner,
        )
      }
      let primed = Array(capacity=ns.length())
      for value in ns {
        guard value is Some(v) else {
          // Next may still be under construction. A value predicate can
          // read the assigned slots without waiting for unrelated variables.
          return eval_expr({ ..ctx, curr: None, depth: ctx.depth + 1, }, inner)
        }
        primed.push(v)
      }
      // ENABLED needs the complete state from which to enumerate actions.
      eval_expr(
        { ..ctx, curr: Some(primed), next: None, depth: ctx.depth + 1, },
        inner,
      )
    }
    Unary(Not, e) => Bool(!expect_bool(eval_expr(ctx, e), "~"))
    Unary(Neg, e) => Int(-expect_int(eval_expr(ctx, e), "unary -"))
    Unary(Domain, e) => func_domain(eval_expr(ctx, e))
    Unary(Union, e) => {
      let outer = expect_set(eval_expr(ctx, e), "UNION")
      let all : Array[TlaVal] = []
      for sub in outer {
        let inner = expect_set(sub, "UNION element")
        for x in inner {
          all.push(x)
        }
      }
      make_set(all)
    }
    Unary(Subset, e) => {
      let base = expect_set(eval_expr(ctx, e), "SUBSET")
      if base.length() > 16 {
        raise EvalError(
          "SUBSET of set with \{base.length()} elements exceeds enumeration limit (16)",
        )
      }
      let out : Array[TlaVal] = [Set([])]
      for elem in base {
        let cur_len = out.length()
        for i = 0; i < cur_len; i = i + 1 {
          match out[i] {
            Set(existing) => {
              let next_arr = existing.copy()
              next_arr.push(elem)
              out.push(Set(next_arr))
            }
            _ => ()
          }
        }
      }
      normalize_set(out)
    }
    Unary(Unchanged, target) =>
      Bool(eval_expr(ctx, target) == eval_expr(ctx, Unary(Prime, target)))
    Unary(Enabled, act) =>
      match ctx.curr {
        Some(st) => Bool(action_enabled(ctx, st, act))
        None if ctx.next is Some(slots) &&
          slots.iter().any(value => value is None) =>
          raise EvalError("UNASSIGNED_PRIMED:__enabled__")
        None => raise EvalError("ENABLED requires a current state")
      }
    Unary(Always, _) | Unary(Eventually, _) =>
      raise EvalError(
        "temporal [] and <> cannot be evaluated on a single state",
      )
    ConjList(items) => {
      for item in items {
        if !expect_bool(eval_expr(ctx, item), "/\\") {
          return Bool(false)
        }
      }
      Bool(true)
    }
    DisjList(items) => {
      for item in items {
        if expect_bool(eval_expr(ctx, item), "\\/") {
          return Bool(true)
        }
      }
      Bool(false)
    }
    Bin(And, a, b) =>
      if !expect_bool(eval_expr(ctx, a), "/\\") {
        Bool(false)
      } else {
        Bool(expect_bool(eval_expr(ctx, b), "/\\"))
      }
    Bin(Or, a, b) =>
      if expect_bool(eval_expr(ctx, a), "\\/") {
        Bool(true)
      } else {
        Bool(expect_bool(eval_expr(ctx, b), "\\/"))
      }
    Bin(Implies, a, b) =>
      if !expect_bool(eval_expr(ctx, a), "=>") {
        Bool(true)
      } else {
        Bool(expect_bool(eval_expr(ctx, b), "=>"))
      }
    Bin(Iff, a, b) => {
      let va = expect_bool(eval_expr(ctx, a), "<=>")
      let vb = expect_bool(eval_expr(ctx, b), "<=>")
      Bool(va == vb)
    }
    Bin(Eq, a, b) => Bool(eval_expr(ctx, a) == eval_expr(ctx, b))
    Bin(Neq, a, b) => Bool(eval_expr(ctx, a) != eval_expr(ctx, b))
    Bin(Lt, a, b) =>
      Bool(
        expect_int(eval_expr(ctx, a), "<") < expect_int(eval_expr(ctx, b), "<"),
      )
    Bin(Le, a, b) =>
      Bool(
        expect_int(eval_expr(ctx, a), "<=") <=
        expect_int(eval_expr(ctx, b), "<="),
      )
    Bin(Gt, a, b) =>
      Bool(
        expect_int(eval_expr(ctx, a), ">") > expect_int(eval_expr(ctx, b), ">"),
      )
    Bin(Ge, a, b) =>
      Bool(
        expect_int(eval_expr(ctx, a), ">=") >=
        expect_int(eval_expr(ctx, b), ">="),
      )
    Bin(In, a, b) => Bool(eval_membership(ctx, eval_expr(ctx, a), b))
    Bin(NotIn, a, b) => Bool(!eval_membership(ctx, eval_expr(ctx, a), b))
    Bin(SubsetEq, a, b) => {
      let sa = expect_set(eval_expr(ctx, a), "\\subseteq")
      if symbolic_subset_rhs(ctx, b) {
        for x in sa {
          if !eval_membership(ctx, x, b) {
            return Bool(false)
          }
        }
      } else {
        let sb = expect_set(eval_expr(ctx, b), "\\subseteq")
        for x in sa {
          if !set_contains(sb, x) {
            return Bool(false)
          }
        }
      }
      Bool(true)
    }
    Bin(ProperSubset, a, b) => {
      let sa = expect_set(eval_expr(ctx, a), "\\subset")
      let sb = expect_set(eval_expr(ctx, b), "\\subset")
      if sa.length() >= sb.length() {
        return Bool(false)
      }
      for x in sa {
        if !set_contains(sb, x) {
          return Bool(false)
        }
      }
      Bool(true)
    }
    Bin(SetUnion, a, b) => {
      let sa = expect_set(eval_expr(ctx, a), "\\cup")
      let sb = expect_set(eval_expr(ctx, b), "\\cup")
      set_union_sorted(sa, sb)
    }
    Bin(SetInter, a, b) => {
      let sa = expect_set(eval_expr(ctx, a), "\\cap")
      let sb = expect_set(eval_expr(ctx, b), "\\cap")
      let out : Array[TlaVal] = []
      for x in sa {
        if set_contains(sb, x) {
          out.push(x)
        }
      }
      Set(out)
    }
    Bin(SetDiff, a, b) => {
      let sa = expect_set(eval_expr(ctx, a), "\\")
      let sb = expect_set(eval_expr(ctx, b), "\\")
      let out : Array[TlaVal] = []
      for x in sa {
        if !set_contains(sb, x) {
          out.push(x)
        }
      }
      Set(out)
    }
    Bin(Range, a, b) => {
      let lo = expect_int(eval_expr(ctx, a), "..")
      let hi = expect_int(eval_expr(ctx, b), "..")
      if hi < lo {
        return Set([])
      }
      let span = hi.reinterpret_as_uint64() - lo.reinterpret_as_uint64()
      if span > 100000UL {
        raise EvalError(
          "interval \{lo}..\{hi} exceeds enumeration limit (100000)",
        )
      }
      let out : Array[TlaVal] = []
      for offset = 0UL; offset <= span; offset = offset + 1UL {
        out.push(Int(lo + offset.reinterpret_as_int64()))
      }
      Set(out)
    }
    Bin(Concat, a, b) => {
      let sa = expect_tuple(eval_expr(ctx, a), "\\o")
      let sb = expect_tuple(eval_expr(ctx, b), "\\o")
      let out = sa.copy()
      for x in sb {
        out.push(x)
      }
      Tuple(out)
    }
    Bin(Add, a, b) =>
      Int(
        expect_int(eval_expr(ctx, a), "+") + expect_int(eval_expr(ctx, b), "+"),
      )
    Bin(Sub, a, b) =>
      Int(
        expect_int(eval_expr(ctx, a), "-") - expect_int(eval_expr(ctx, b), "-"),
      )
    Bin(Mul, a, b) =>
      Int(
        expect_int(eval_expr(ctx, a), "*") * expect_int(eval_expr(ctx, b), "*"),
      )
    Bin(IntDiv, a, b) => {
      let va = expect_int(eval_expr(ctx, a), "\\div")
      let vb = expect_int(eval_expr(ctx, b), "\\div")
      let (q, _) = tla_floor_div_mod(va, vb)
      Int(q)
    }
    Bin(Mod, a, b) => {
      let va = expect_int(eval_expr(ctx, a), "%")
      let vb = expect_int(eval_expr(ctx, b), "%")
      Int(tla_modulo(va, vb))
    }
    Bin(Pow, a, b) =>
      Int(
        tla_pow(
          expect_int(eval_expr(ctx, a), "^"),
          expect_int(eval_expr(ctx, b), "^"),
        ),
      )
    Bin(Cross, a, b) => {
      let sa = expect_set(eval_expr(ctx, a), "\\X")
      let sb = expect_set(eval_expr(ctx, b), "\\X")
      if sa.length().to_int64() * sb.length().to_int64() > 50000L {
        raise EvalError("Cartesian product enumeration exceeds limit (50000)")
      }
      let out : Array[TlaVal] = []
      for x in sa {
        for y in sb {
          out.push(Tuple([x, y]))
        }
      }
      normalize_set(out)
    }
    Bin(BagAdd | BagSubtract | BagSubset as op, a, b) =>
      eval_bag_binary(op, eval_expr(ctx, a), eval_expr(ctx, b))
    Bin(MapTo, k, v) => make_func([(eval_expr(ctx, k), eval_expr(ctx, v))])
    Bin(MergeFunc, a, b) => {
      let va = eval_expr(ctx, a)
      let vb = eval_expr(ctx, b)
      let entries_a = val_to_func_entries(va, "@@")
      let entries_b = val_to_func_entries(vb, "@@")
      let merged : Array[(TlaVal, TlaVal)] = []
      for pa in entries_a {
        merged.push(pa)
      }
      for pb in entries_b {
        let mut exists = false
        for pa in entries_a {
          if compare_val(pa.0, pb.0) == 0 {
            exists = true
            break
          }
        }
        if !exists {
          merged.push(pb)
        }
      }
      make_func(merged)
    }
    Bin(Compose, first, second) =>
      Bool(eval_action_composition(ctx, first, second))
    Bin(LeadsTo, _, _) =>
      raise EvalError("temporal '~>' cannot be evaluated on a single state")
    IfThenElse(cond, t, f) =>
      if expect_bool(eval_expr(ctx, cond), "IF condition") {
        eval_expr(ctx, t)
      } else {
        eval_expr(ctx, f)
      }
    CaseExpr(arms, other) => {
      for arm in arms {
        if expect_bool(eval_expr(ctx, arm.0), "CASE guard") {
          return eval_expr(ctx, arm.1)
        }
      }
      match other {
        Some(e) => eval_expr(ctx, e)
        None => raise EvalError("no CASE arm matched and no OTHER branch given")
      }
    }
    LetIn(defs, body) if defs.length() > 1 => {
      let memo : LetMemo = {
        outer: ctx,
        values: FixedArray::make(defs.length(), None),
      }
      let local_ops = LetScope(defs, ctx.local_ops, Some(memo))
      eval_expr({ ..ctx, local_ops, depth: ctx.depth + 1, }, body)
    }
    LetIn(local_defs, body) => eval_expr(ctx.with_local_ops(local_defs), body)
    LetInst(_, _, _) =>
      raise EvalError(
        "local INSTANCE requires module expansion via expand_instances",
      )
    TemporalQuant(universal, _, _) => {
      let sym = if universal { "\\AA" } else { "\\EE" }
      raise EvalError("temporal quantifier '\{sym}' is unsupported")
    }
    ForAll(groups, body) => {
      fn check_all(
        gi : Int32,
        pi : Int32,
        cur_ctx : EvalCtx,
      ) -> Bool raise TlaError {
        if gi == groups.length() {
          return expect_bool(eval_expr(cur_ctx, body), "\\A body")
        }
        let g = groups[gi]
        let elems = expect_set(
          eval_expr(cur_ctx, g.domain),
          "quantifier domain",
        )
        let next_gi = if pi + 1 < g.pats.length() { gi } else { gi + 1 }
        let next_pi = if pi + 1 < g.pats.length() { pi + 1 } else { 0 }
        let pat = g.pats[pi]
        for elem in elems {
          let sub = cur_ctx.with_pat(pat, elem)
          if !check_all(next_gi, next_pi, sub) {
            return false
          }
        }
        true
      }
      Bool(check_all(0, 0, ctx))
    }
    Exists(groups, body) => {
      fn check_any(
        gi : Int32,
        pi : Int32,
        cur_ctx : EvalCtx,
      ) -> Bool raise TlaError {
        if gi == groups.length() {
          return expect_bool(eval_expr(cur_ctx, body), "\\E body")
        }
        let g = groups[gi]
        let elems = expect_set(
          eval_expr(cur_ctx, g.domain),
          "quantifier domain",
        )
        let next_gi = if pi + 1 < g.pats.length() { gi } else { gi + 1 }
        let next_pi = if pi + 1 < g.pats.length() { pi + 1 } else { 0 }
        let pat = g.pats[pi]
        for elem in elems {
          let sub = cur_ctx.with_pat(pat, elem)
          if check_any(next_gi, next_pi, sub) {
            return true
          }
        }
        false
      }
      Bool(check_any(0, 0, ctx))
    }
    Choose(pat, domain, pred) => {
      let elems = expect_set(eval_expr(ctx, domain), "CHOOSE domain")
      for elem in choice_order(elems) {
        let sub = ctx.with_pat(pat, elem)
        if expect_bool(eval_expr(sub, pred), "CHOOSE predicate") {
          return elem
        }
      }
      raise EvalError("CHOOSE found no element satisfying predicate")
    }
    SetEnum(items) => {
      let vals : Array[TlaVal] = []
      for item in items {
        vals.push(eval_expr(ctx, item))
      }
      normalize_set(vals)
    }
    SetFilter(pat, domain, pred) => {
      let elems = expect_set(eval_expr(ctx, domain), "set filter domain")
      let kept : Array[TlaVal] = []
      for elem in elems {
        let sub = ctx.with_pat(pat, elem)
        if expect_bool(eval_expr(sub, pred), "set filter predicate") {
          kept.push(elem)
        }
      }
      Set(kept)
    }
    SetMap(body, groups) => {
      let out : Array[TlaVal] = []
      ignore(
        visit_bound_contexts(ctx, groups, sub => {
          out.push(eval_expr(sub, body))
          true
        }),
      )
      normalize_set(out)
    }
    TupleLit(items) => {
      let vals : Array[TlaVal] = []
      for item in items {
        vals.push(eval_expr(ctx, item))
      }
      Tuple(vals)
    }
    RecordLit(fields) => {
      let entries : Array[(TlaVal, TlaVal)] = []
      for f in fields {
        entries.push((Str(f.0), eval_expr(ctx, f.1)))
      }
      make_func(entries)
    }
    RecordSet(fields) => {
      let eval_fields : Array[(String, Array[TlaVal])] = []
      for f in fields {
        eval_fields.push((f.0, expect_set(eval_expr(ctx, f.1), "record set")))
      }
      if eval_fields.iter().any(field => field.1.is_empty()) {
        return Set([])
      }
      let mut total = 1L
      for field in eval_fields {
        total *= field.1.length().to_int64()
        if total > 50000L {
          raise EvalError("record set enumeration exceeds limit (50000)")
        }
      }
      let out : Array[TlaVal] = []
      fn build(idx : Int32, acc : Array[(TlaVal, TlaVal)]) -> Unit {
        if idx == eval_fields.length() {
          out.push(make_func(acc))
          return
        }
        let (fname, vals) = eval_fields[idx]
        for v in vals {
          let next_acc = acc.copy()
          next_acc.push((Str(fname), v))
          build(idx + 1, next_acc)
        }
      }
      build(0, [])
      normalize_set(out)
    }
    // A single binder visits the canonical domain once, in key order.
    // Projecting a field over the entire domain of a record-valued function
    // preserves its keys and representation, even under prime or UNCHANGED.
    FuncDef([{ pats: [Single(name)], domain, }], body) => {
      let keys = expect_set(eval_expr(ctx, domain), "quantifier domain")
      if body is RecordField(FuncApply(VarSlot(slot), [Ident(index)]), field) &&
        index == name &&
        !is_reserved_value(name) &&
        ctx.depth < 256 &&
        ctx.curr is Some(state) &&
        state[slot] is Func(rows) &&
        rows.length() == keys.length() {
        let idx = if ctx.next is None { slot * 2 + 1 } else { slot * 2 }
        if ctx.edge_cache is Some(cache) &&
          cache.projections[idx] is Some(hit) &&
          physical_equal(hit.rows, rows) &&
          hit.field == field &&
          physical_equal(hit.keys, keys) {
          return hit.value
        }
        let entries = Array(capacity=keys.length())
        let key = TlaVal::Str(field)
        for i, (k, row) in rows {
          guard k == keys[i] && func_lookup(row, key) is Some(v) else { break }
          entries.push((k, v))
        }
        if entries.length() == keys.length() {
          let value = TlaVal::Func(entries)
          if ctx.edge_cache is Some(cache) {
            cache.projections[idx] = Some({ rows, field, keys, value, })
          }
          return value
        }
      }
      let entries = Array(capacity=keys.length())
      for k in keys {
        entries.push((k, eval_expr(ctx.with_local(name, k), body)))
      }
      make_func(entries)
    }
    FuncDef(groups, body) => {
      let combos = expand_bound_groups(ctx, groups)
      let entries : Array[(TlaVal, TlaVal)] = []
      for combo in combos {
        let sub = ctx.with_locals(combo.0)
        let key = if combo.1.length() == 1 {
          combo.1[0]
        } else {
          Tuple(combo.1)
        }
        entries.push((key, eval_expr(sub, body)))
      }
      make_func(entries)
    }
    FuncSet(dom_e, cod_e) => {
      let dom = expect_set(eval_expr(ctx, dom_e), "function set domain")
      let cod = expect_set(eval_expr(ctx, cod_e), "function set codomain")
      let mut total = 1L
      for _ in dom {
        total *= cod.length().to_int64()
        if total > 50000L {
          raise EvalError("function set enumeration exceeds limit (50000)")
        }
      }
      let out : Array[TlaVal] = []
      fn build_fn(idx : Int32, acc : Array[(TlaVal, TlaVal)]) -> Unit {
        if idx == dom.length() {
          out.push(make_func(acc))
          return
        }
        for c in cod {
          let next_acc = acc.copy()
          next_acc.push((dom[idx], c))
          build_fn(idx + 1, next_acc)
        }
      }
      build_fn(0, [])
      normalize_set(out)
    }
    FuncApply(target, args) => {
      let key = if args.length() == 1 {
        eval_expr(ctx, args[0])
      } else {
        let vals : Array[TlaVal] = []
        for a in args {
          vals.push(eval_expr(ctx, a))
        }
        Tuple(vals)
      }
      if target is Ident(name) && !ctx.locals.contains(name) {
        if ctx.local_ops.get(name)
          is Some({ params: [], body: FuncDef(groups, body), .. }) {
          return apply_func_definition(ctx, name, groups, body, key)
        }
        if !ctx.consts.contains(name) &&
          !ctx.var_index.contains(name) &&
          ctx.lookup_op(name)
          is Some({ params: [], body: FuncDef(groups, body), .. }) {
          return apply_func_definition(ctx, name, groups, body, key)
        }
      }
      let f = eval_expr(ctx, target)
      match func_lookup(f, key) {
        Some(v) => v
        None =>
          raise EvalError(
            "key \{format_val(key)} not in domain of \{format_val(f)}",
          )
      }
    }
    RecordField(target, fname) => {
      let f = eval_expr(ctx, target)
      match func_lookup(f, Str(fname)) {
        Some(v) => v
        None =>
          raise EvalError(
            "field '\{fname}' not present in record \{format_val(f)}",
          )
      }
    }
    Except(base_e, clauses) => {
      let mut cur = eval_expr(ctx, base_e)
      for clause in clauses {
        cur = eval_except_path(ctx, cur, clause.path, 0, clause.value)
      }
      cur
    }
    StutterAction(action, target) =>
      Bool(
        eval_expr(ctx, target) == eval_expr(ctx, Unary(Prime, target)) ||
        expect_bool(eval_expr(ctx, action), "[action]_vars"),
      )
    Fairness(_, _, _) =>
      raise EvalError("fairness cannot be evaluated as a state or action value")
  }
}

///|
fn bag_count(value : TlaVal, label : String) -> Int64 raise TlaError {
  let count = expect_int(value, label)
  if count <= 0L {
    raise EvalError("\{label} requires positive multiplicities")
  }
  count
}

///|
fn add_bag_count(
  counts : Array[(TlaVal, Int64)],
  key : TlaVal,
  count : Int64,
) -> Unit raise TlaError {
  for i, pair in counts {
    if pair.0 == key {
      let sum = pair.1 + count
      if sum < pair.1 {
        raise EvalError("bag multiplicity overflow")
      }
      counts[i] = (pair.0, sum)
      return
    }
  }
  counts.push((key, count))
}

///|
fn eval_bag_binary(
  op : BinOp,
  lhs : TlaVal,
  rhs : TlaVal,
) -> TlaVal raise TlaError {
  let a = val_to_func_entries(lhs, "bag operator")
  let b = val_to_func_entries(rhs, "bag operator")
  let result : Array[(TlaVal, TlaVal)] = []
  for (key, value) in a {
    let count = bag_count(value, "bag operator")
    let other = match func_lookup(rhs, key) {
      Some(v) => bag_count(v, "bag operator")
      None => 0L
    }
    if op == BagSubset && count > other {
      return Bool(false)
    }
    let remaining = if op == BagAdd { count + other } else { count - other }
    if op == BagAdd && remaining < count {
      raise EvalError("bag multiplicity overflow")
    }
    if remaining > 0L {
      result.push((key, Int(remaining)))
    }
  }
  for (key, value) in b {
    let _ = bag_count(value, "bag operator")
    if op == BagAdd && func_lookup(lhs, key) is None {
      result.push((key, value))
    }
  }
  if op == BagSubset {
    Bool(true)
  } else {
    make_func(result)
  }
}

///|
fn val_to_func_entries(
  v : TlaVal,
  label : String,
) -> Array[(TlaVal, TlaVal)] raise TlaError {
  match v {
    Func(entries) => entries
    Tuple(items) => {
      let out : Array[(TlaVal, TlaVal)] = []
      for i = 0; i < items.length(); i = i + 1 {
        out.push((Int((i + 1).to_int64()), items[i]))
      }
      out
    }
    _ => raise EvalError("expected function/tuple in \{label}")
  }
}

///|
/// Evaluate a standalone TLA+ expression with optional constant bindings.
pub fn eval_expr_standalone(
  expr : Expr,
  constants~ : Array[(String, TlaVal)] = [],
) -> TlaVal raise TlaError {
  let consts : Map[String, TlaVal] = Map([])
  for pair in constants {
    consts.set(pair.0, pair.1)
  }
  let ctx : EvalCtx = {
    defs: Map([]),
    action_params: Set([]),
    consts,
    var_index: Map([]),
    curr: None,
    next: None,
    locals: Empty,
    local_ops: EmptyOps,
    at_val: None,
    final_stats: None,
    edge_cache: None,
    depth: 0,
  }
  eval_expr(ctx, expr)
}
