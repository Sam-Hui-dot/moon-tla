///|
/// A static diagnostic. Line and column are 1-based in the named source.
#derive(Debug, Eq, ToJson)
pub(all) struct LintDiagnostic {
  code : String
  severity : String
  source : String
  line : Int32
  column : Int32
  message : String
  suggestion : String
}

///|
fn lint_note(
  out : Array[LintDiagnostic],
  code : String,
  source : String,
  site : Token,
  message : String,
  suggestion : String,
  severity~ : String = "warning",
) -> Unit {
  out.push({
    code,
    severity,
    source,
    line: site.line,
    column: site.col,
    message,
    suggestion,
  })
}

///|
fn lint_syntax(
  out : Array[LintDiagnostic],
  source : String,
  error : Error,
) -> Unit {
  let message = error_message(error)
  // Both parser families put a line and optional column after these prefixes.
  let mut location = false
  let mut line = 1
  let mut col = 1
  for word in message.split(" ") {
    let value = word.to_owned()
    if location {
      let mut number = 0
      let mut column = false
      for ch in value {
        if is_digit(ch) {
          number = number * 10 + ch.to_int() - '0'.to_int()
        } else if ch == ':' && !column {
          line = number.max(1)
          column = true
          number = 0
        } else {
          break
        }
      }
      if column {
        col = number.max(1)
      } else {
        line = number.max(1)
      }
      break
    }
    location = value == "line" || value == "PlusCal"
  }
  let unsupported = message.contains("unsupported") ||
    message.contains("unknown backslash operator") ||
    message.contains("unexpected keyword 'INSTANCE'") ||
    message.contains("temporal quantifier") ||
    message.contains("more than two factors")
  lint_note(
    out,
    if unsupported {
      "unsupported-syntax"
    } else {
      "syntax-error"
    },
    source,
    { kind: Eof, line, col, },
    message,
    if unsupported {
      "Use a supported equivalent or run this construct in the reference TLC toolchain."
    } else {
      "Correct the syntax at this location and lint again."
    },
    severity="error",
  )
}

///|
fn lint_pat_scope(scope : Set[String], pat : BoundPat) -> Set[String] {
  match pat {
    Single(name) => extend_bound(scope, [name])
    TuplePat(names) => extend_bound(scope, names)
  }
}

