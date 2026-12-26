///|
priv struct Parser {
  tokens : Array[Token]
  mut pos : Int32
}

///|
fn Parser::peek(self : Parser) -> Token {
  if self.pos < self.tokens.length() {
    self.tokens[self.pos]
  } else {
    self.tokens[self.tokens.length() - 1]
  }
}

///|
fn Parser::peek_at(self : Parser, offset : Int32) -> Token {
  let idx = self.pos + offset
  if idx >= 0 && idx < self.tokens.length() {
    self.tokens[idx]
  } else {
    self.tokens[self.tokens.length() - 1]
  }
}

///|
fn Parser::advance(self : Parser) -> Token {
  let t = self.peek()
  if self.pos + 1 < self.tokens.length() {
    self.pos += 1
  }
  t
}

///|
fn Parser::is_kw(self : Parser, word : String) -> Bool {
  match self.peek().kind {
    Ident(s) => s == word
    _ => false
  }
}

///|
fn Parser::expect_kind(
  self : Parser,
  expected : TokKind,
  label : String,
) -> Unit raise TlaError {
  let tok = self.peek()
  if tok.kind == expected {
    let _ = self.advance()
  } else {
    raise ParseError(
      "expected \{label} at line \{tok.line}:\{tok.col}, got \{@debug.to_string(tok.kind)}",
    )
  }
}

///|
fn Parser::expect_kw(self : Parser, word : String) -> Unit raise TlaError {
  let tok = self.peek()
  match tok.kind {
    Ident(s) if s == word => {
      let _ = self.advance()
    }
    _ =>
      raise ParseError(
        "expected keyword '\{word}' at line \{tok.line}:\{tok.col}, got \{@debug.to_string(tok.kind)}",
      )
  }
}

///|
fn Parser::expect_ident(self : Parser) -> String raise TlaError {
  let tok = self.peek()
  match tok.kind {
    Ident(s) => {
      let _ = self.advance()
      s
    }
    _ =>
      raise ParseError(
        "expected identifier at line \{tok.line}:\{tok.col}, got \{@debug.to_string(tok.kind)}",
      )
  }
}

///|
fn is_reserved_terminator(word : String) -> Bool {
  match word {
    "THEN"
    | "ELSE"
    | "IN"
    | "OTHER"
    | "EXCEPT"
    | "MODULE"
    | "EXTENDS"
    | "CONSTANT"
    | "CONSTANTS"
    | "VARIABLE"
    | "VARIABLES"
    | "LOCAL"
    | "INSTANCE"
    | "WITH"
    | "RECURSIVE"
    | "ASSUME"
    | "ASSUMPTION"
    | "THEOREM"
    | "LEMMA"
    | "PROOF"
    | "QED" => true
    _ => false
  }
}

///|
fn is_module_header_line(trimmed : StringView) -> Bool {
  trimmed.has_prefix("----") && trimmed.contains("MODULE")
}

///|
/// Strip optional leading prose before `---- MODULE` and trailing prose after `====`
/// while preserving 1-based line numbers for accurate diagnostics.
fn slice_module_source(src : String) -> String {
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

  let mut start_line = -1
  let mut end_line = lines.length()
  let mut depth = 0
  for idx = 0; idx < lines.length(); idx = idx + 1 {
    let trimmed = lines[idx].trim()
    if is_module_header_line(trimmed) {
      if start_line < 0 {
        start_line = idx
      }
      depth += 1
    } else if depth > 0 && trimmed.has_prefix("====") {
      depth -= 1
      if depth == 0 {
        end_line = idx + 1
        break
      }
    }
  }
  if start_line < 0 {
    return src
  }
  let out = StringBuilder()
  for idx = 0; idx < end_line; idx = idx + 1 {
    if idx >= start_line {
      out.write_string(lines[idx])
    }
    if idx + 1 < end_line {
      out.write_char('\n')
    }
  }
  out.to_string()
}

///|
fn rewrite_expr_submodules(expr : Expr, sub_map : Map[String, String]) -> Expr {
  if sub_map.is_empty() {
    return expr
  }
  fn rw(e : Expr) -> Expr {
    rewrite_expr_submodules(e, sub_map)
  }
  fn rw_inst(inst : InstanceDecl) -> InstanceDecl {
    let module_name = sub_map.get(inst.module_name).unwrap_or(inst.module_name)
    {
      ..inst,
      module_name,
      subst: inst.subst.map(pair => (pair.0, rw(pair.1))),
    }
  }
  fn rw_groups(groups : Array[BoundGroup]) -> Array[BoundGroup] {
    groups.map(g => { ..g, domain: rw(g.domain), })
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
    ProfileBranch(id, e) => ProfileBranch(id, rw(e))
    Call(n, args) => Call(n, args.map(rw))
    QualifiedCall(segs) =>
      QualifiedCall(segs.map(seg => (seg.0, seg.1.map(rw))))
    Lambda(ps, body) => Lambda(ps, rw(body))
    Unary(op, e) => Unary(op, rw(e))
    Bin(op, a, b) => Bin(op, rw(a), rw(b))
    ConjList(xs) => ConjList(xs.map(rw))
    DisjList(xs) => DisjList(xs.map(rw))
    IfThenElse(c, t, e) => IfThenElse(rw(c), rw(t), rw(e))
    CaseExpr(arms, oth) =>
      CaseExpr(arms.map(p => (rw(p.0), rw(p.1))), oth.map(rw))
    LetIn(defs, body) =>
      LetIn(defs.map(d => { ..d, body: rw(d.body), }), rw(body))
    LetInst(insts, defs, body) =>
      LetInst(
        insts.map(rw_inst),
        defs.map(d => { ..d, body: rw(d.body), }),
        rw(body),
      )
    ForAll(gs, body) => ForAll(rw_groups(gs), rw(body))
    Exists(gs, body) => Exists(rw_groups(gs), rw(body))
    TemporalQuant(u, vs, body) => TemporalQuant(u, vs, rw(body))
    Choose(pat, dom, body) => Choose(pat, rw(dom), rw(body))
    SetEnum(xs) => SetEnum(xs.map(rw))
    SetFilter(pat, dom, body) => SetFilter(pat, rw(dom), rw(body))
    SetMap(body, gs) => SetMap(rw(body), rw_groups(gs))
    TupleLit(xs) => TupleLit(xs.map(rw))
    RecordLit(fs) => RecordLit(fs.map(p => (p.0, rw(p.1))))
    RecordSet(fs) => RecordSet(fs.map(p => (p.0, rw(p.1))))
    FuncDef(gs, body) => FuncDef(rw_groups(gs), rw(body))
    FuncSet(d, c) => FuncSet(rw(d), rw(c))
    FuncApply(f, args) => FuncApply(rw(f), args.map(rw))
    RecordField(r, fld) => RecordField(rw(r), fld)
    Except(base, clauses) =>
      Except(
        rw(base),
        clauses.map(cl => {
          path: cl.path.map(st => {
            match st {
              Index(xs) => Index(xs.map(rw))
              Field(f) => Field(f)
            }
          }),
          value: rw(cl.value),
        }),
      )
    StutterAction(a, v) => StutterAction(rw(a), rw(v))
    Fairness(k, v, a) => Fairness(k, rw(v), rw(a))
  }
}

