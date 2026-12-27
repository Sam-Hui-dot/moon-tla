///|
/// Module 1 (v0.4.0): Multi-module parsing and `INSTANCE ModName [WITH ...]` expansion
/// supporting named (`TC == INSTANCE TCommit WITH ...`), unnamed (`INSTANCE M`),
/// parameterized (`A(p) == INSTANCE M WITH ...`), and refinement mapping (prime applied to whole expressions).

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
  let mut depth = 0
  let buf = StringBuilder()
  for line in lines {
    let trimmed = line.trim()
    if is_module_header_line(trimmed) {
      if depth == 0 {
        buf.reset()
      }
      depth += 1
      buf.write_string(line)
      buf.write_char('\n')
    } else if depth > 0 {
      buf.write_string(line)
      buf.write_char('\n')
      if trimmed.has_prefix("====") {
        depth -= 1
        if depth == 0 {
          slices.push(buf.to_string())
          buf.reset()
        }
      }
    }
  }
  if depth > 0 {
    slices.push(buf.to_string())
  }
  if slices.is_empty() {
    let subs : Array[TlaModule] = []
    let m = parse_located_module(src, submodules_out=subs)
    let out : Array[TlaModule] = [m]
    for s in subs {
      out.push(s)
    }
    return out
  }
  let mods : Array[TlaModule] = []
  for s in slices {
    let subs : Array[TlaModule] = []
    mods.push(parse_located_module(s, submodules_out=subs))
    for sub in subs {
      mods.push(sub)
    }
  }
  mods
}

///|
fn flatten_qualified_call(segments : Array[(String, Array[Expr])]) -> Expr {
  let name_buf = StringBuilder()
  let all_args : Array[Expr] = []
  for i, seg in segments {
    if i > 0 {
      name_buf.write_char('!')
    }
    name_buf.write_string(seg.0)
    for a in seg.1 {
      all_args.push(a)
    }
  }
  let qname = name_buf.to_string()
  if all_args.is_empty() {
    Ident(qname)
  } else {
    Call(qname, all_args)
  }
}

///|
fn collect_expr_module_refs(expr : Expr, out : Array[String]) -> Unit {
  fn visit(e : Expr) -> Unit {
    match e {
      BoolLit(_)
      | IntLit(_)
      | StrLit(_)
      | BuiltinSet(_)
      | Ident(_)
      | VarSlot(_)
      | NextVarSlot(_)
      | At => ()
      ProfileBranch(_, inner)
      | Lambda(_, inner)
      | Unary(_, inner)
      | RecordField(inner, _)
      | TemporalQuant(_, _, inner) => visit(inner)
      Call(_, args) => args.each(visit)
      QualifiedCall(segs) =>
        for seg in segs {
          seg.1.each(visit)
        }
      Bin(_, a, b) | FuncSet(a, b) | StutterAction(a, b) | Fairness(_, a, b) => {
        visit(a)
        visit(b)
      }
      ConjList(xs) | DisjList(xs) | SetEnum(xs) | TupleLit(xs) => xs.each(visit)
      IfThenElse(c, t, f) => {
        visit(c)
        visit(t)
        visit(f)
      }
      CaseExpr(arms, oth) => {
        for arm in arms {
          visit(arm.0)
          visit(arm.1)
        }
        if oth is Some(o) {
          visit(o)
        }
      }
      LetIn(defs, body) => {
        for d in defs {
          visit(d.body)
        }
        visit(body)
      }
      LetInst(insts, defs, body) => {
        for inst in insts {
          if !out.contains(inst.module_name) {
            out.push(inst.module_name)
          }
          for pair in inst.subst {
            visit(pair.1)
          }
        }
        for d in defs {
          visit(d.body)
        }
        visit(body)
      }
      ForAll(gs, body)
      | Exists(gs, body)
      | SetMap(body, gs)
      | FuncDef(gs, body) => {
        for g in gs {
          visit(g.domain)
        }
        visit(body)
      }
      Choose(_, dom, body) | SetFilter(_, dom, body) => {
        visit(dom)
        visit(body)
      }
      RecordLit(fs) | RecordSet(fs) =>
        for f in fs {
          visit(f.1)
        }
      FuncApply(f, args) => {
        visit(f)
        args.each(visit)
      }
      Except(base, clauses) => {
        visit(base)
        for cl in clauses {
          for st in cl.path {
            if st is Index(xs) {
              xs.each(visit)
            }
          }
          visit(cl.value)
        }
      }
    }
  }
  visit(expr)
}