///|
fn lint_refs(
  expr : Expr,
  scope : Set[String],
  visit : (String, Bool) -> Unit,
  primed~ : Bool = false,
  temporal_quantifier? : (Bool) -> Unit,
) -> Unit {
  fn walk(e : Expr) -> Unit {
    lint_refs(e, scope, visit, primed~, temporal_quantifier?)
  }
  fn name(n : String) -> Unit {
    if !scope.contains(n) {
      visit(n, primed)
    }
  }
  match expr {
    Ident(n) => if !n.has_prefix("$Op") && n != "$InfixAdd" { name(n) }
    Call(n, args) => {
      if !n.has_prefix("$Op") && n != "$InfixAdd" {
        name(n)
      }
      args.each(walk)
    }
    QualifiedCall(segments) => {
      let flat = flatten_qualified_call(segments)
      match flat {
        Ident(n) => name(n)
        Call(n, _) => name(n)
        _ => ()
      }
      for seg in segments {
        seg.1.each(walk)
      }
    }
    Lambda(params, body) =>
      lint_refs(
        body,
        extend_bound(scope, params),
        visit,
        primed~,
        temporal_quantifier?,
      )
    Unary(Prime, inner) =>
      lint_refs(inner, scope, visit, primed=true, temporal_quantifier?)
    Unary(_, inner) | RecordField(inner, _) | ProfileBranch(_, inner) =>
      walk(inner)
    Bin(_, a, b) | FuncSet(a, b) | StutterAction(a, b) | Fairness(_, a, b) => {
      walk(a)
      walk(b)
    }
    ConjList(items) | DisjList(items) | SetEnum(items) | TupleLit(items) =>
      items.each(walk)
    IfThenElse(cond, a, b) => {
      walk(cond)
      walk(a)
      walk(b)
    }
    CaseExpr(arms, other) => {
      for (cond, branch) in arms {
        walk(cond)
        walk(branch)
      }
      if other is Some(e) {
        walk(e)
      }
    }
    LetIn(defs, body) => {
      let locals = extend_bound(scope, defs.map(d => d.name))
      for def in defs {
        lint_refs(
          def.body,
          extend_bound(locals, def.params),
          visit,
          primed~,
          temporal_quantifier?,
        )
      }
      lint_refs(body, locals, visit, primed~, temporal_quantifier?)
    }
    LetInst(insts, defs, body) => {
      let locals = extend_bound(scope, defs.map(d => d.name))
      for inst in insts {
        let iscope = extend_bound(locals, inst.params)
        for (_, e) in inst.subst {
          lint_refs(e, iscope, visit, primed~, temporal_quantifier?)
        }
      }
      for def in defs {
        lint_refs(
          def.body,
          extend_bound(locals, def.params),
          visit,
          primed~,
          temporal_quantifier?,
        )
      }
      lint_refs(body, locals, visit, primed~, temporal_quantifier?)
    }
    TemporalQuant(universal, vars, body) => {
      if temporal_quantifier is Some(report) {
        report(universal)
      }
      lint_refs(
        body,
        extend_bound(scope, vars),
        visit,
        primed~,
        temporal_quantifier?,
      )
    }
    Choose(pat, domain, body) | SetFilter(pat, domain, body) => {
      walk(domain)
      lint_refs(
        body,
        lint_pat_scope(scope, pat),
        visit,
        primed~,
        temporal_quantifier?,
      )
    }
    ForAll(groups, body)
    | Exists(groups, body)
    | SetMap(body, groups)
    | FuncDef(groups, body) => {
      let mut nested = scope
      for g in groups {
        lint_refs(g.domain, nested, visit, primed~, temporal_quantifier?)
        for pat in g.pats {
          nested = lint_pat_scope(nested, pat)
        }
      }
      lint_refs(body, nested, visit, primed~, temporal_quantifier?)
    }
    RecordLit(fields) | RecordSet(fields) =>
      for (_, value) in fields {
        walk(value)
      }
    FuncApply(target, args) => {
      walk(target)
      args.each(walk)
    }
    Except(base, clauses) => {
      walk(base)
      for clause in clauses {
        for step in clause.path {
          if step is Index(keys) {
            keys.each(walk)
          }
        }
        walk(clause.value)
      }
    }
    _ => ()
  }
}

///|
fn lint_constant_bool(expr : Expr) -> Bool? {
  match expr {
    BoolLit(b) => Some(b)
    Unary(Not, e) => lint_constant_bool(e).map(b => !b)
    Bin(Eq | Neq as op, a, b) => {
      let eq = match (a, b) {
        (IntLit(x), IntLit(y)) => x == y
        (StrLit(x), StrLit(y)) => x == y
        (BoolLit(x), BoolLit(y)) => x == y
        _ => return None
      }
      Some(if op == Eq { eq } else { !eq })
    }
    Bin(And, a, b) => lint_constant_bool(ConjList([a, b]))
    Bin(Or, a, b) => lint_constant_bool(DisjList([a, b]))
    ConjList(items) | DisjList(items) => {
      let identity = expr is ConjList(_)
      let mut unknown = false
      for item in items {
        match lint_constant_bool(item) {
          Some(value) if value != identity => return Some(value)
          None => unknown = true
          _ => ()
        }
      }
      if unknown {
        None
      } else {
        Some(identity)
      }
    }
    _ => None
  }
}

///|
priv struct LintWrites {
  assigned : Set[String]
  read_primes : Set[String]
}