///|
/// Parse a TLA+ module source string into a `TlaModule` AST.
pub fn parse_module(src : String) -> TlaModule raise TlaError {
  parse_located_module(src)
}

///|
fn parse_located_module(
  src : String,
  declarations? : Array[(String, Token)],
  submodules_out? : Array[TlaModule],
) -> TlaModule raise TlaError {
  let clean = slice_module_source(src)
  let tokens = lex_tla(clean)
  let p : Parser = { tokens, pos: 0, }
  while p.peek().kind != DashLine && p.peek().kind != Eof {
    let _ = p.advance()
  }
  p.parse_module_unit("", declarations?, submodules_out?)
}

///|
fn Parser::parse_module_unit(
  self : Parser,
  parent_scope : String,
  inherited? : Map[String, String],
  declarations? : Array[(String, Token)],
  submodules_out? : Array[TlaModule],
) -> TlaModule raise TlaError {
  let p = self
  fn record_declaration(name : String, token : Token) -> Unit {
    if declarations is Some(list) {
      list.push((name, token))
    }
  }
  fn declared_ident() -> String raise TlaError {
    let token = p.peek()
    let name = p.expect_ident()
    record_declaration(name, token)
    name
  }

  p.expect_kind(DashLine, "'----'")
  p.expect_kw("MODULE")
  let name = p.expect_ident()
  p.expect_kind(DashLine, "'----'")
  let scope_prefix = if parent_scope == "" {
    "$sub$\{name}"
  } else {
    "\{parent_scope}$\{name}"
  }

  let extends : Array[String] = []
  let constants : Array[String] = []
  let operator_constants : Array[(String, Int32)] = []
  let variables : Array[String] = []
  let assumes : Array[Expr] = []
  let instances : Array[InstanceDecl] = []
  let defs : Array[OpDef] = []
  let sub_map = match inherited {
    Some(names) => names.copy()
    None => Map([])
  }

  while p.peek().kind != Eof && p.peek().kind != EqLine {
    if p.peek().kind == DashLine {
      if p.peek_at(1).kind == Ident("MODULE") {
        let sub_raw = p.parse_module_unit(
          scope_prefix,
          inherited=sub_map,
          submodules_out?,
        )
        let scoped_name = "\{scope_prefix}$\{sub_raw.name}"
        sub_map[sub_raw.name] = scoped_name
        if submodules_out is Some(out) {
          out.push({ ..sub_raw, name: scoped_name, })
        }
        continue
      }
      let _ = p.advance()
      continue
    }
    if p.is_kw("EXTENDS") {
      let _ = p.advance()
      extends.push(p.expect_ident())
      while p.peek().kind == Comma {
        let _ = p.advance()
        extends.push(p.expect_ident())
      }
      continue
    }
    if p.is_kw("CONSTANT") || p.is_kw("CONSTANTS") {
      let _ = p.advance()
      while true {
        let constant = declared_ident()
        constants.push(constant)
        let arity = p.parse_operator_arity()
        if arity > 0 {
          operator_constants.push((constant, arity))
        }
        if p.peek().kind != Comma {
          break
        }
        let _ = p.advance()
      }
      continue
    }
    if p.is_kw("VARIABLE") || p.is_kw("VARIABLES") {
      let _ = p.advance()
      variables.push(declared_ident())
      while p.peek().kind == Comma {
        let _ = p.advance()
        variables.push(declared_ident())
      }
      continue
    }
    if p.is_kw("ASSUME") || p.is_kw("ASSUMPTION") {
      let _ = p.advance()
      if p.peek().kind is Ident(assumption_name) && p.peek_at(1).kind == DefEq {
        record_declaration(assumption_name, p.advance())
        let _ = p.advance()
        let body = p.parse_expr(0)
        defs.push({
          name: assumption_name,
          params: [],
          operator_params: [],
          body,
          is_local: false,
        })
        assumes.push(Ident(assumption_name))
      } else {
        assumes.push(p.parse_expr(0))
      }
      continue
    }
    if p.is_kw("THEOREM") || p.is_kw("LEMMA") {
      // Theorems are not model predicates. Keep their surrounding module
      // units while consuming proof steps as annotations.
      let heading = p.advance()
      if p.peek().kind is Ident(_) && p.peek_at(1).kind == DefEq {
        let _ = p.advance()
        let _ = p.advance()
      }
      let assume_proof = p.is_kw("ASSUME")
      if !assume_proof {
        let _ = p.parse_expr(0)
      }
      if p.peek().kind is ProofStep ||
        p.is_kw("PROOF") ||
        p.is_kw("BY") ||
        p.is_kw("OBVIOUS") ||
        p.is_kw("OMITTED") ||
        assume_proof {
        let _ = p.advance()
        while !(p.peek().kind is (Eof | EqLine | DashLine)) {
          let tok = p.peek()
          if tok.col <= heading.col &&
            (
              p.looks_like_op_def() ||
              tok.kind
              is Ident(
                "THEOREM"
                | "LEMMA"
                | "LOCAL"
                | "INSTANCE"
                | "ASSUME"
                | "ASSUMPTION"
                | "RECURSIVE"
                | "CONSTANT"
                | "CONSTANTS"
                | "VARIABLE"
                | "VARIABLES",
              )
            ) {
            break
          }
          let _ = p.advance()
        }
      }
      continue
    }
    if p.is_kw("PROOF") ||
      p.is_kw("BY") ||
      p.is_kw("OBVIOUS") ||
      p.is_kw("OMITTED") {
      let token = p.peek()
      raise ParseError(
        "THEOREM/LEMMA proof scripts are unsupported at line \{token.line}:\{token.col}",
      )
    }
    if p.is_kw("RECURSIVE") {
      let _ = p.advance()
      while true {
        let _ = p.expect_ident()
        if p.peek().kind == LParen {
          let _ = p.advance()
          if p.peek().kind != RParen {
            let _ = p.expect_ident()
            while p.peek().kind == Comma {
              let _ = p.advance()
              let _ = p.expect_ident()
            }
          }
          p.expect_kind(RParen, "')'")
        }
        if p.peek().kind == Comma {
          let _ = p.advance()
        } else {
          break
        }
      }
      continue
    }
    let mut is_local = false
    if p.is_kw("LOCAL") {
      is_local = true
      let _ = p.advance()
    }
    if p.is_kw("INSTANCE") {
      let _ = p.advance()
      instances.push(p.parse_instance_rhs(None, [], is_local))
      continue
    }
    // Check for named instance `Alias[(params)] == INSTANCE ModName [WITH ...]`
    let saved_pos = p.pos
    let op_token = p.peek()
    let alias_cand = p.expect_ident()
    if p.peek().kind is (LBracket | Infix(_)) {
      let token = if p.peek().kind is Infix(_) { p.peek() } else { op_token }
      p.pos = saved_pos
      let def = p.parse_op_def(is_local)
      record_declaration(def.name, token)
      defs.push(def)
      continue
    }
    let inst_params : Array[String] = []
    if p.peek().kind == LParen {
      let _ = p.advance()
      if p.peek().kind != RParen {
        inst_params.push(p.expect_ident())
        let mut higher_order = p.parse_operator_arity() > 0
        while p.peek().kind == Comma {
          let _ = p.advance()
          inst_params.push(p.expect_ident())
          higher_order = p.parse_operator_arity() > 0 || higher_order
        }
        if higher_order && p.peek_at(2).kind == Ident("INSTANCE") {
          raise ParseError(
            "operator parameters on named instances are unsupported",
          )
        }
      }
      p.expect_kind(RParen, "')'")
    }
    p.expect_kind(DefEq, "'=='")
    record_declaration(alias_cand, op_token)
    if p.is_kw("INSTANCE") {
      let _ = p.advance()
      instances.push(
        p.parse_instance_rhs(Some(alias_cand), inst_params, is_local),
      )
      continue
    }
    p.pos = saved_pos
    let def = p.parse_op_def(is_local)
    defs.push(def)
  }

  p.expect_kind(EqLine, "module terminator '===='")
  let final_instances = if sub_map.is_empty() {
    instances
  } else {
    instances.map(inst => {
      ..inst,
      module_name: sub_map.get(inst.module_name).unwrap_or(inst.module_name),
      subst: inst.subst.map(pair => {
        (pair.0, rewrite_expr_submodules(pair.1, sub_map))
      }),
    })
  }
  let final_defs = if sub_map.is_empty() {
    defs
  } else {
    defs.map(d => { ..d, body: rewrite_expr_submodules(d.body, sub_map), })
  }
  let final_assumes = if sub_map.is_empty() {
    assumes
  } else {
    assumes.map(e => rewrite_expr_submodules(e, sub_map))
  }
  {
    name,
    extends: extends.map(n => sub_map.get(n).unwrap_or(n)),
    constants,
    operator_constants,
    variables,
    assumes: final_assumes,
    instances: final_instances,
    defs: final_defs,
  }
}

