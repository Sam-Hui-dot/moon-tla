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
    BoolLit(_) | IntLit(_) | StrLit(_) | BuiltinSet(_) | At | NextVarSlot(_) =>
      expr
    VarSlot(idx) => NextVarSlot(idx)
    Ident(name) => if bound.contains(name) { expr } else { Unary(Prime, expr) }
    Call(name, args) => Call(name, args.map(a => prime_expr(a, bound)))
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
/// Capture-avoiding substitution of `WITH` mappings and internal module operator renaming.
fn subst_instance_expr(
  expr : Expr,
  subst_map : Map[String, Expr],
  op_rename : Map[String, String],
  inst_param_exprs : Array[Expr],
  bound : Set[String],
) -> Expr {
  match expr {
    BoolLit(_)
    | IntLit(_)
    | StrLit(_)
    | BuiltinSet(_)
    | At
    | VarSlot(_)
    | NextVarSlot(_) => expr
    Ident(name) => {
      if bound.contains(name) {
        return expr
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
    Call(name, args) => {
      let nargs = args.map(a => {
        subst_instance_expr(a, subst_map, op_rename, inst_param_exprs, bound)
      })
      if bound.contains(name) {
        return Call(name, nargs)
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
      if bound.contains(name) {
        return expr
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
        inner, subst_map, op_rename, inst_param_exprs, bound,
      )
      // If substituted target is a complex expression (not Ident/TupleLit of Idents), rewrite as `ni' = ni`
      match ni {
        Ident(_) => Unary(Unchanged, ni)
        _ => Bin(Eq, prime_expr(ni, Set([])), ni)
      }
    }
    Unary(op, e) =>
      Unary(
        op,
        subst_instance_expr(e, subst_map, op_rename, inst_param_exprs, bound),
      )
    Bin(op, a, b) =>
      Bin(
        op,
        subst_instance_expr(a, subst_map, op_rename, inst_param_exprs, bound),
        subst_instance_expr(b, subst_map, op_rename, inst_param_exprs, bound),
      )
    ConjList(xs) =>
      ConjList(
        xs.map(x => {
          subst_instance_expr(x, subst_map, op_rename, inst_param_exprs, bound)
        }),
      )
    DisjList(xs) =>
      DisjList(
        xs.map(x => {
          subst_instance_expr(x, subst_map, op_rename, inst_param_exprs, bound)
        }),
      )
    IfThenElse(c, t, e) =>
      IfThenElse(
        subst_instance_expr(c, subst_map, op_rename, inst_param_exprs, bound),
        subst_instance_expr(t, subst_map, op_rename, inst_param_exprs, bound),
        subst_instance_expr(e, subst_map, op_rename, inst_param_exprs, bound),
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
            ),
            subst_instance_expr(
              p.1,
              subst_map,
              op_rename,
              inst_param_exprs,
              bound,
            ),
          )
        }),
        match oth {
          Some(o) =>
            Some(
              subst_instance_expr(
                o, subst_map, op_rename, inst_param_exprs, bound,
              ),
            )
          None => None
        },
      )
    LetIn(defs, body) => {
      let names : Array[String] = defs.map(d => d.name)
      let nb = extend_bound(bound, names)
      LetIn(
        defs.map(d => {
          let db = extend_bound(nb, d.params)
          {
            ..d,
            body: subst_instance_expr(
              d.body,
              subst_map,
              op_rename,
              inst_param_exprs,
              db,
            ),
          }
        }),
        subst_instance_expr(body, subst_map, op_rename, inst_param_exprs, nb),
      )
    }
    ForAll(gs, body) => {
      let nb : Set[String] = Set([])
      for k in bound {
        nb.insert(k)
      }
      let ngs : Array[BoundGroup] = []
      for g in gs {
        ngs.push({
          pats: g.pats,
          domain: subst_instance_expr(
            g.domain,
            subst_map,
            op_rename,
            inst_param_exprs,
            nb,
          ),
        })
        for pat in g.pats {
          bound_pat_names(pat, nb)
        }
      }
      ForAll(
        ngs,
        subst_instance_expr(body, subst_map, op_rename, inst_param_exprs, nb),
      )
    }
    Exists(gs, body) => {
      let nb : Set[String] = Set([])
      for k in bound {
        nb.insert(k)
      }
      let ngs : Array[BoundGroup] = []
      for g in gs {
        ngs.push({
          pats: g.pats,
          domain: subst_instance_expr(
            g.domain,
            subst_map,
            op_rename,
            inst_param_exprs,
            nb,
          ),
        })
        for pat in g.pats {
          bound_pat_names(pat, nb)
        }
      }
      Exists(
        ngs,
        subst_instance_expr(body, subst_map, op_rename, inst_param_exprs, nb),
      )
    }
    Choose(pat, dom, body) => {
      let nd = subst_instance_expr(
        dom, subst_map, op_rename, inst_param_exprs, bound,
      )
      let nb : Set[String] = Set([])
      for k in bound {
        nb.insert(k)
      }
      bound_pat_names(pat, nb)
      Choose(
        pat,
        nd,
        subst_instance_expr(body, subst_map, op_rename, inst_param_exprs, nb),
      )
    }
    SetEnum(xs) =>
      SetEnum(
        xs.map(x => {
          subst_instance_expr(x, subst_map, op_rename, inst_param_exprs, bound)
        }),
      )
    SetFilter(pat, dom, body) => {
      let nd = subst_instance_expr(
        dom, subst_map, op_rename, inst_param_exprs, bound,
      )
      let nb : Set[String] = Set([])
      for k in bound {
        nb.insert(k)
      }
      bound_pat_names(pat, nb)
      SetFilter(
        pat,
        nd,
        subst_instance_expr(body, subst_map, op_rename, inst_param_exprs, nb),
      )
    }
    SetMap(body, gs) => {
      let nb : Set[String] = Set([])
      for k in bound {
        nb.insert(k)
      }
      let ngs : Array[BoundGroup] = []
      for g in gs {
        ngs.push({
          pats: g.pats,
          domain: subst_instance_expr(
            g.domain,
            subst_map,
            op_rename,
            inst_param_exprs,
            nb,
          ),
        })
        for pat in g.pats {
          bound_pat_names(pat, nb)
        }
      }
      SetMap(
        subst_instance_expr(body, subst_map, op_rename, inst_param_exprs, nb),
        ngs,
      )
    }
    TupleLit(xs) =>
      TupleLit(
        xs.map(x => {
          subst_instance_expr(x, subst_map, op_rename, inst_param_exprs, bound)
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
            ),
          )
        }),
      )
    FuncDef(gs, body) => {
      let nb : Set[String] = Set([])
      for k in bound {
        nb.insert(k)
      }
      let ngs : Array[BoundGroup] = []
      for g in gs {
        ngs.push({
          pats: g.pats,
          domain: subst_instance_expr(
            g.domain,
            subst_map,
            op_rename,
            inst_param_exprs,
            nb,
          ),
        })
        for pat in g.pats {
          bound_pat_names(pat, nb)
        }
      }
      FuncDef(
        ngs,
        subst_instance_expr(body, subst_map, op_rename, inst_param_exprs, nb),
      )
    }
    FuncSet(d, c) =>
      FuncSet(
        subst_instance_expr(d, subst_map, op_rename, inst_param_exprs, bound),
        subst_instance_expr(c, subst_map, op_rename, inst_param_exprs, bound),
      )
    FuncApply(f, args) =>
      FuncApply(
        subst_instance_expr(f, subst_map, op_rename, inst_param_exprs, bound),
        args.map(a => {
          subst_instance_expr(a, subst_map, op_rename, inst_param_exprs, bound)
        }),
      )
    RecordField(r, fld) =>
      RecordField(
        subst_instance_expr(r, subst_map, op_rename, inst_param_exprs, bound),
        fld,
      )
    Except(base, clauses) =>
      Except(
        subst_instance_expr(base, subst_map, op_rename, inst_param_exprs, bound),
        clauses.map(cl => {
          path: cl.path.map(st => {
            match st {
              Index(xs) =>
                Index(
                  xs.map(x => {
                    subst_instance_expr(
                      x, subst_map, op_rename, inst_param_exprs, bound,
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
          ),
        }),
      )
    StutterAction(a, v) =>
      StutterAction(
        subst_instance_expr(a, subst_map, op_rename, inst_param_exprs, bound),
        subst_instance_expr(v, subst_map, op_rename, inst_param_exprs, bound),
      )
    Fairness(k, v, a) =>
      Fairness(
        k,
        subst_instance_expr(v, subst_map, op_rename, inst_param_exprs, bound),
        subst_instance_expr(a, subst_map, op_rename, inst_param_exprs, bound),
      )
  }
}

///|
/// Expand all `INSTANCE ModName [WITH ...]` declarations in `main_mod` using `library_mods`.
pub fn expand_instances(
  main_mod : TlaModule,
  library_mods : Map[String, TlaModule],
) -> TlaModule raise TlaError {
  if main_mod.instances.is_empty() {
    return main_mod
  }
  let expanded_defs : Array[OpDef] = []
  let mut inst_counter = 0

  for inst in main_mod.instances {
    inst_counter += 1
    let target_raw = match library_mods.get(inst.module_name) {
      Some(m) => m
      None =>
        raise CheckError(
          "INSTANCE module '\{inst.module_name}' not found (provide it in the same file or alongside the main .tla file)",
        )
    }
    let target = if target_raw.instances.is_empty() {
      target_raw
    } else {
      expand_instances(target_raw, library_mods)
    }

    let subst_map : Map[String, Expr] = Map([])
    for pair in inst.subst {
      subst_map[pair.0] = pair.1
    }

    let op_rename : Map[String, String] = Map([])
    match inst.alias_name {
      Some(al) =>
        for d in target.defs {
          op_rename[d.name] = "\{al}!\{d.name}"
        }
      None =>
        for d in target.defs {
          if d.is_local {
            op_rename[d.name] = "__inst\{inst_counter}!\{d.name}"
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
      for p in d.params {
        combined_params.push(p)
      }
      let bound : Set[String] = Set([])
      for p in combined_params {
        bound.insert(p)
      }
      let new_body = subst_instance_expr(
        d.body,
        subst_map,
        op_rename,
        inst_param_exprs,
        bound,
      )
      expanded_defs.push({
        name: exported_name,
        params: combined_params,
        body: new_body,
        is_local: inst.is_local || d.is_local,
      })
    }
  }

  for d in main_mod.defs {
    expanded_defs.push(d)
  }
  { ..main_mod, instances: [], defs: expanded_defs, }
}