///|
fn lint_writes_empty() -> LintWrites {
  { assigned: Set([]), read_primes: Set([]), }
}

///|
fn lint_combine(
  left : LintWrites,
  right : LintWrites,
  alternatives : Bool,
) -> LintWrites {
  let assigned = if alternatives {
    left.assigned.intersection(right.assigned)
  } else {
    left.assigned.union(right.assigned)
  }
  { assigned, read_primes: left.read_primes.union(right.read_primes), }
}

///|
fn lint_unchanged(
  expr : Expr,
  vars : Set[String],
  defs : Map[String, OpDef],
  scope : Set[String],
  depth : Int32,
) -> Set[String]? {
  if depth > 24 {
    return None
  }
  match expr {
    Ident(name) if !scope.contains(name) && vars.contains(name) =>
      Some(Set([name]))
    Ident(name) if !scope.contains(name) &&
      defs.get(name) is Some(def) &&
      def.params.is_empty() =>
      lint_unchanged(def.body, vars, defs, scope, depth + 1)
    TupleLit(items) => {
      let result : Set[String] = Set([])
      for item in items {
        guard lint_unchanged(item, vars, defs, scope, depth + 1) is Some(names) else {
          return None
        }
        for name in names {
          result.insert(name)
        }
      }
      Some(result)
    }
    _ => None
  }
}

///|
// Compute assignments on every feasible path. None represents writes that
// cannot be resolved statically, such as an operator parameter.
fn lint_action_writes(
  expr : Expr,
  vars : Set[String],
  defs : Map[String, OpDef],
  scope : Set[String],
  depth : Int32,
) -> LintWrites? {
  if depth > 32 {
    return None
  }
  fn analyze(e : Expr) -> LintWrites? {
    lint_action_writes(e, vars, defs, scope, depth + 1)
  }
  fn merge(items : Array[Expr], alternatives : Bool) -> LintWrites? {
    let mut result : LintWrites? = None
    for item in items {
      if alternatives && lint_constant_bool(item) == Some(false) {
        continue
      }
      guard analyze(item) is Some(writes) else { return None }
      result = Some(
        match result {
          Some(current) => lint_combine(current, writes, alternatives)
          None => writes
        },
      )
    }
    Some(result.unwrap_or(lint_writes_empty()))
  }
  match expr {
    ConjList(items) => merge(items, false)
    DisjList(items) => merge(items, true)
    Bin(And, a, b) => merge([a, b], false)
    Bin(Compose, _, second) => analyze(second)
    Bin(Or, a, b) => merge([a, b], true)
    IfThenElse(cond, a, b) =>
      match lint_constant_bool(cond) {
        Some(true) => analyze(a)
        Some(false) => analyze(b)
        None => merge([a, b], true)
      }
    CaseExpr(arms, other) => {
      let branches = arms.filter_map(arm => {
        if lint_constant_bool(arm.0) == Some(false) {
          None
        } else {
          Some(arm.1)
        }
      })
      if other is Some(e) {
        branches.push(e)
      }
      merge(branches, true)
    }
    Exists(groups, body) | ForAll(groups, body) => {
      let mut nested = scope
      for group in groups {
        for pat in group.pats {
          nested = lint_pat_scope(nested, pat)
        }
      }
      lint_action_writes(body, vars, defs, nested, depth + 1)
    }
    LetIn(local_defs, body) => {
      let nested = defs.copy()
      for d in local_defs {
        nested[d.name] = d
      }
      lint_action_writes(body, vars, nested, scope, depth + 1)
    }
    Unary(Unchanged, target) =>
      lint_unchanged(target, vars, defs, scope, 0).map(assigned => {
        assigned,
        read_primes: Set([]),
      })
    Ident(name) | Call(name, _) if !scope.contains(name) &&
      defs.get(name) is Some(def) => {
      if !def.operator_params.is_empty() {
        return None
      }
      if expr is Call(_, args) && !args.is_empty() {
        let depends : Ref[Bool] = { val: false, }
        for arg in args {
          lint_refs(arg, scope, (n, _) => {
            if vars.contains(n) {
              depends.val = true
            }
          })
        }
        if depends.val {
          return None
        }
      }
      lint_action_writes(
        def.body,
        vars,
        defs,
        extend_bound(scope, def.params),
        depth + 1,
      )
    }
    Call(name, _) if scope.contains(name) => None
    _ => {
      let result = lint_writes_empty()
      fn assign(target : Expr) -> Unit {
        if target is Unary(Prime, Ident(name)) &&
          vars.contains(name) &&
          !scope.contains(name) {
          result.assigned.insert(name)
        }
      }
      match expr {
        Bin(Eq, a, b) if a != b => {
          assign(a)
          if result.assigned.is_empty() {
            assign(b)
          }
        }
        Bin(In, target, _) => assign(target)
        _ => ()
      }
      lint_refs(expr, scope, (name, primed) => {
        if primed && vars.contains(name) {
          result.read_primes.insert(name)
        }
      })
      Some(result)
    }
  }
}