///|
fn builtin_operator_symbol(kind : TokKind) -> String? {
  match kind {
    Plus => Some("$InfixAdd")
    Minus => Some("$OpSub")
    Star => Some("$OpMul")
    IntDiv => Some("$OpIntDiv")
    Percent => Some("$OpMod")
    Caret => Some("$OpPow")
    DotDot => Some("$OpRange")
    SetUnion => Some("$OpSetUnion")
    SetInter => Some("$OpSetInter")
    Backslash => Some("$OpSetDiff")
    SubsetEq => Some("$OpSubsetEq")
    ProperSubset => Some("$OpProperSubset")
    In => Some("$OpIn")
    NotIn => Some("$OpNotIn")
    Concat => Some("$OpConcat")
    Cross => Some("$OpCross")
    Eq => Some("$OpEq")
    Neq => Some("$OpNeq")
    Lt => Some("$OpLt")
    Le => Some("$OpLe")
    Gt => Some("$OpGt")
    Ge => Some("$OpGe")
    And => Some("$OpAnd")
    Or => Some("$OpOr")
    Implies => Some("$OpImplies")
    Iff => Some("$OpIff")
    MapTo => Some("$OpMapTo")
    MergeFunc => Some("$OpMergeFunc")
    BagAdd => Some("$OpBagAdd")
    BagSubtract => Some("$OpBagSubtract")
    BagSubset => Some("$OpBagSubset")
    Not => Some("$OpNot")
    Ident("SUBSET") => Some("$OpSubset")
    Ident("UNION") => Some("$OpUnion")
    Ident("DOMAIN") => Some("$OpDomain")
    Infix(name) => Some(name)
    _ => None
  }
}

