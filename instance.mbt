///|
/// Module 1 (v0.4.0): Multi-module parsing and `INSTANCE ModName [WITH ...]` expansion
/// supporting named (`TC == INSTANCE TCommit WITH ...`), unnamed (`INSTANCE M`),
/// parameterized (`A(p) == INSTANCE M WITH ...`), and refinement mapping (`Prime` distribution).

///|
/// Split a TLA+ source string that may contain multiple `---- MODULE M ---- ... ====`
/// blocks into individual module slices (preserving order; the first module is the main module
/// unless the caller selects by name).
pub fn parse_modules(src : String) -> Array[TlaModule] raise TlaError {
  let lines : Array[String] = []
  let cur = StringBuilder()
  for ch in src {
    if ch == '\n' {
      lines.push(cur.to_string())
      cur.reset()
    } else if ch != '\r' {
      cur.write_char(ch)
    }
  }
  lines.push(cur.to_string())

  let slices : Array[String] = []
  let mut in_mod = false
  let buf = StringBuilder()
  for line in lines {
    let trimmed = line.trim()
    if !in_mod {
      if trimmed.contains("----") && trimmed.contains("MODULE") {
        in_mod = true
        buf.reset()
        buf.write_string(line)
        buf.write_char('\n')
      }
    } else {
      buf.write_string(line)
      buf.write_char('\n')
      if trimmed.has_prefix("====") {
        slices.push(buf.to_string())
        buf.reset()
        in_mod = false
      }
    }
  }
  if in_mod {
    slices.push(buf.to_string())
  }
  if slices.is_empty() {
    return [parse_module(src)]
  }
  let mods : Array[TlaModule] = []
  for s in slices {
    mods.push(parse_module(s))
  }
  mods
}

///|
fn bound_pat_names(pat : BoundPat, out : Set[String]) -> Unit {
  match pat {
    Single(n) => out.insert(n)
    TuplePat(ns) =>
      for n in ns {
        out.insert(n)
      }
  }
}

///|
fn extend_bound(base : Set[String], extra : Array[String]) -> Set[String] {
  let next : Set[String] = Set([])
  for k in base {
    next.insert(k)
  }
  for k in extra {
    next.insert(k)
  }
  next
}