///|
fn lint_cfg_section(name : String) -> String {
  match name {
    "INVARIANTS" => "INVARIANT"
    "PROPERTIES" => "PROPERTY"
    "CONSTRAINTS" => "CONSTRAINT"
    "ACTION_CONSTRAINTS" => "ACTION_CONSTRAINT"
    _ => name
  }
}

///|
fn lint_entry_parts(
  expr : Expr,
  defs : Map[String, OpDef],
  depth : Int32,
  parts : Array[Expr],
) -> Unit {
  match expr {
    Bin(And, a, b) => {
      lint_entry_parts(a, defs, depth, parts)
      lint_entry_parts(b, defs, depth, parts)
    }
    ConjList(items) => items.each(e => lint_entry_parts(e, defs, depth, parts))
    Ident(n) if depth < 32 && defs.get(n) is Some(def) && def.params.is_empty() =>
      lint_entry_parts(def.body, defs, depth + 1, parts)
    _ => parts.push(expr)
  }
}

///|
fn lint_temporal(expr : Expr) -> Bool {
  match expr {
    Fairness(_, _, _) | Unary(Always | Eventually, _) | Bin(LeadsTo, _, _) =>
      true
    Exists(_, body) | ForAll(_, body) => lint_temporal(body)
    _ => false
  }
}

///|
priv struct ActionLinter {
  out : Array[LintDiagnostic]
  variables : Array[String]
  vars : Set[String]
  defs : Map[String, OpDef]
  locs : Map[String, Token]
}

