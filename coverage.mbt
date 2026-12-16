///|
/// Map plain TLA+ coverage to declaration lines in the main source module.
/// Imported definitions have no local target. PlusCal has its own label map.
pub fn ActionCoverage::operator_lines(
  self : ActionCoverage,
  source : String,
) -> Map[String, Int32] {
  let declarations = []
  let lines = Map([])
  let module_ = parse_located_module(source, declarations~) catch {
    _ => return lines
  }
  for (name, token) in declarations {
    if self.actions.any(row => row.action == name) &&
      module_.find_def(name) is Some(_) {
      lines[name] = token.line
    }
  }
  lines
}

///|
/// Candidate and state attribution for one source-level Init or Next branch.
#derive(Debug, Eq, ToJson)
pub(all) struct ActionCoverageRow {
  phase : String
  action : String
  branch : Int32
  hits : Int32
  generated : Int32
  distinct : Int32
  generated_share : Double
  distinct_share : Double
  dead : Bool
  source : PlusCalLocation?
}

///|
#derive(Debug, Eq, ToJson)
pub(all) struct ActionCoverage {
  complete : Bool
  actions : Array[ActionCoverageRow]
}

///|
priv struct CoverageCounter {
  phase : String
  action : String
  branch : Int32
  mut last_source : Int32
  mut hits : Int32
  mut generated : Int32
  mut distinct : Int32
}

///|
priv struct CoverageTracker {
  origins : PlusCalSourceMap?
  rows : Array[CoverageCounter]
  cursor : Ref[Int32]
}

///|
fn CoverageTracker::record(
  self : CoverageTracker,
  source : Int32,
  added : Int32,
) -> Unit {
  let row = self.rows[self.cursor.val]
  if row.last_source != source {
    row.hits += 1
    row.last_source = source
  }
  row.generated += 1
  row.distinct += added
}

///|
fn CoverageTracker::finish(
  self : CoverageTracker,
  complete : Bool,
  generated : Int32,
  distinct : Int32,
) -> ActionCoverage {
  let actions = self.rows.map(row => {
    phase: row.phase,
    action: row.action,
    branch: row.branch,
    hits: row.hits,
    generated: row.generated,
    distinct: row.distinct,
    generated_share: row.generated.to_double() / generated.max(1).to_double(),
    distinct_share: row.distinct.to_double() / distinct.max(1).to_double(),
    dead: complete && row.hits == 0,
    source: match self.origins {
      Some(map) if row.phase == "Next" => map.labels.get(row.action)
      _ => None
    },
  })
  { complete, actions, }
}

///|
// Mark only the outer alternatives. A call is one action across all of its
// bindings and internal branches. Markers wrap the existing continuation and
// never evaluate a predicate or create a candidate on their own.
fn profile_expression(
  tracker : CoverageTracker?,
  ctx : EvalCtx,
  expr : Expr,
  phase : String,
) -> (EvalCtx, Expr) {
  guard tracker is Some(profile) else { return (ctx, expr) }
  let start = profile.rows.length()
  let defs = ctx.defs.copy()
  // Keep the call and its bindings intact. Only instrument the alternatives
  // inside generated process/procedure wrappers, once per definition.
  let marked = Map([])
  fn mark(body : Expr, fallback : String) -> Expr {
    match body {
      DisjList(items) => DisjList(items.map(e => mark(e, fallback)))
      Bin(Or, a, b) => Bin(Or, mark(a, fallback), mark(b, fallback))
      Exists(groups, inner) => Exists(groups, mark(inner, fallback))
      LetIn(defs, inner) => LetIn(defs, mark(inner, fallback))
      IfThenElse(cond, a, b) =>
        IfThenElse(cond, mark(a, fallback), mark(b, fallback))
      CaseExpr(arms, other) =>
        CaseExpr(
          arms.map(arm => (arm.0, mark(arm.1, fallback))),
          other.map(e => mark(e, fallback)),
        )
      Ident(name) | Call(name, _) if phase == "Next" &&
        profile.origins is Some(map) &&
        map.groups.contains(name) &&
        ctx.defs.get(name) is Some(op) => {
        if !marked.contains(name) {
          marked[name] = true
          defs[name] = { ..op, body: mark(op.body, name), }
        }
        body
      }
      _ => {
        let id = profile.rows.length()
        let action = match body {
          Ident(name) | Call(name, _) => name
          _ => fallback
        }
        profile.rows.push({
          phase,
          action,
          branch: id - start + 1,
          last_source: -1,
          hits: 0,
          generated: 0,
          distinct: 0,
        })
        ProfileBranch(id, body)
      }
    }
  }
  if expr is Ident(name) &&
    ctx.defs.get(name) is Some(op) &&
    op.params.is_empty() &&
    !ctx.consts.contains(name) &&
    !ctx.var_index.contains(name) {
    defs[name] = { ..op, body: mark(op.body, name), }
    ({ ..ctx, defs, }, expr)
  } else {
    ({ ..ctx, defs, }, mark(expr, phase))
  }
}