///|
/// Distribute TLA+ prime (`'`) over an arbitrary expression (used when `WITH v <- e` substitutes `v'`).
fn prime_expr(expr : Expr, bound : Set[String]) -> Expr {
  match expr {
    ProfileBranch(id, e) => ProfileBranch(id, prime_expr(e, bound))
    BoolLit(_) | IntLit(_) | StrLit(_) | BuiltinSet(_) | At | NextVarSlot(_) =>
      expr
    VarSlot(idx) => NextVarSlot(idx)
    Ident(name) => if bound.contains(name) { expr } else { Unary(Prime, expr) }
    Call(name, args) => Call(name, args.map(a => prime_expr(a, bound)))
    Lambda(params, body) =>
      Lambda(params, prime_expr(body, extend_bound(bound, params)))
    Unary(Prime, _) => expr
    Unary(op, e) => Unary(op, prime_expr(e, bound))
    Bin(op, a, b) => Bin(op, prime_expr(a, bound), prime_expr(b, bound))
    ConjList(xs) => ConjList(xs.map(x => prime_expr(x, bound)))
    DisjList(xs) => DisjList(xs.map(x => prime_expr(x, bound)))
    IfThenElse(c, t, e) =>
      IfThenElse(
        prime_expr(c, bound),
        prime_expr(t, bound),
        prime_expr(e, bound),
      )
    CaseExpr(arms, oth) =>
      CaseExpr(
        arms.map(p => (prime_expr(p.0, bound), prime_expr(p.1, bound))),
        match oth {
          Some(o) => Some(prime_expr(o, bound))
          None => None
        },
      )
    LetIn(defs, body) => {
      let names : Array[String] = defs.map(d => d.name)
      let nb = extend_bound(bound, names)
      LetIn(
        defs.map(d => {
          let db = extend_bound(nb, d.params)
          { ..d, body: prime_expr(d.body, db), }
        }),
        prime_expr(body, nb),
      )
    }
    ForAll(gs, body) => {
      let nb : Set[String] = Set([])
      for k in bound {
        nb.insert(k)
      }
      let ngs : Array[BoundGroup] = []
      for g in gs {
        ngs.push({ pats: g.pats, domain: prime_expr(g.domain, nb), })
        for pat in g.pats {
          bound_pat_names(pat, nb)
        }
      }
      ForAll(ngs, prime_expr(body, nb))
    }
    Exists(gs, body) => {
      let nb : Set[String] = Set([])
      for k in bound {
        nb.insert(k)
      }
      let ngs : Array[BoundGroup] = []
      for g in gs {
        ngs.push({ pats: g.pats, domain: prime_expr(g.domain, nb), })
        for pat in g.pats {
          bound_pat_names(pat, nb)
        }
      }
      Exists(ngs, prime_expr(body, nb))
    }
    Choose(pat, dom, body) => {
      let nd = prime_expr(dom, bound)
      let nb : Set[String] = Set([])
      for k in bound {
        nb.insert(k)
      }
      bound_pat_names(pat, nb)
      Choose(pat, nd, prime_expr(body, nb))
    }
    SetEnum(xs) => SetEnum(xs.map(x => prime_expr(x, bound)))
    SetFilter(pat, dom, body) => {
      let nd = prime_expr(dom, bound)
      let nb : Set[String] = Set([])
      for k in bound {
        nb.insert(k)
      }
      bound_pat_names(pat, nb)
      SetFilter(pat, nd, prime_expr(body, nb))
    }
    SetMap(body, gs) => {
      let nb : Set[String] = Set([])
      for k in bound {
        nb.insert(k)
      }
      let ngs : Array[BoundGroup] = []
      for g in gs {
        ngs.push({ pats: g.pats, domain: prime_expr(g.domain, nb), })
        for pat in g.pats {
          bound_pat_names(pat, nb)
        }
      }
      SetMap(prime_expr(body, nb), ngs)
    }
    TupleLit(xs) => TupleLit(xs.map(x => prime_expr(x, bound)))
    RecordLit(fs) => RecordLit(fs.map(p => (p.0, prime_expr(p.1, bound))))
    RecordSet(fs) => RecordSet(fs.map(p => (p.0, prime_expr(p.1, bound))))
    FuncDef(gs, body) => {
      let nb : Set[String] = Set([])
      for k in bound {
        nb.insert(k)
      }
      let ngs : Array[BoundGroup] = []
      for g in gs {
        ngs.push({ pats: g.pats, domain: prime_expr(g.domain, nb), })
        for pat in g.pats {
          bound_pat_names(pat, nb)
        }
      }
      FuncDef(ngs, prime_expr(body, nb))
    }
    FuncSet(d, c) => FuncSet(prime_expr(d, bound), prime_expr(c, bound))
    FuncApply(f, args) =>
      FuncApply(prime_expr(f, bound), args.map(a => prime_expr(a, bound)))
    RecordField(r, fld) => RecordField(prime_expr(r, bound), fld)
    Except(base, clauses) =>
      Except(
        prime_expr(base, bound),
        clauses.map(cl => {
          path: cl.path.map(st => {
            match st {
              Index(xs) => Index(xs.map(x => prime_expr(x, bound)))
              Field(f) => Field(f)
            }
          }),
          value: prime_expr(cl.value, bound),
        }),
      )
    StutterAction(a, v) =>
      StutterAction(prime_expr(a, bound), prime_expr(v, bound))
    Fairness(k, v, a) => Fairness(k, prime_expr(v, bound), prime_expr(a, bound))
  }
}

///|
priv struct InstanceNames {
  mut next : Int32
}

///|
fn InstanceNames::bind(
  self : InstanceNames,
  scope : Map[String, String],
  original : String,
) -> String {
  self.next += 1
  // '$' is outside the lexer identifier alphabet.
  let renamed = "$instance\{self.next}$\{original}"
  scope[original] = renamed
  renamed
}

///|
fn InstanceNames::bind_pattern(
  self : InstanceNames,
  scope : Map[String, String],
  pattern : BoundPat,
) -> BoundPat {
  match pattern {
    Single(name) => Single(self.bind(scope, name))
    TuplePat(names) => TuplePat(names.map(name => self.bind(scope, name)))
  }
}