///|
fn Parser::parse_arg_expr(self : Parser) -> Expr raise TlaError {
  if self.peek().kind == Minus &&
    self.peek_at(1).kind == Dot &&
    self.peek_at(2).kind is (Comma | RParen) {
    let _ = self.advance()
    let _ = self.advance()
    return Ident("$OpNeg")
  }
  if self.peek_at(1).kind is (Comma | RParen) {
    if builtin_operator_symbol(self.peek().kind) is Some(sym) {
      let _ = self.advance()
      return Ident(sym)
    }
  }
  self.parse_expr(0)
}

///|
fn Parser::is_with_rhs_boundary(self : Parser, offset : Int32) -> Bool {
  let saved = self.pos
  self.pos += offset
  let boundary = match self.peek().kind {
    Comma | Eof | EqLine | DashLine => true
    Ident(w) if is_reserved_terminator(w) => true
    _ => self.looks_like_op_def()
  }
  self.pos = saved
  boundary
}

///|
fn Parser::parse_with_rhs(self : Parser) -> Expr raise TlaError {
  if self.peek().kind == Minus &&
    self.peek_at(1).kind == Dot &&
    self.is_with_rhs_boundary(2) {
    let _ = self.advance()
    let _ = self.advance()
    return Ident("$OpNeg")
  }
  if self.is_with_rhs_boundary(1) {
    if builtin_operator_symbol(self.peek().kind) is Some(sym) {
      let _ = self.advance()
      return Ident(sym)
    }
  }
  self.parse_expr(0)
}

///|
fn Parser::parse_instance_rhs(
  self : Parser,
  alias_name : String?,
  params : Array[String],
  is_local : Bool,
) -> InstanceDecl raise TlaError {
  let mod_name = self.expect_ident()
  let subst : Array[(String, Expr)] = []
  if self.is_kw("WITH") {
    let _ = self.advance()
    while true {
      let lhs = self.expect_ident()
      self.expect_kind(LArrow, "'<-'")
      let rhs = self.parse_with_rhs()
      subst.push((lhs, rhs))
      if self.peek().kind == Comma {
        let _ = self.advance()
      } else {
        break
      }
    }
  }
  { alias_name, params, module_name: mod_name, subst, is_local, }
}

///|
fn Parser::try_parse_named_instance(
  self : Parser,
  is_local : Bool,
) -> InstanceDecl? raise TlaError {
  let saved_pos = self.pos
  guard self.peek().kind is Ident(alias_cand) else { return None }
  let _ = self.advance()
  if self.peek().kind is (LBracket | Infix(_)) {
    self.pos = saved_pos
    return None
  }
  let inst_params : Array[String] = []
  let mut higher_order = false
  if self.peek().kind == LParen {
    let _ = self.advance()
    if self.peek().kind != RParen {
      guard self.peek().kind is Ident(first_param) else {
        self.pos = saved_pos
        return None
      }
      let _ = self.advance()
      inst_params.push(first_param)
      higher_order = self.parse_operator_arity() > 0
      while self.peek().kind == Comma {
        let _ = self.advance()
        guard self.peek().kind is Ident(next_param) else {
          self.pos = saved_pos
          return None
        }
        let _ = self.advance()
        inst_params.push(next_param)
        higher_order = self.parse_operator_arity() > 0 || higher_order
      }
    }
    if self.peek().kind != RParen {
      self.pos = saved_pos
      return None
    }
    let _ = self.advance()
  }
  if self.peek().kind != DefEq {
    self.pos = saved_pos
    return None
  }
  let _ = self.advance()
  if !self.is_kw("INSTANCE") {
    self.pos = saved_pos
    return None
  }
  if higher_order {
    raise ParseError("operator parameters on named instances are unsupported")
  }
  let _ = self.advance()
  Some(self.parse_instance_rhs(Some(alias_cand), inst_params, is_local))
}

///|
/// Parse a standalone TLA+ expression string (useful for tests and REPL queries).
pub fn parse_expr_str(src : String) -> Expr raise TlaError {
  let tokens = lex_tla(src)
  let p : Parser = { tokens, pos: 0, }
  let expr = p.parse_expr(0)
  if p.peek().kind != Eof {
    let tok = p.peek()
    raise ParseError(
      "unexpected trailing token \{@debug.to_string(tok.kind)} at line \{tok.line}:\{tok.col}",
    )
  }
  expr
}