///|
fn ActionLinter::check(
  self : ActionLinter,
  expr : Expr,
  name : String,
  site : Token,
  scope : Set[String],
  depth : Int32,
) -> Unit {
  if depth > 32 {
    return
  }
  fn branch(e : Expr) -> Unit {
    self.check(e, name, site, scope, depth + 1)
  }
  if lint_constant_bool(expr) is Some(value) &&
    !(expr is DisjList(_) || expr is Bin(Or, _, _)) {
    lint_note(
      self.out,
      if value {
        "constant-action"
      } else {
        "dead-action"
      },
      "tla",
      site,
      if value {
        "'\{name}' contains an always-TRUE action branch."
      } else {
        "'\{name}' contains an unreachable action branch (always FALSE)."
      },
      if value {
        "Check that the guard and next-state assignments are present."
      } else {
        "Remove the branch or correct the guard."
      },
    )
    if !value {
      return
    }
  }
  match expr {
    DisjList(items) => items.each(branch)
    Bin(Or, a, b) => {
      branch(a)
      branch(b)
    }
    Exists(groups, body) => {
      let mut nested = scope
      for g in groups {
        for pat in g.pats {
          nested = lint_pat_scope(nested, pat)
        }
      }
      self.check(body, name, site, nested, depth + 1)
    }
    IfThenElse(cond, a, b) =>
      match lint_constant_bool(cond) {
        Some(value) => {
          lint_note(
            self.out,
            "unreachable-branch",
            "tla",
            site,
            "'\{name}' has an IF guard that is always \{if value { "TRUE" } else { "FALSE" }}.",
            "Keep the reachable branch or correct the condition.",
          )
          branch(if value { a } else { b })
        }
        None => {
          branch(a)
          branch(b)
        }
      }
    CaseExpr(arms, other) => {
      // TLA+ CASE arms need not be mutually exclusive. OTHER is unreachable
      // when at least one guard is provably true.
      let mut always_matches = false
      for (cond, body) in arms {
        match lint_constant_bool(cond) {
          Some(false) =>
            lint_note(
              self.out,
              "unreachable-branch",
              "tla",
              site,
              "'\{name}' contains a CASE guard that is always FALSE.",
              "Remove the unreachable arm or correct the condition.",
            )
          truth => {
            always_matches = always_matches || truth == Some(true)
            branch(body)
          }
        }
      }
      if other is Some(body) {
        if always_matches {
          lint_note(
            self.out,
            "unreachable-branch",
            "tla",
            site,
            "'\{name}' has an unreachable CASE OTHER arm.",
            "Remove OTHER or correct the always-TRUE guard.",
          )
        } else {
          branch(body)
        }
      }
    }
    Ident(n) if self.defs.get(n) is Some(d) &&
      !scope.contains(n) &&
      d.params.is_empty() =>
      self.check(
        d.body,
        n,
        self.locs.get(n).unwrap_or(site),
        Set([]),
        depth + 1,
      )
    Call(n, _) if self.defs.contains(n) =>
      if lint_action_writes(expr, self.vars, self.defs, scope, 0)
        is Some(writes) {
        self.report_writes(writes, n, self.locs.get(n).unwrap_or(site))
      }
    _ =>
      if lint_action_writes(expr, self.vars, self.defs, scope, 0)
        is Some(writes) {
        self.report_writes(writes, name, site)
      }
  }
}

///|
fn ActionLinter::report_writes(
  self : ActionLinter,
  writes : LintWrites,
  name : String,
  site : Token,
) -> Unit {
  for var_name in self.variables {
    if !writes.assigned.contains(var_name) {
      let prime_read = writes.read_primes.contains(var_name)
      lint_note(
        self.out,
        if prime_read {
          "unassigned-prime"
        } else {
          "missing-unchanged"
        },
        "tla",
        site,
        if prime_read {
          "'\{name}' can read \{var_name}' without assigning it."
        } else {
          "'\{name}' may leave \{var_name}' unconstrained on a branch."
        },
        "Assign \{var_name}' or add UNCHANGED \{var_name} on that branch.",
      )
    }
  }
}

///|
/// Lint TLA+ or a fresh PlusCal translation without exploring any states.
/// Additional source strings resolve EXTENDS and INSTANCE references.
pub fn lint_spec_sources(
  tla_src : String,
  cfg_src~ : String = "",
  extra_module_sources~ : Array[String] = [],
  pluscal~ : Bool = false,
) -> Array[LintDiagnostic] {
  let syntax = []
  let source = if pluscal {
    translate_pluscal(tla_src) catch {
      error => {
        lint_syntax(syntax, "pluscal", error)
        return syntax
      }
    }
  } else {
    tla_src
  }
  let diagnostics = lint_tla_source(
    source, cfg_src, extra_module_sources, pluscal,
  )
  if !pluscal {
    return diagnostics
  }
  let mut begin = 0
  let mut end = 0
  let mut line_count = 0
  for line in source.split("\n") {
    line_count += 1
    if line.trim().has_prefix("\\* BEGIN TRANSLATION") {
      begin = line_count
    }
    if line.trim().has_prefix("\\* END TRANSLATION") {
      end = line_count
    }
  }
  let mut old_count = 0
  for _ in tla_src.split("\n") {
    old_count += 1
  }
  diagnostics.map(d => {
    if d.source != "tla" || begin == 0 || end == 0 {
      d
    } else if begin <= d.line && d.line <= end {
      { ..d, source: "generated-tla", }
    } else if d.line > end {
      { ..d, line: d.line - line_count + old_count, }
    } else {
      d
    }
  })
}