///|
/// Capture-avoiding substitution of `WITH` mappings and internal module operator renaming.
fn subst_instance_expr(
  expr : Expr,
  subst_map : Map[String, Expr],
  op_rename : Map[String, String],
  inst_param_exprs : Array[Expr],
  bound : Map[String, String],
  fresh : InstanceNames,
) -> Expr {
  fn rename_groups(
    groups : Array[BoundGroup],
  ) -> (Array[BoundGroup], Map[String, String]) {
    let nested = bound.copy()
    let renamed : Array[BoundGroup] = []
    for g in groups {
      let domain = subst_instance_expr(
        g.domain,
        subst_map,
        op_rename,
        inst_param_exprs,
        nested,
        fresh,
      )
      let pats = g.pats.map(pat => fresh.bind_pattern(nested, pat))
      renamed.push({ pats, domain, })
    }
    (renamed, nested)
  }
  match expr {
    ProfileBranch(id, e) =>
      ProfileBranch(
        id,
        subst_instance_expr(
          e, subst_map, op_rename, inst_param_exprs, bound, fresh,
        ),
      )
    BoolLit(_)
    | IntLit(_)
    | StrLit(_)
    | BuiltinSet(_)
    | At
    | VarSlot(_)
    | NextVarSlot(_) => expr
    Ident(name) => {
      if bound.get(name) is Some(renamed) {
        return Ident(renamed)
      }
      match subst_map.get(name) {
        Some(rep) => rep
        None =>
          match op_rename.get(name) {
            Some(qname) =>
              if inst_param_exprs.is_empty() {
                Ident(qname)
              } else {
                Call(qname, inst_param_exprs.copy())
              }
            None => expr
          }
      }
    }
    Lambda(params, body) => {
      let scope = bound.copy()
      let names = params.map(name => fresh.bind(scope, name))
      Lambda(
        names,
        subst_instance_expr(
          body, subst_map, op_rename, inst_param_exprs, scope, fresh,
        ),
      )
    }
    Call(name, args) => {
      let nargs = args.map(a => {
        subst_instance_expr(
          a, subst_map, op_rename, inst_param_exprs, bound, fresh,
        )
      })
      if bound.get(name) is Some(renamed) {
        return Call(renamed, nargs)
      }
      if subst_map.get(name) is Some(replacement) {
        return match replacement {
          Ident(to) => Call(to, nargs)
          _ => FuncApply(replacement, nargs)
        }
      }
      match op_rename.get(name) {
        Some(qname) => {
          let combined = inst_param_exprs.copy()
          for a in nargs {
            combined.push(a)
          }
          Call(qname, combined)
        }
        None => Call(name, nargs)
      }
    }
    Unary(Prime, Ident(name)) => {
      if bound.get(name) is Some(renamed) {
        return Unary(Prime, Ident(renamed))
      }
      match subst_map.get(name) {
        Some(rep) => prime_expr(rep, Set([]))
        None =>
          match op_rename.get(name) {
            Some(qname) =>
              if inst_param_exprs.is_empty() {
                Unary(Prime, Ident(qname))
              } else {
                Unary(Prime, Call(qname, inst_param_exprs.copy()))
              }
            None => expr
          }
      }
    }
    Unary(Unchanged, inner) => {
      let ni = subst_instance_expr(
        inner, subst_map, op_rename, inst_param_exprs, bound, fresh,
      )
      // A tuple is unchanged exactly when each component is unchanged.
      // Preserve individual assignments for variables in the tuple.
      fn unchanged(e : Expr) -> Expr {
        match e {
          Ident(_) => Unary(Unchanged, e)
          TupleLit(items) => ConjList(items.map(unchanged))
          _ => Bin(Eq, prime_expr(e, Set([])), e)
        }
      }
      unchanged(ni)
    }
    Unary(op, e) =>
      Unary(
        op,
        subst_instance_expr(
          e, subst_map, op_rename, inst_param_exprs, bound, fresh,
        ),
      )
    Bin(op, a, b) =>
      Bin(
        op,
        subst_instance_expr(
          a, subst_map, op_rename, inst_param_exprs, bound, fresh,
        ),
        subst_instance_expr(
          b, subst_map, op_rename, inst_param_exprs, bound, fresh,
        ),
      )
    ConjList(xs) =>
      ConjList(
        xs.map(x => {
          subst_instance_expr(
            x, subst_map, op_rename, inst_param_exprs, bound, fresh,
          )
        }),
      )
    DisjList(xs) =>
      DisjList(
        xs.map(x => {
          subst_instance_expr(
            x, subst_map, op_rename, inst_param_exprs, bound, fresh,
          )
        }),
      )
    IfThenElse(c, t, e) =>
      IfThenElse(
        subst_instance_expr(
          c, subst_map, op_rename, inst_param_exprs, bound, fresh,
        ),
        subst_instance_expr(
          t, subst_map, op_rename, inst_param_exprs, bound, fresh,
        ),
        subst_instance_expr(
          e, subst_map, op_rename, inst_param_exprs, bound, fresh,
        ),
      )
    CaseExpr(arms, oth) =>
      CaseExpr(
        arms.map(p => {
          (
            subst_instance_expr(
              p.0,
              subst_map,
              op_rename,
              inst_param_exprs,
              bound,
              fresh,
            ),
            subst_instance_expr(
              p.1,
              subst_map,
              op_rename,
              inst_param_exprs,
              bound,
              fresh,
            ),
          )
        }),
        match oth {
          Some(o) =>
            Some(
              subst_instance_expr(
                o, subst_map, op_rename, inst_param_exprs, bound, fresh,
              ),
            )
          None => None
        },
      )
    LetIn(defs, body) => {
      let nested = bound.copy()
      let names = defs.map(d => fresh.bind(nested, d.name))
      let rewritten : Array[OpDef] = []
      for i, d in defs {
        let scope = nested.copy()
        let params = d.params.map(name => fresh.bind(scope, name))
        let body = subst_instance_expr(
          d.body,
          subst_map,
          op_rename,
          inst_param_exprs,
          scope,
          fresh,
        )
        let operator_params = d.operator_params.map(pair => {
          (scope[pair.0], pair.1)
        })
        rewritten.push({ ..d, name: names[i], params, operator_params, body, })
      }
      LetIn(
        rewritten,
        subst_instance_expr(
          body, subst_map, op_rename, inst_param_exprs, nested, fresh,
        ),
      )
    }
    ForAll(gs, body) => {
      let (groups, scope) = rename_groups(gs)
      ForAll(
        groups,
        subst_instance_expr(
          body, subst_map, op_rename, inst_param_exprs, scope, fresh,
        ),
      )
    }
    Exists(gs, body) => {
      let (groups, scope) = rename_groups(gs)
      Exists(
        groups,
        subst_instance_expr(
          body, subst_map, op_rename, inst_param_exprs, scope, fresh,
        ),
      )
    }
    Choose(pat, dom, body) => {
      let domain = subst_instance_expr(
        dom, subst_map, op_rename, inst_param_exprs, bound, fresh,
      )
      let scope = bound.copy()
      let pat = fresh.bind_pattern(scope, pat)
      Choose(
        pat,
        domain,
        subst_instance_expr(
          body, subst_map, op_rename, inst_param_exprs, scope, fresh,
        ),
      )
    }
    SetEnum(xs) =>
      SetEnum(
        xs.map(x => {
          subst_instance_expr(
            x, subst_map, op_rename, inst_param_exprs, bound, fresh,
          )
        }),
      )
    SetFilter(pat, dom, body) => {
      let domain = subst_instance_expr(
        dom, subst_map, op_rename, inst_param_exprs, bound, fresh,
      )
      let scope = bound.copy()
      let pat = fresh.bind_pattern(scope, pat)
      SetFilter(
        pat,
        domain,
        subst_instance_expr(
          body, subst_map, op_rename, inst_param_exprs, scope, fresh,
        ),
      )
    }
    SetMap(body, gs) => {
      let (groups, scope) = rename_groups(gs)
      SetMap(
        subst_instance_expr(
          body, subst_map, op_rename, inst_param_exprs, scope, fresh,
        ),
        groups,
      )
    }
    TupleLit(xs) =>
      TupleLit(
        xs.map(x => {
          subst_instance_expr(
            x, subst_map, op_rename, inst_param_exprs, bound, fresh,
          )
        }),
      )
    RecordLit(fs) =>
      RecordLit(
        fs.map(p => {
          (
            p.0,
            subst_instance_expr(
              p.1,
              subst_map,
              op_rename,
              inst_param_exprs,
              bound,
              fresh,
            ),
          )
        }),
      )
    RecordSet(fs) =>
      RecordSet(
        fs.map(p => {
          (
            p.0,
            subst_instance_expr(
              p.1,
              subst_map,
              op_rename,
              inst_param_exprs,
              bound,
              fresh,
            ),
          )
        }),
      )
    FuncDef(gs, body) => {
      let (groups, scope) = rename_groups(gs)
      FuncDef(
        groups,
        subst_instance_expr(
          body, subst_map, op_rename, inst_param_exprs, scope, fresh,
        ),
      )
    }
    FuncSet(d, c) =>
      FuncSet(
        subst_instance_expr(
          d, subst_map, op_rename, inst_param_exprs, bound, fresh,
        ),
        subst_instance_expr(
          c, subst_map, op_rename, inst_param_exprs, bound, fresh,
        ),
      )
    FuncApply(f, args) =>
      FuncApply(
        subst_instance_expr(
          f, subst_map, op_rename, inst_param_exprs, bound, fresh,
        ),
        args.map(a => {
          subst_instance_expr(
            a, subst_map, op_rename, inst_param_exprs, bound, fresh,
          )
        }),
      )
    RecordField(r, fld) =>
      RecordField(
        subst_instance_expr(
          r, subst_map, op_rename, inst_param_exprs, bound, fresh,
        ),
        fld,
      )
    Except(base, clauses) =>
      Except(
        subst_instance_expr(
          base, subst_map, op_rename, inst_param_exprs, bound, fresh,
        ),
        clauses.map(cl => {
          path: cl.path.map(st => {
            match st {
              Index(xs) =>
                Index(
                  xs.map(x => {
                    subst_instance_expr(
                      x, subst_map, op_rename, inst_param_exprs, bound, fresh,
                    )
                  }),
                )
              Field(f) => Field(f)
            }
          }),
          value: subst_instance_expr(
            cl.value,
            subst_map,
            op_rename,
            inst_param_exprs,
            bound,
            fresh,
          ),
        }),
      )
    StutterAction(a, v) =>
      StutterAction(
        subst_instance_expr(
          a, subst_map, op_rename, inst_param_exprs, bound, fresh,
        ),
        subst_instance_expr(
          v, subst_map, op_rename, inst_param_exprs, bound, fresh,
        ),
      )
    Fairness(k, v, a) =>
      Fairness(
        k,
        subst_instance_expr(
          v, subst_map, op_rename, inst_param_exprs, bound, fresh,
        ),
        subst_instance_expr(
          a, subst_map, op_rename, inst_param_exprs, bound, fresh,
        ),
      )
  }
}