///|
fn Parser::parse_op_def(self : Parser, is_local : Bool) -> OpDef raise TlaError {
  let name = self.expect_ident()
  if self.peek().kind is Infix(op) {
    let _ = self.advance()
    let right = self.expect_ident()
    self.expect_kind(DefEq, "'=='")
    return {
      name: op,
      params: [name, right],
      operator_params: [],
      body: self.parse_expr(0),
      is_local,
    }
  }
  let params : Array[String] = []
  let operator_params : Array[(String, Int32)] = []
  if self.peek().kind == LBracket {
    let _ = self.advance()
    let groups = self.parse_bound_groups()
    self.expect_kind(RBracket, "']'")
    self.expect_kind(DefEq, "'=='")
    let body = FuncDef(groups, self.parse_expr(0))
    return { name, params, operator_params, body, is_local, }
  }
  if self.peek().kind == LParen {
    let _ = self.advance()
    if self.peek().kind != RParen {
      while true {
        let param = self.expect_ident()
        let arity = self.parse_operator_arity()
        params.push(param)
        if arity > 0 {
          operator_params.push((param, arity))
        }
        if self.peek().kind != Comma {
          break
        }
        let _ = self.advance()
      }
    }
    self.expect_kind(RParen, "')'")
  }
  self.expect_kind(DefEq, "'=='")
  let body = self.parse_expr(0)
  { name, params, operator_params, body, is_local, }
}

///|
fn Parser::looks_like_op_def(self : Parser) -> Bool {
  match self.peek().kind {
    Ident(name) => {
      if is_reserved_terminator(name) {
        return false
      }
      if self.peek_at(1).kind == DefEq ||
        (
          self.peek_at(1).kind is Infix(_) &&
          self.peek_at(2).kind is Ident(_) &&
          self.peek_at(3).kind == DefEq
        ) {
        return true
      }
      let open = self.peek_at(1).kind
      if open == LParen || open == LBracket {
        let close = if open == LParen { RParen } else { RBracket }
        let mut off = 2
        let mut depth = 1
        while true {
          match self.peek_at(off).kind {
            kind if kind == open => depth += 1
            kind if kind == close => {
              depth -= 1
              if depth == 0 {
                return self.peek_at(off + 1).kind == DefEq
              }
            }
            Eof => return false
            _ => ()
          }
          off += 1
        }
      }
      false
    }
    _ => false
  }
}

///|
fn Parser::parse_bound_pat(self : Parser) -> BoundPat raise TlaError {
  if self.peek().kind == LAngle {
    let _ = self.advance()
    let names : Array[String] = []
    names.push(self.expect_ident())
    while self.peek().kind == Comma {
      let _ = self.advance()
      names.push(self.expect_ident())
    }
    self.expect_kind(RAngle, "'>>'")
    TuplePat(names)
  } else {
    Single(self.expect_ident())
  }
}

///|
fn Parser::parse_bound_groups(
  self : Parser,
) -> Array[BoundGroup] raise TlaError {
  let groups : Array[BoundGroup] = []
  while true {
    let pats : Array[BoundPat] = []
    pats.push(self.parse_bound_pat())
    while self.peek().kind == Comma {
      let _ = self.advance()
      pats.push(self.parse_bound_pat())
    }
    self.expect_kind(In, "'\\in'")
    let domain = self.parse_expr(0)
    groups.push({ pats, domain, })
    if self.peek().kind == Comma {
      let _ = self.advance()
    } else {
      break
    }
  }
  groups
}

///|
fn Parser::parse_expr(self : Parser, min_col : Int32) -> Expr raise TlaError {
  self.parse_prec(1, min_col)
}

///|
fn Parser::parse_operator_arity(self : Parser) -> Int32 raise TlaError {
  if self.peek().kind != LParen {
    return 0
  }
  let _ = self.advance()
  self.expect_kw("_")
  let mut arity = 1
  while self.peek().kind == Comma {
    let _ = self.advance()
    self.expect_kw("_")
    arity += 1
  }
  self.expect_kind(RParen, "')'")
  arity
}

///|
fn binop_info(kind : TokKind) -> (BinOp, Int32, Bool)? {
  match kind {
    LeadsTo => Some((LeadsTo, 1, false))
    Implies => Some((Implies, 1, true))
    Iff => Some((Iff, 1, false))
    Or => Some((Or, 2, false))
    And => Some((And, 3, false))
    Compose => Some((Compose, 4, false))
    Eq => Some((Eq, 5, false))
    Neq => Some((Neq, 5, false))
    Lt => Some((Lt, 5, false))
    Le => Some((Le, 5, false))
    Gt => Some((Gt, 5, false))
    Ge => Some((Ge, 5, false))
    In => Some((In, 5, false))
    NotIn => Some((NotIn, 5, false))
    SubsetEq => Some((SubsetEq, 5, false))
    ProperSubset => Some((ProperSubset, 5, false))
    MergeFunc => Some((MergeFunc, 6, false))
    BagAdd => Some((BagAdd, 10, false))
    BagSubtract => Some((BagSubtract, 10, false))
    BagSubset => Some((BagSubset, 5, false))
    MapTo => Some((MapTo, 7, false))
    SetUnion => Some((SetUnion, 8, false))
    SetInter => Some((SetInter, 8, false))
    Backslash => Some((SetDiff, 8, false))
    Concat => Some((Concat, 9, false))
    DotDot => Some((Range, 9, false))
    Plus => Some((Add, 10, false))
    Minus => Some((Sub, 10, false))
    Star => Some((Mul, 12, false))
    IntDiv => Some((IntDiv, 12, false))
    Percent => Some((Mod, 12, false))
    Cross => Some((Cross, 12, false))
    Caret => Some((Pow, 14, true))
    _ => None
  }
}

///|
fn Parser::parse_prec(
  self : Parser,
  min_prec : Int32,
  min_col : Int32,
) -> Expr raise TlaError {
  let lhs = self.parse_prefix(min_col)
  self.parse_infix_tail(lhs, min_prec, min_col)
}