///|
fn lint_tla_source(
  source : String,
  cfg_src : String,
  extra_module_sources : Array[String],
  pluscal : Bool,
) -> Array[LintDiagnostic] {
  let out = []
  let declarations = []
  let raw = parse_located_module(source, declarations~) catch {
    error => {
      lint_syntax(out, "tla", error)
      return out
    }
  }
  let cfg = parse_cfg(cfg_src) catch {
    error => {
      lint_syntax(out, "cfg", error)
      return out
    }
  }
  let cfg_tokens = lex_tla(cfg_src) catch { _ => [] }
  let header = { kind: Eof, line: 1, col: 1, }
  let locs = Map([])
  for (name, token) in declarations {
    if locs.contains(name) {
      lint_note(
        out,
        "duplicate-declaration",
        "tla",
        token,
        "'\{name}' is already declared in this module.",
        "Remove the duplicate or choose a distinct name.",
        severity="error",
      )
    } else {
      locs[name] = token
    }
  }
  let expanded = load_source_modules(source, extra_module_sources) catch {
    error => {
      lint_note(
        out,
        "module-resolution",
        "tla",
        header,
        error_message(error),
        "Provide the required module sources or fix the instance declaration.",
        severity="error",
      )
      return out
    }
  }
  let defs = Map([])
  for d in expanded.defs {
    defs[d.name] = d
  }
  for (from, to) in cfg.overrides {
    if defs.get(to) is Some(d) {
      defs[from] = d
    }
  }
  let roots : Set[String] = Set([])
  let mut section = ""
  for token in cfg_tokens {
    guard token.kind is Ident(name) else { continue }
    if is_cfg_section_kw(name) {
      section = lint_cfg_section(name)
      continue
    }
    match section {
      "SPECIFICATION"
      | "INIT"
      | "NEXT"
      | "INVARIANT"
      | "PROPERTY"
      | "CONSTRAINT"
      | "ACTION_CONSTRAINT"
      | "VIEW"
      | "ALIAS"
      | "SYMMETRY"
      | "POSTCONDITION" => {
        roots.insert(name)
        if !defs.contains(name) {
          lint_note(
            out,
            "undefined-config-operator",
            "cfg",
            token,
            "\{section} refers to undefined operator '\{name}'.",
            "Define the operator or update the configuration reference.",
            severity="error",
          )
        }
      }
      _ => ()
    }
  }
  for (_, target) in cfg.overrides {
    roots.insert(target)
  }
  let references : Set[String] = Set([])
  let pending = []
  fn record_reference(name : String, _ : Bool) -> Unit {
    references.insert(name)
  }
  for d in expanded.defs {
    if !d.is_local {
      roots.insert(d.name)
    }
    lint_refs(d.body, Set(d.params), record_reference)
  }
  for expr in expanded.assumes {
    lint_refs(expr, Set([]), (n, _) => {
      references.insert(n)
      roots.insert(n)
    })
  }
  for inst in raw.instances {
    for (_, expr) in inst.subst {
      lint_refs(expr, Set(inst.params), (n, _) => {
        references.insert(n)
        roots.insert(n)
      })
    }
  }
  for root in roots {
    pending.push(root)
  }
  let reachable : Set[String] = Set([])
  while !pending.is_empty() {
    let name = pending.unsafe_pop()
    if !reachable.contains(name) && defs.get(name) is Some(d) {
      reachable.insert(name)
      lint_refs(d.body, Set(d.params), (n, _) => pending.push(n))
    }
  }
  for
    (kind, names) in [("variable", raw.variables), ("constant", raw.constants)] {
    for name in names {
      if !references.contains(name) && locs.get(name) is Some(site) {
        lint_note(
          out,
          "unused-\{kind}",
          "tla",
          site,
          "Unused \{kind} '\{name}'.",
          "Use it in a predicate or remove its declaration.",
        )
      }
    }
  }
  for d in raw.defs {
    if d.is_local &&
      !reachable.contains(d.name) &&
      locs.get(d.name) is Some(site) {
      lint_note(
        out,
        "unused-local",
        "tla",
        site,
        "LOCAL operator '\{d.name}' is unused.",
        "Use it from a reachable definition or remove it.",
      )
    }
  }

  let linter : ActionLinter = {
    out,
    variables: expanded.variables,
    vars: Set(expanded.variables),
    defs,
    locs,
  }
  let specification = if pluscal && cfg.init is None && cfg.next is None {
    Some(cfg.specification.unwrap_or("Spec"))
  } else {
    cfg.specification
  }
  if specification is Some(n) {
    if defs.get(n) is Some(d) {
      let site = locs.get(n).unwrap_or(header)
      let parts = []
      lint_entry_parts(d.body, defs, 0, parts)
      let mut init = false
      let mut next = false
      for e in parts {
        match e {
          Unary(Always, StutterAction(action, _)) => {
            next = true
            match action {
              Ident(name) | Call(name, _) if !defs.contains(name) &&
                !expanded.variables.contains(name) &&
                !expanded.constants.contains(name) =>
                lint_note(
                  out,
                  "missing-next",
                  "tla",
                  site,
                  "'\{n}' refers to undefined next-state operator '\{name}'.",
                  "Define the transition operator or update the stuttering action.",
                  severity="error",
                )
              _ => linter.check(action, n, site, Set([]), 0)
            }
          }
          Ident("Init") if !defs.contains("Init") &&
            !expanded.variables.contains("Init") &&
            !expanded.constants.contains("Init") => ()
          _ if !lint_temporal(e) => init = true
          _ => ()
        }
      }
      if !init {
        lint_note(
          out,
          "missing-init",
          "tla",
          site,
          "'\{n}' has no initial predicate.",
          "Include an initial-state predicate as a conjunct of the specification.",
          severity="error",
        )
      }
      if !next {
        lint_note(
          out,
          "missing-next",
          "tla",
          site,
          "'\{n}' has no [][Next]_vars conjunct.",
          "Include the stuttering closure of the next-state action.",
          severity="error",
        )
      }
    }
  } else {
    for
      (kind, name) in [
        ("init", cfg.init.unwrap_or("Init")),
        ("next", cfg.next.unwrap_or("Next")),
      ] {
      match defs.get(name) {
        Some(d) if kind == "next" =>
          linter.check(
            d.body,
            name,
            locs.get(name).unwrap_or(header),
            Set([]),
            0,
          )
        Some(d) =>
          if lint_constant_bool(d.body) is Some(value) {
            lint_note(
              out,
              "constant-init",
              "tla",
              locs.get(name).unwrap_or(header),
              "'\{name}' is always \{if value { "TRUE" } else { "FALSE" }}.",
              "Constrain the initial values of the state variables.",
            )
          }
        None if (kind == "init" && cfg.init is None) ||
          (kind == "next" && cfg.next is None) =>
          lint_note(
            out,
            "missing-\{kind}",
            "tla",
            header,
            "No '\{name}' operator is configured.",
            "Define '\{name}' or choose an operator in the .cfg.",
            severity="error",
          )
        _ => ()
      }
    }
  }
  let seen : Set[(String, String, Int32, Int32, String)] = Set([])
  out.filter(d => {
    let key = (d.code, d.source, d.line, d.column, d.message)
    if seen.contains(key) {
      false
    } else {
      seen.insert(key)
      true
    }
  })
}