///|
pub fn is_standard_module(name : String) -> Bool {
  match name {
    "Naturals"
    | "Integers"
    | "Sequences"
    | "FiniteSets"
    | "TLC"
    | "Bags"
    | "TLAPS"
    | "FiniteSetTheorems" => true
    _ => is_extension_module(name)
  }
}

///|
/// Expand custom EXTENDS and all `INSTANCE ModName [WITH ...]` declarations in `main_mod` using `library_mods`.
pub fn expand_instances(
  main_mod : TlaModule,
  library_mods : Map[String, TlaModule],
) -> TlaModule raise TlaError {
  expand_instances_path(main_mod, library_mods, [], { next: 0, }, Map([]))
}

///|
fn expand_instances_path(
  main_mod : TlaModule,
  library_mods : Map[String, TlaModule],
  path : Array[String],
  fresh : InstanceNames,
  extended : Map[String, TlaModule],
) -> TlaModule raise TlaError {
  path.push(main_mod.name)
  let extends : Array[String] = []
  let constants = main_mod.constants.copy()
  let operator_constants = main_mod.operator_constants.copy()
  let variables = main_mod.variables.copy()
  let assumes : Array[Expr] = []
  let expanded_defs : Array[OpDef] = []
  let inherited_defs : Map[String, OpDef] = Map([])
  for name in main_mod.extends {
    if is_standard_module(name) &&
      (!is_extension_module(name) || !library_mods.contains(name)) {
      if !extends.contains(name) {
        extends.push(name)
      }
      continue
    }
    if path.contains(name) {
      let cycle = path.copy()
      cycle.push(name)
      raise CheckError("cyclic EXTENDS: \{cycle.join(" -> ")}")
    }
    let target = match extended.get(name) {
      Some(m) => m
      None => {
        guard library_mods.get(name) is Some(raw) else {
          raise CheckError(
            "unsupported EXTENDS module '\{name}' in '\{main_mod.name}' (provide it in the same file or alongside the main .tla file)",
          )
        }
        let expanded = expand_instances_path(
          raw, library_mods, path, fresh, extended,
        )
        let rename : Map[String, String] = Map([])
        for d in expanded.defs {
          if d.is_local && !d.name.has_prefix("$extends$") {
            rename[d.name] = "$extends$\{name}$\{d.name}"
          }
        }
        let exported = if rename.is_empty() {
          expanded
        } else {
          let subst : Map[String, Expr] = Map([])
          let rewrite = fn(expr, bound) {
            subst_instance_expr(expr, subst, rename, [], bound, fresh)
          }
          let defs = expanded.defs.map(d => {
            let bound : Map[String, String] = Map([])
            for param in d.params {
              bound[param] = param
            }
            {
              ..d,
              name: rename.get(d.name).unwrap_or(d.name),
              body: rewrite(d.body, bound),
            }
          })
          {
            ..expanded,
            defs,
            assumes: expanded.assumes.map(e => rewrite(e, Map([]))),
          }
        }
        extended[name] = exported
        exported
      }
    }
    for std in target.extends {
      if !extends.contains(std) {
        extends.push(std)
      }
    }
    for c in target.constants {
      if !constants.contains(c) {
        constants.push(c)
      }
    }
    for pair in target.operator_constants {
      if !operator_constants.contains(pair) {
        operator_constants.push(pair)
      }
    }
    for v in target.variables {
      if !variables.contains(v) {
        variables.push(v)
      }
    }
    for e in target.assumes {
      if !assumes.contains(e) {
        assumes.push(e)
      }
    }
    for d in target.defs {
      match inherited_defs.get(d.name) {
        Some(previous) if previous == d => ()
        Some(_) =>
          raise CheckError(
            "conflicting inherited operator '\{d.name}' in '\{main_mod.name}'",
          )
        None => {
          inherited_defs[d.name] = d
          expanded_defs.push(d)
        }
      }
    }
  }

  let mut inst_counter = 0

  for inst in main_mod.instances {
    if is_standard_module(inst.module_name) &&
      (
        !is_extension_module(inst.module_name) ||
        !library_mods.contains(inst.module_name)
      ) &&
      inst.alias_name is None &&
      inst.subst.is_empty() {
      continue
    }
    inst_counter += 1
    if path.contains(inst.module_name) {
      let cycle = path.copy()
      cycle.push(inst.module_name)
      let chain = cycle.join(" -> ")
      raise CheckError("cyclic INSTANCE: \{chain}")
    }
    let target_raw = match library_mods.get(inst.module_name) {
      Some(m) => m
      None =>
        raise CheckError(
          "INSTANCE module '\{inst.module_name}' not found (provide it in the same file or alongside the main .tla file)",
        )
    }
    let target = expand_instances_path(
      target_raw, library_mods, path, fresh, extended,
    )

    let subst_map : Map[String, Expr] = Map([])
    for pair in inst.subst {
      subst_map[pair.0] = pair.1
    }

    let op_rename : Map[String, String] = Map([])
    match inst.alias_name {
      Some(al) =>
        for d in target.defs {
          op_rename[d.name] = if d.is_local {
            "$instance$\{inst_counter}$\{d.name}"
          } else {
            "\{al}!\{d.name}"
          }
        }
      None =>
        for d in target.defs {
          if d.is_local {
            op_rename[d.name] = "$instance$\{inst_counter}$\{d.name}"
          }
        }
    }

    let inst_param_exprs : Array[Expr] = inst.params.map(p => Ident(p))
    for d in target.defs {
      let exported_name = match op_rename.get(d.name) {
        Some(qn) => qn
        None => d.name
      }
      let combined_params = inst.params.copy()
      let bound : Map[String, String] = Map([])
      for p in d.params {
        combined_params.push(fresh.bind(bound, p))
      }
      let new_body = subst_instance_expr(
        d.body,
        subst_map,
        op_rename,
        inst_param_exprs,
        bound,
        fresh,
      )
      // An unnamed instance can expose the same nullary definition already
      // declared in the caller, as in the annotated EWD426 model.
      if inst.alias_name is None &&
        combined_params.is_empty() &&
        main_mod.defs
        .iter()
        .any(own => {
          own.name == exported_name &&
          own.params.is_empty() &&
          own.body == new_body
        }) {
        continue
      }
      expanded_defs.push({
        name: exported_name,
        params: combined_params,
        operator_params: d.operator_params.map(pair => (bound[pair.0], pair.1)),
        body: new_body,
        is_local: inst.is_local || d.is_local,
      })
    }
  }

  for d in main_mod.defs {
    if inherited_defs.contains(d.name) {
      raise CheckError(
        "operator '\{d.name}' already inherited in '\{main_mod.name}'",
      )
    }
    expanded_defs.push(d)
  }
  for e in main_mod.assumes {
    assumes.push(e)
  }
  ignore(path.pop())
  {
    ..main_mod,
    extends,
    constants,
    operator_constants,
    variables,
    assumes,
    instances: [],
    defs: expanded_defs,
  }
}