///|
fn Parser::parse_infix_tail(
  self : Parser,
  initial_lhs : Expr,
  min_prec : Int32,
  min_col : Int32,
) -> Expr raise TlaError {
  let mut lhs = initial_lhs
  let mut seen_cross = false
  while true {
    let tok = self.peek()
    if tok.col <= min_col {
      break
    }
    if tok.kind is Infix(name) {
      if min_prec > 5 || self.peek_at(2).kind == DefEq {
        break
      }
      let _ = self.advance()
      lhs = Call(name, [lhs, self.parse_prec(6, min_col)])
      continue
    }
    match binop_info(tok.kind) {
      Some((op, prec, right_assoc)) if prec >= min_prec => {
        if op == Cross {
          if seen_cross {
            raise ParseError(
              "unparenthesized Cartesian products with more than two factors are unsupported at line \{tok.line}:\{tok.col}",
            )
          }
          seen_cross = true
        }
        let _ = self.advance()
        let next_min = if right_assoc { prec } else { prec + 1 }
        let rhs = self.parse_prec(next_min, min_col)
        lhs = Bin(op, lhs, rhs)
      }
      _ => break
    }
  }
  lhs
}

///|
fn Parser::parse_prefix(self : Parser, min_col : Int32) -> Expr raise TlaError {
  let tok = self.peek()
  match tok.kind {
    Ident(_) if self.peek_at(1).kind == LabelMarker => {
      let _ = self.advance()
      let _ = self.advance()
      self.parse_expr(min_col)
    }
    And | Or if tok.col > min_col => {
      let items : Array[Expr] = []
      while self.peek().kind == tok.kind && self.peek().col == tok.col {
        let _ = self.advance()
        items.push(self.parse_expr(tok.col))
      }
      if tok.kind == And {
        ConjList(items)
      } else {
        DisjList(items)
      }
    }
    ForAll => {
      let _ = self.advance()
      let groups = self.parse_bound_groups()
      self.expect_kind(Colon, "':'")
      let body = self.parse_expr(min_col)
      ForAll(groups, body)
    }
    Exists => {
      let _ = self.advance()
      let groups = self.parse_bound_groups()
      self.expect_kind(Colon, "':'")
      let body = self.parse_expr(min_col)
      Exists(groups, body)
    }
    TemporalForAll | TemporalExists => {
      let universal = tok.kind == TemporalForAll
      let _ = self.advance()
      let vars = [self.expect_ident()]
      while self.peek().kind == Comma {
        let _ = self.advance()
        vars.push(self.expect_ident())
      }
      self.expect_kind(Colon, "':'")
      let body = self.parse_expr(min_col)
      TemporalQuant(universal, vars, body)
    }
    Not => {
      let _ = self.advance()
      let inner = self.parse_prec(4, min_col)
      Unary(Not, inner)
    }
    Always => {
      let _ = self.advance()
      let inner = self.parse_prec(4, min_col)
      Unary(Always, inner)
    }
    Eventually => {
      let _ = self.advance()
      let inner = self.parse_prec(4, min_col)
      Unary(Eventually, inner)
    }
    Minus => {
      let _ = self.advance()
      let inner = self.parse_prec(11, min_col)
      Unary(Neg, inner)
    }
    Ident("IF") => {
      let _ = self.advance()
      let cond = self.parse_expr(0)
      self.expect_kw("THEN")
      let then_e = self.parse_expr(0)
      self.expect_kw("ELSE")
      let else_e = self.parse_expr(min_col)
      IfThenElse(cond, then_e, else_e)
    }
    Ident("LET") => {
      let _ = self.advance()
      let local_defs : Array[OpDef] = []
      let local_insts : Array[InstanceDecl] = []
      while !self.is_kw("IN") && self.peek().kind != Eof {
        if self.is_kw("INSTANCE") {
          let _ = self.advance()
          local_insts.push(self.parse_instance_rhs(None, [], true))
        } else if self.looks_like_op_def() {
          match self.try_parse_named_instance(true) {
            Some(inst) => local_insts.push(inst)
            None => local_defs.push(self.parse_op_def(true))
          }
        } else {
          let bad = self.peek()
          raise ParseError(
            "expected local definition or 'IN' inside LET at line \{bad.line}:\{bad.col}",
          )
        }
      }
      self.expect_kw("IN")
      let body = self.parse_expr(min_col)
      if local_insts.is_empty() {
        LetIn(local_defs, body)
      } else {
        LetInst(local_insts, local_defs, body)
      }
    }
    Ident("CASE") => {
      let _ = self.advance()
      let arms : Array[(Expr, Expr)] = []
      let mut other_arm : Expr? = None
      let first_guard = self.parse_expr(0)
      self.expect_kind(Arrow, "'->'")
      let first_body = self.parse_expr(min_col)
      arms.push((first_guard, first_body))
      while self.peek().kind == Always && self.peek().col > min_col {
        let _ = self.advance()
        if self.is_kw("OTHER") {
          let _ = self.advance()
          self.expect_kind(Arrow, "'->'")
          other_arm = Some(self.parse_expr(min_col))
          break
        }
        let g = self.parse_expr(0)
        self.expect_kind(Arrow, "'->'")
        let b = self.parse_expr(min_col)
        arms.push((g, b))
      }
      CaseExpr(arms, other_arm)
    }
    Ident("CHOOSE") => {
      let _ = self.advance()
      let pat = self.parse_bound_pat()
      let domain = if self.peek().kind == Colon {
        BuiltinSet("$unbounded CHOOSE")
      } else {
        self.expect_kind(In, "'\\in'")
        self.parse_expr(0)
      }
      self.expect_kind(Colon, "':'")
      let pred = self.parse_expr(min_col)
      Choose(pat, domain, pred)
    }
    Ident("LAMBDA") => {
      let _ = self.advance()
      let params = [self.expect_ident()]
      while self.peek().kind == Comma {
        let _ = self.advance()
        params.push(self.expect_ident())
      }
      self.expect_kind(Colon, "':'")
      Lambda(params, self.parse_expr(min_col))
    }
    Ident("UNCHANGED") => {
      let _ = self.advance()
      let target = self.parse_prec(13, min_col)
      Unary(Unchanged, target)
    }
    Ident("ENABLED") => {
      let _ = self.advance()
      let target = self.parse_prec(13, min_col)
      Unary(Enabled, target)
    }
    Ident("SUBSET") => {
      let _ = self.advance()
      let target = self.parse_prec(13, min_col)
      Unary(Subset, target)
    }
    Ident("UNION") => {
      let _ = self.advance()
      let target = self.parse_prec(13, min_col)
      Unary(Union, target)
    }
    Ident("DOMAIN") => {
      let _ = self.advance()
      let target = self.parse_prec(13, min_col)
      Unary(Domain, target)
    }
    _ => self.parse_postfix()
  }
}