///|
/// Return all module names referenced by `EXTENDS`, top-level `INSTANCE`, and `LET ... == INSTANCE`.
pub fn TlaModule::referenced_modules(self : TlaModule) -> Array[String] {
  let out : Array[String] = []
  for name in self.extends {
    if !out.contains(name) {
      out.push(name)
    }
  }
  for inst in self.instances {
    if !out.contains(inst.module_name) {
      out.push(inst.module_name)
    }
    for pair in inst.subst {
      collect_expr_module_refs(pair.1, out)
    }
  }
  for d in self.defs {
    collect_expr_module_refs(d.body, out)
  }
  for e in self.assumes {
    collect_expr_module_refs(e, out)
  }
  out
}

///|
fn collect_expr_ident_names(expr : Expr, out : Set[String]) -> Unit {
  fn visit(e : Expr) -> Unit {
    match e {
      BoolLit(_)
      | IntLit(_)
      | StrLit(_)
      | BuiltinSet(_)
      | VarSlot(_)
      | NextVarSlot(_)
      | At => ()
      Ident(n) => out.insert(n)
      Call(n, args) => {
        out.insert(n)
        args.each(visit)
      }
      QualifiedCall(segs) => {
        let flat = flatten_qualified_call(segs)
        match flat {
          Ident(n) => out.insert(n)
          Call(n, _) => out.insert(n)
          _ => ()
        }
        for seg in segs {
          seg.1.each(visit)
        }
      }
      ProfileBranch(_, inner)
      | Lambda(_, inner)
      | Unary(_, inner)
      | RecordField(inner, _)
      | TemporalQuant(_, _, inner) => visit(inner)
      Bin(_, a, b) | FuncSet(a, b) | StutterAction(a, b) | Fairness(_, a, b) => {
        visit(a)
        visit(b)
      }
      ConjList(xs) | DisjList(xs) | SetEnum(xs) | TupleLit(xs) => xs.each(visit)
      IfThenElse(c, t, f) => {
        visit(c)
        visit(t)
        visit(f)
      }
      CaseExpr(arms, oth) => {
        for arm in arms {
          visit(arm.0)
          visit(arm.1)
        }
        if oth is Some(o) {
          visit(o)
        }
      }
      LetIn(defs, body) => {
        for d in defs {
          visit(d.body)
        }
        visit(body)
      }
      LetInst(insts, defs, body) => {
        for inst in insts {
          for pair in inst.subst {
            visit(pair.1)
          }
        }
        for d in defs {
          visit(d.body)
        }
        visit(body)
      }
      ForAll(gs, body)
      | Exists(gs, body)
      | SetMap(body, gs)
      | FuncDef(gs, body) => {
        for g in gs {
          visit(g.domain)
        }
        visit(body)
      }
      Choose(_, dom, body) | SetFilter(_, dom, body) => {
        visit(dom)
        visit(body)
      }
      RecordLit(fs) | RecordSet(fs) =>
        for f in fs {
          visit(f.1)
        }
      FuncApply(f, args) => {
        visit(f)
        args.each(visit)
      }
      Except(base, clauses) => {
        visit(base)
        for cl in clauses {
          for st in cl.path {
            if st is Index(xs) {
              xs.each(visit)
            }
          }
          visit(cl.value)
        }
      }
    }
  }
  visit(expr)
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
          Lambda(params, body) => {
            fresh.next += 1
            let name = "$lambda$\{fresh.next}"
            LetIn(
              [{ name, params, body, operator_params: [], is_local: true, }],
              Call(name, nargs),
            )
          }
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
    QualifiedCall(segments) => {
      let nsegs = segments.map(seg => {
        (
          seg.0,
          seg.1.map(a => {
            subst_instance_expr(
              a, subst_map, op_rename, inst_param_exprs, bound, fresh,
            )
          }),
        )
      })
      let flat = flatten_qualified_call(nsegs)
      match flat {
        Ident(name) =>
          if op_rename.get(name) is Some(qname) {
            if inst_param_exprs.is_empty() {
              Ident(qname)
            } else {
              Call(qname, inst_param_exprs.copy())
            }
          } else {
            QualifiedCall(nsegs)
          }
        Call(name, nargs) =>
          if op_rename.get(name) is Some(qname) {
            let combined = inst_param_exprs.copy()
            for a in nargs {
              combined.push(a)
            }
            Call(qname, combined)
          } else {
            QualifiedCall(nsegs)
          }
        _ => QualifiedCall(nsegs)
      }
    }
    // Keep prime outside the substituted expression. A call may read state
    // in its body even when every argument is constant. UNCHANGED likewise
    // compares whole expressions; only the solver decomposes assignments.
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
    LetInst(insts, defs, body) => {
      let nested = bound.copy()
      let names = defs.map(d => fresh.bind(nested, d.name))
      let rewritten_insts = insts.map(inst => {
        let scope = nested.copy()
        let params = inst.params.map(name => fresh.bind(scope, name))
        let subst = inst.subst.map(pair => {
          (
            pair.0,
            subst_instance_expr(
              pair.1,
              subst_map,
              op_rename,
              inst_param_exprs,
              scope,
              fresh,
            ),
          )
        })
        { ..inst, params, subst, }
      })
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
      LetInst(
        rewritten_insts,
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
    TemporalQuant(universal, vars, body) => {
      let scope = bound.copy()
      let renamed_vars = vars.map(v => fresh.bind(scope, v))
      TemporalQuant(
        universal,
        renamed_vars,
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
    | "NaturalsInduction"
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
  expand_instances_path(main_mod, library_mods, [], { next: 0, }, Map([])).0
}

///|
fn remove_alias_arities(
  arities : Map[String, Int32],
  alias_name : String,
) -> Unit {
  let prefix = "\{alias_name}!"
  let to_remove : Array[String] = []
  for k, _ in arities {
    if k == alias_name || k.has_prefix(prefix) {
      to_remove.push(k)
    }
  }
  for k in to_remove {
    arities.remove(k)
  }
}

///|
fn register_operators(
  arities : Map[String, Int32],
  defs : Array[OpDef],
) -> Unit {
  for d in defs {
    arities[d.name] = d.params.length()
  }
}

///|
fn with_formals(arities : Map[String, Int32], d : OpDef) -> Map[String, Int32] {
  if d.operator_params.is_empty() {
    return arities
  }
  let scope = arities.copy()
  for (param, arity) in d.operator_params {
    scope[param] = arity
  }
  scope
}

///|
fn expand_single_instance(
  inst : InstanceDecl,
  library_mods : Map[String, TlaModule],
  path : Array[String],
  fresh : InstanceNames,
  extended : Map[String, (TlaModule, Map[String, Int32])],
  inst_arities : Map[String, Int32],
  operators : Map[String, Int32],
) -> (Array[OpDef], Map[String, Int32]) raise TlaError {
  if is_standard_module(inst.module_name) &&
    (
      !is_extension_module(inst.module_name) ||
      !library_mods.contains(inst.module_name)
    ) &&
    inst.alias_name is None &&
    inst.subst.is_empty() {
    return ([], Map([]))
  }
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
  let (target, target_arities) = expand_instances_path(
    target_raw, library_mods, path, fresh, extended,
  )

  fresh.next += 1
  let inst_id = fresh.next

  let subst_map : Map[String, Expr] = Map([])
  for (name, expr) in inst.subst {
    if !target.constants.contains(name) && !target.variables.contains(name) {
      raise CheckError(
        "unknown WITH target '\{name}' in INSTANCE \{inst.module_name}",
      )
    }
    if subst_map.contains(name) {
      raise CheckError(
        "duplicate WITH target '\{name}' in INSTANCE \{inst.module_name}",
      )
    }
    let rhs = expand_expr_instances(
      expr, library_mods, path, fresh, extended, inst_arities, operators,
    )
    for (param, arity) in target.operator_constants {
      if param == name {
        let actual = match rhs {
          Lambda(params, _) => Some(params.length())
          Ident(op) =>
            match operators.get(op) {
              Some(n) => Some(n)
              None => builtin_arity(op)
            }
          _ => None
        }
        if actual != Some(arity) {
          raise CheckError(
            "INSTANCE \{inst.module_name} WITH '\{name}' requires an operator of arity \{arity}",
          )
        }
      }
    }
    subst_map[name] = rhs
  }

  let op_rename : Map[String, String] = Map([])
  let exported_arities : Map[String, Int32] = Map([])
  match inst.alias_name {
    Some(al) => {
      exported_arities[al] = inst.params.length()
      for k, v in target_arities {
        exported_arities["\{al}!\{k}"] = v
      }
      for d in target.defs {
        op_rename[d.name] = if d.is_local {
          "$instance$\{inst_id}$\{d.name}"
        } else {
          "\{al}!\{d.name}"
        }
      }
    }
    None => {
      for k, v in target_arities {
        exported_arities[k] = v
      }
      for d in target.defs {
        if d.is_local {
          op_rename[d.name] = "$instance$\{inst_id}$\{d.name}"
        }
      }
    }
  }

  let inst_param_exprs : Array[Expr] = inst.params.map(p => Ident(p))
  let out : Array[OpDef] = []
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
    out.push({
      name: exported_name,
      params: combined_params,
      operator_params: d.operator_params.map(pair => (bound[pair.0], pair.1)),
      body: new_body,
      is_local: inst.is_local || d.is_local,
    })
  }
  (out, exported_arities)
}

///|
fn expand_expr_instances(
  expr : Expr,
  library_mods : Map[String, TlaModule],
  path : Array[String],
  fresh : InstanceNames,
  extended : Map[String, (TlaModule, Map[String, Int32])],
  inst_arities : Map[String, Int32],
  operators : Map[String, Int32],
) -> Expr raise TlaError {
  fn ex(e : Expr) -> Expr raise TlaError {
    expand_expr_instances(
      e, library_mods, path, fresh, extended, inst_arities, operators,
    )
  }
  fn ex_groups(groups : Array[BoundGroup]) -> Array[BoundGroup] raise TlaError {
    let out : Array[BoundGroup] = []
    for g in groups {
      out.push({ ..g, domain: ex(g.domain), })
    }
    out
  }
  match expr {
    BoolLit(_)
    | IntLit(_)
    | StrLit(_)
    | BuiltinSet(_)
    | Ident(_)
    | VarSlot(_)
    | NextVarSlot(_)
    | At => expr
    ProfileBranch(id, e) => ProfileBranch(id, ex(e))
    Call(name, args) => Call(name, args.map(ex))
    QualifiedCall(segments) => {
      let expanded_segs : Array[(String, Array[Expr])] = []
      for seg in segments {
        expanded_segs.push((seg.0, seg.1.map(ex)))
      }
      let prefix_buf = StringBuilder()
      for i = 0; i < expanded_segs.length() - 1; i = i + 1 {
        if i > 0 {
          prefix_buf.write_char('!')
        }
        prefix_buf.write_string(expanded_segs[i].0)
        let prefix = prefix_buf.to_string()
        if inst_arities.get(prefix) is Some(expected) {
          let got = expanded_segs[i].1.length()
          if got != expected {
            raise CheckError(
              "instance '\{prefix}' expects \{expected} args, got \{got}",
            )
          }
        }
      }
      flatten_qualified_call(expanded_segs)
    }
    Lambda(params, body) => Lambda(params, ex(body))
    Unary(op, e) => Unary(op, ex(e))
    Bin(op, a, b) => Bin(op, ex(a), ex(b))
    ConjList(xs) => ConjList(xs.map(ex))
    DisjList(xs) => DisjList(xs.map(ex))
    IfThenElse(c, t, e) => IfThenElse(ex(c), ex(t), ex(e))
    CaseExpr(arms, oth) => {
      let narms : Array[(Expr, Expr)] = []
      for arm in arms {
        narms.push((ex(arm.0), ex(arm.1)))
      }
      let noth = match oth {
        Some(o) => Some(ex(o))
        None => None
      }
      CaseExpr(narms, noth)
    }
    LetIn(defs, body) => {
      let scoped_ops = operators.copy()
      register_operators(scoped_ops, defs)
      let ndefs : Array[OpDef] = []
      for d in defs {
        ndefs.push({
          ..d,
          body: expand_expr_instances(
            d.body,
            library_mods,
            path,
            fresh,
            extended,
            inst_arities,
            with_formals(scoped_ops, d),
          ),
        })
      }
      LetIn(
        ndefs,
        expand_expr_instances(
          body, library_mods, path, fresh, extended, inst_arities, scoped_ops,
        ),
      )
    }
    LetInst(local_insts, local_defs, body) => {
      let scoped_arities = inst_arities.copy()
      let scoped_ops = operators.copy()
      register_operators(scoped_ops, local_defs)
      let seen_aliases : Set[String] = Set([])
      let raw_inst_defs : Array[OpDef] = []
      for inst in local_insts {
        if inst.alias_name is Some(al) {
          if seen_aliases.contains(al) {
            raise CheckError("duplicate local INSTANCE alias '\{al}' in LET")
          }
          seen_aliases.insert(al)
        }
        let (inst_defs, new_arities) = expand_single_instance(
          inst, library_mods, path, fresh, extended, scoped_arities, scoped_ops,
        )
        register_operators(scoped_ops, inst_defs)
        if inst.alias_name is Some(al) {
          remove_alias_arities(scoped_arities, al)
        }
        for k, v in new_arities {
          scoped_arities[k] = v
        }
        for d in inst_defs {
          raw_inst_defs.push(d)
        }
      }
      let expanded_local_defs : Array[OpDef] = []
      for d in local_defs {
        expanded_local_defs.push({
          ..d,
          body: expand_expr_instances(
            d.body,
            library_mods,
            path,
            fresh,
            extended,
            scoped_arities,
            with_formals(scoped_ops, d),
          ),
        })
      }
      let expanded_body = expand_expr_instances(
        body, library_mods, path, fresh, extended, scoped_arities, scoped_ops,
      )
      // Retain only the local instance definitions reachable from the LET block.
      let inst_def_map : Map[String, OpDef] = Map([])
      for d in raw_inst_defs {
        inst_def_map[d.name] = d
      }
      let seeds : Set[String] = Set([])
      collect_expr_ident_names(expanded_body, seeds)
      for d in expanded_local_defs {
        collect_expr_ident_names(d.body, seeds)
      }
      let reachable : Set[String] = Set([])
      let queue : Array[String] = []
      for s in seeds {
        queue.push(s)
      }
      let mut qidx = 0
      while qidx < queue.length() {
        let cur = queue[qidx]
        qidx += 1
        if reachable.contains(cur) {
          continue
        }
        if inst_def_map.get(cur) is Some(d) {
          reachable.insert(cur)
          let refs : Set[String] = Set([])
          collect_expr_ident_names(d.body, refs)
          for r in refs {
            if !reachable.contains(r) {
              queue.push(r)
            }
          }
        }
      }
      let final_defs : Array[OpDef] = []
      for d in raw_inst_defs {
        if reachable.contains(d.name) {
          final_defs.push(d)
        }
      }
      for d in expanded_local_defs {
        final_defs.push(d)
      }
      // Freshen binders inside the use site so they cannot recapture
      // free names from a WITH expression or a sibling LET definition.
      let body = subst_instance_expr(
        expanded_body,
        Map([]),
        Map([]),
        [],
        Map([]),
        fresh,
      )
      LetIn(final_defs, body)
    }
    ForAll(gs, body) => ForAll(ex_groups(gs), ex(body))
    Exists(gs, body) => Exists(ex_groups(gs), ex(body))
    TemporalQuant(u, vs, body) => TemporalQuant(u, vs, ex(body))
    Choose(pat, dom, body) => Choose(pat, ex(dom), ex(body))
    SetEnum(xs) => SetEnum(xs.map(ex))
    SetFilter(pat, dom, body) => SetFilter(pat, ex(dom), ex(body))
    SetMap(body, gs) => SetMap(ex(body), ex_groups(gs))
    TupleLit(xs) => TupleLit(xs.map(ex))
    RecordLit(fs) => {
      let out : Array[(String, Expr)] = []
      for f in fs {
        out.push((f.0, ex(f.1)))
      }
      RecordLit(out)
    }
    RecordSet(fs) => {
      let out : Array[(String, Expr)] = []
      for f in fs {
        out.push((f.0, ex(f.1)))
      }
      RecordSet(out)
    }
    FuncDef(gs, body) => FuncDef(ex_groups(gs), ex(body))
    FuncSet(d, c) => FuncSet(ex(d), ex(c))
    FuncApply(f, args) => FuncApply(ex(f), args.map(ex))
    RecordField(r, fld) => RecordField(ex(r), fld)
    Except(base, clauses) => {
      let nclauses : Array[ExceptClause] = []
      for cl in clauses {
        let npath : Array[ExceptStep] = []
        for st in cl.path {
          match st {
            Index(xs) => npath.push(Index(xs.map(ex)))
            Field(f) => npath.push(Field(f))
          }
        }
        nclauses.push({ path: npath, value: ex(cl.value), })
      }
      Except(ex(base), nclauses)
    }
    StutterAction(a, v) => StutterAction(ex(a), ex(v))
    Fairness(k, v, a) => Fairness(k, ex(v), ex(a))
  }
}

///|
fn expand_instances_path(
  main_mod : TlaModule,
  library_mods : Map[String, TlaModule],
  path : Array[String],
  fresh : InstanceNames,
  extended : Map[String, (TlaModule, Map[String, Int32])],
) -> (TlaModule, Map[String, Int32]) raise TlaError {
  path.push(main_mod.name)
  let extends : Array[String] = []
  let constants = main_mod.constants.copy()
  let operator_constants = main_mod.operator_constants.copy()
  let variables = main_mod.variables.copy()
  let assumes : Array[Expr] = []
  let expanded_defs : Array[OpDef] = []
  let inherited_defs : Map[String, OpDef] = Map([])
  let inst_arities : Map[String, Int32] = Map([])
  let exported_arities : Map[String, Int32] = Map([])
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
    let (target, target_arities) = match extended.get(name) {
      Some(pair) => pair
      None => {
        guard library_mods.get(name) is Some(raw) else {
          raise CheckError(
            "unsupported EXTENDS module '\{name}' in '\{main_mod.name}' (provide it in the same file or alongside the main .tla file)",
          )
        }
        let (expanded, exp_arities) = expand_instances_path(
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
        let entry = (exported, exp_arities)
        extended[name] = entry
        entry
      }
    }
    for k, v in target_arities {
      inst_arities[k] = v
      exported_arities[k] = v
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

  let operators : Map[String, Int32] = Map([])
  register_operators(operators, expanded_defs)
  register_operators(operators, main_mod.defs)
  for (name, arity) in operator_constants {
    operators[name] = arity
  }
  let pending_inst_defs : Array[(InstanceDecl, Array[OpDef])] = []
  for inst in main_mod.instances {
    let (inst_defs, new_arities) = expand_single_instance(
      inst, library_mods, path, fresh, extended, inst_arities, operators,
    )
    register_operators(operators, inst_defs)
    for k, v in new_arities {
      inst_arities[k] = v
      if !inst.is_local {
        exported_arities[k] = v
      }
    }
    pending_inst_defs.push((inst, inst_defs))
  }

  let own_defs : Array[OpDef] = []
  for d in main_mod.defs {
    if inherited_defs.contains(d.name) {
      raise CheckError(
        "operator '\{d.name}' already inherited in '\{main_mod.name}'",
      )
    }
    own_defs.push({
      ..d,
      body: expand_expr_instances(
        d.body,
        library_mods,
        path,
        fresh,
        extended,
        inst_arities,
        with_formals(operators, d),
      ),
    })
  }

  for pair in pending_inst_defs {
    let (inst, inst_defs) = pair
    for d in inst_defs {
      // An unnamed instance can expose the same nullary definition already
      // declared in the caller, as in the annotated EWD426 model.
      if inst.alias_name is None &&
        d.params.is_empty() &&
        own_defs
        .iter()
        .any(own => {
          own.name == d.name && own.params.is_empty() && own.body == d.body
        }) {
        continue
      }
      expanded_defs.push(d)
    }
  }

  for d in own_defs {
    expanded_defs.push(d)
  }
  for e in main_mod.assumes {
    assumes.push(
      expand_expr_instances(
        e, library_mods, path, fresh, extended, inst_arities, operators,
      ),
    )
  }
  ignore(path.pop())
  (
    {
      ..main_mod,
      extends,
      constants,
      operator_constants,
      variables,
      assumes,
      instances: [],
      defs: expanded_defs,
    },
    exported_arities,
  )
}