///|
fn Parser::parse_postfix(self : Parser) -> Expr raise TlaError {
  let mut expr = self.parse_atom()
  while true {
    match self.peek().kind {
      Prime => {
        let _ = self.advance()
        expr = Unary(Prime, expr)
      }
      Dot => {
        let _ = self.advance()
        let field = self.expect_ident()
        expr = RecordField(expr, field)
      }
      LBracket => {
        let _ = self.advance()
        let args : Array[Expr] = []
        args.push(self.parse_expr(0))
        while self.peek().kind == Comma {
          let _ = self.advance()
          args.push(self.parse_expr(0))
        }
        self.expect_kind(RBracket, "']'")
        expr = FuncApply(expr, args)
      }
      _ => break
    }
  }
  expr
}

///|
fn Parser::parse_atom(self : Parser) -> Expr raise TlaError {
  let tok = self.peek()
  match tok.kind {
    Int(v) => {
      let _ = self.advance()
      IntLit(v)
    }
    Str(s) => {
      let _ = self.advance()
      StrLit(s)
    }
    At => {
      let _ = self.advance()
      At
    }
    Plus => {
      let _ = self.advance()
      Ident("$InfixAdd")
    }
    LParen => {
      let _ = self.advance()
      let inner = self.parse_expr(0)
      self.expect_kind(RParen, "')'")
      inner
    }
    LAngle => {
      let _ = self.advance()
      let items : Array[Expr] = []
      if self.peek().kind != RAngle {
        items.push(self.parse_expr(0))
        while self.peek().kind == Comma {
          let _ = self.advance()
          items.push(self.parse_expr(0))
        }
      }
      self.expect_kind(RAngle, "'>>'")
      if items.length() == 1 &&
        self.peek().kind is Ident(subscript) &&
        subscript.has_prefix("_") {
        let vars = self.parse_action_subscript()
        ConjList([Bin(Neq, Unary(Prime, vars), vars), items[0]])
      } else {
        TupleLit(items)
      }
    }
    LBrace => self.parse_brace()
    LBracket => self.parse_bracket()
    Ident(name) => {
      if is_reserved_terminator(name) {
        raise ParseError(
          "unexpected keyword '\{name}' at line \{tok.line}:\{tok.col}",
        )
      }
      if name == "TRUE" {
        let _ = self.advance()
        return BoolLit(true)
      }
      if name == "FALSE" {
        let _ = self.advance()
        return BoolLit(false)
      }
      if name == "BOOLEAN" || name == "STRING" || name == "Nat" || name == "Int" {
        let _ = self.advance()
        return BuiltinSet(name)
      }
      if (name == "WF_" || name == "SF_") && self.peek_at(1).kind == LAngle {
        let _ = self.advance()
        let kind : FairnessKind = if name == "WF_" { Weak } else { Strong }
        let vars_expr = self.parse_atom()
        self.expect_kind(LParen, "'('")
        let action = self.parse_expr(0)
        self.expect_kind(RParen, "')'")
        return Fairness(kind, vars_expr, action)
      }
      if (name.has_prefix("WF_") || name.has_prefix("SF_")) &&
        name.length() > 3 &&
        (self.peek_at(1).kind == LParen || self.peek_at(1).kind == Bang) {
        let _ = self.advance()
        let kind : FairnessKind = if name.has_prefix("WF_") {
          Weak
        } else {
          Strong
        }
        let vars_name = self.qualified_subscript(name[3:].to_owned())
        self.expect_kind(LParen, "'('")
        let action = self.parse_expr(0)
        self.expect_kind(RParen, "')'")
        return Fairness(kind, Ident(vars_name), action)
      }
      let _ = self.advance()
      let inst_args : Array[Expr] = []
      let mut has_parens = false
      if self.peek().kind == LParen {
        has_parens = true
        let _ = self.advance()
        if self.peek().kind != RParen {
          inst_args.push(self.parse_arg_expr())
          while self.peek().kind == Comma {
            let _ = self.advance()
            inst_args.push(self.parse_arg_expr())
          }
        }
        self.expect_kind(RParen, "')'")
      }
      if self.peek().kind == Bang {
        let segments : Array[(String, Array[Expr])] = [(name, inst_args)]
        while self.peek().kind == Bang {
          let _ = self.advance()
          let seg_name = self.expect_ident()
          let seg_args : Array[Expr] = []
          if self.peek().kind == LParen {
            let _ = self.advance()
            if self.peek().kind != RParen {
              seg_args.push(self.parse_arg_expr())
              while self.peek().kind == Comma {
                let _ = self.advance()
                seg_args.push(self.parse_arg_expr())
              }
            }
            self.expect_kind(RParen, "')'")
          }
          segments.push((seg_name, seg_args))
        }
        QualifiedCall(segments)
      } else if has_parens {
        Call(name, inst_args)
      } else {
        Ident(name)
      }
    }
    _ =>
      raise ParseError(
        "unexpected token \{@debug.to_string(tok.kind)} at line \{tok.line}:\{tok.col}",
      )
  }
}

///|
fn Parser::parse_brace(self : Parser) -> Expr raise TlaError {
  self.expect_kind(LBrace, "'{'")
  if self.peek().kind == RBrace {
    let _ = self.advance()
    return SetEnum([])
  }
  let saved = self.pos
  let filter_opt : Expr? = try {
    let pat = self.parse_bound_pat()
    if self.peek().kind == In {
      let _ = self.advance()
      let domain = self.parse_expr(0)
      if self.peek().kind == Colon {
        let _ = self.advance()
        let pred = self.parse_expr(0)
        self.expect_kind(RBrace, "'}'")
        Some(SetFilter(pat, domain, pred))
      } else {
        None
      }
    } else {
      None
    }
  } catch {
    _ => None
  }
  match filter_opt {
    Some(e) => return e
    None => self.pos = saved
  }

  let first = self.parse_expr(0)
  if self.peek().kind == Colon {
    let _ = self.advance()
    let groups = self.parse_bound_groups()
    self.expect_kind(RBrace, "'}'")
    return SetMap(first, groups)
  }

  let items : Array[Expr] = [first]
  while self.peek().kind == Comma {
    let _ = self.advance()
    items.push(self.parse_expr(0))
  }
  self.expect_kind(RBrace, "'}'")
  SetEnum(items)
}

///|
fn Parser::parse_bracket(self : Parser) -> Expr raise TlaError {
  self.expect_kind(LBracket, "'['")
  match (self.peek().kind, self.peek_at(1).kind) {
    (Ident(_), MapsTo) => {
      let fields : Array[(String, Expr)] = []
      while true {
        let fname = self.expect_ident()
        self.expect_kind(MapsTo, "'|->'")
        let val = self.parse_expr(0)
        fields.push((fname, val))
        if self.peek().kind == Comma {
          let _ = self.advance()
        } else {
          break
        }
      }
      self.expect_kind(RBracket, "']'")
      return RecordLit(fields)
    }
    (Ident(_), Colon) => {
      let fields : Array[(String, Expr)] = []
      while true {
        let fname = self.expect_ident()
        self.expect_kind(Colon, "':'")
        let dom = self.parse_expr(0)
        fields.push((fname, dom))
        if self.peek().kind == Comma {
          let _ = self.advance()
        } else {
          break
        }
      }
      self.expect_kind(RBracket, "']'")
      return RecordSet(fields)
    }
    _ => ()
  }

  let saved = self.pos
  let func_opt : Expr? = try {
    let groups = self.parse_bound_groups()
    if self.peek().kind == MapsTo {
      let _ = self.advance()
      let body = self.parse_expr(0)
      self.expect_kind(RBracket, "']'")
      Some(FuncDef(groups, body))
    } else {
      None
    }
  } catch {
    _ => None
  }
  match func_opt {
    Some(e) => return e
    None => self.pos = saved
  }

  let first = self.parse_expr(0)
  if self.is_kw("EXCEPT") {
    let _ = self.advance()
    let clauses : Array[ExceptClause] = []
    while true {
      self.expect_kind(Bang, "'!'")
      let path : Array[ExceptStep] = []
      while true {
        if self.peek().kind == LBracket {
          let _ = self.advance()
          let idxs : Array[Expr] = []
          idxs.push(self.parse_expr(0))
          while self.peek().kind == Comma {
            let _ = self.advance()
            idxs.push(self.parse_expr(0))
          }
          self.expect_kind(RBracket, "']'")
          path.push(Index(idxs))
        } else if self.peek().kind == Dot {
          let _ = self.advance()
          path.push(Field(self.expect_ident()))
        } else {
          break
        }
      }
      if path.is_empty() {
        let tok = self.peek()
        raise ParseError(
          "EXCEPT clause requires at least one ![idx] or !.field step at line \{tok.line}:\{tok.col}",
        )
      }
      self.expect_kind(Eq, "'='")
      let val = self.parse_expr(0)
      clauses.push({ path, value: val, })
      if self.peek().kind == Comma {
        let _ = self.advance()
      } else {
        break
      }
    }
    self.expect_kind(RBracket, "']'")
    return Except(first, clauses)
  }

  if self.peek().kind == Arrow {
    let _ = self.advance()
    let codomain = self.parse_expr(0)
    self.expect_kind(RBracket, "']'")
    return FuncSet(first, codomain)
  }

  self.expect_kind(RBracket, "']'")
  StutterAction(first, self.parse_action_subscript())
}

///|
fn Parser::parse_action_subscript(self : Parser) -> Expr raise TlaError {
  match self.peek().kind {
    Ident(s) if s.has_prefix("_") => {
      let _ = self.advance()
      if s == "_" {
        self.parse_atom()
      } else {
        Ident(self.qualified_subscript(s[1:].to_owned()))
      }
    }
    _ => {
      let tok = self.peek()
      raise ParseError(
        "expected action subscript '_vars' at line \{tok.line}:\{tok.col}",
      )
    }
  }
}

///|
fn Parser::qualified_subscript(
  self : Parser,
  first : String,
) -> String raise TlaError {
  let subscript = StringBuilder()
  subscript.write_string(first)
  while self.peek().kind == Bang {
    let _ = self.advance()
    subscript.write_char('!')
    subscript.write_string(self.expect_ident())
  }
  subscript.to_string()
}
