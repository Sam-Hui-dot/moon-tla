///|
fn pcal_slice(chars : Array[Char], start : Int32, end : Int32) -> String {
  let buffer = StringBuilder()
  for i = start; i < end; i = i + 1 {
    buffer.write_char(chars[i])
  }
  buffer.to_string()
}

///|
priv struct PcalScanner {
  chars : Array[Char]
  mut pos : Int32
  mut line : Int32
  mut column : Int32
}

///|
fn PcalScanner::peek(self : PcalScanner, offset : Int32) -> Char {
  self.chars.get(self.pos + offset).unwrap_or('\u0000')
}

///|
fn PcalScanner::take(self : PcalScanner) -> Unit {
  if self.peek(0) == '\n' {
    self.line += 1
    self.column = 1
  } else {
    self.column += 1
  }
  self.pos += 1
}

///|
fn PcalScanner::matches(self : PcalScanner, word : String) -> Bool {
  for i, ch in word {
    if self.peek(i) != ch {
      return false
    }
  }
  true
}

///|
fn PcalScanner::here(self : PcalScanner) -> PcalToken {
  {
    text: "",
    start: self.pos,
    end: self.pos,
    line: self.line,
    column: self.column,
    substitution: None,
  }
}

///|
fn PcalScanner::token(self : PcalScanner) -> PcalToken raise TlaError {
  let at = self.here()
  let ch = self.peek(0)
  if ch == '"' {
    self.take()
    while self.peek(0) != '"' {
      guard self.pos < self.chars.length() && self.peek(0) != '\n' else {
        raise pcal_error(at, "unterminated string")
      }
      if self.peek(0) == '\\' && self.pos + 1 < self.chars.length() {
        self.take()
      }
      self.take()
    }
    self.take()
  } else if is_ident_cont(ch) {
    self.take()
    while is_ident_cont(self.peek(0)) {
      self.take()
    }
  } else if ch == '\\' && is_ident_start(self.peek(1)) {
    self.take()
    while is_ident_cont(self.peek(0)) {
      self.take()
    }
  } else {
    let symbols = [
      "--algorithm", "--fair", "|->", "<=>", ":=", "||", "<<", ">>", "==", "=>",
      "/\\", "\\/", "<=", "=<", ">=", "/=", "..", "[]", "<>", "->", "<-", "~>", ":>",
      "@@",
    ]
    let mut length = 1
    for symbol in symbols {
      if self.matches(symbol) {
        length = symbol.length()
        break
      }
    }
    for i = 0; i < length; i = i + 1 {
      self.take()
    }
  }
  { ..at, text: pcal_slice(self.chars, at.start, self.pos), end: self.pos, }
}

///|
fn PcalScanner::skip_line(self : PcalScanner) -> Unit {
  while self.pos < self.chars.length() && self.peek(0) != '\n' {
    self.take()
  }
}

///|
fn pcal_space(ch : Char) -> Bool {
  ch == ' ' || ch == '\t' || ch == '\r' || ch == '\n'
}

///|
// Block comments can contain a prose introduction before the algorithm directive.
fn scan_pcal_source(source : String) -> PcalSource raise TlaError {
  let chars = source.to_array()
  let scan : PcalScanner = { chars, pos: 0, line: 1, column: 1, }
  let tokens : Array[PcalToken] = []
  let regions : Array[(Int32, Int32)] = []
  let names : Map[String, Bool] = Map([])
  let mut open_region = -1
  let mut depth = 0
  let mut comment_end = -1
  let mut active = false
  while scan.pos < chars.length() {
    // Skip stale generated text by line so an invalid old translation cannot
    // mask the end marker with an unmatched string or comment opener.
    if open_region >= 0 && !pcal_space(scan.peek(0)) && !scan.matches("\\*") {
      scan.skip_line()
    } else if scan.matches("(*") {
      depth += 1
      scan.take()
      scan.take()
    } else if depth > 0 && scan.matches("*)") {
      if depth == 1 && active {
        tokens.push(scan.here())
        comment_end = scan.pos + 2
        active = false
      }
      depth -= 1
      scan.take()
      scan.take()
    } else if (depth == 0 || (depth == 1 && active)) && scan.matches("\\*") {
      let before = scan.pos - scan.column + 1
      let comment = scan.pos
      scan.skip_line()
      if depth == 0 && pcal_slice(chars, before, comment).trim().is_empty() {
        let marker = pcal_slice(chars, comment + 2, scan.pos).trim(
          chars="* \t\r",
        )
        if marker.has_prefix("BEGIN TRANSLATION") {
          guard open_region < 0 else {
            raise pcal_error(scan.here(), "nested BEGIN TRANSLATION")
          }
          open_region = before
        } else if marker.has_prefix("END TRANSLATION") {
          guard open_region >= 0 else {
            raise pcal_error(
              scan.here(),
              "END TRANSLATION without a matching begin marker",
            )
          }
          regions.push(
            (
              open_region,
              if scan.pos < chars.length() {
                scan.pos + 1
              } else {
                scan.pos
              },
            ),
          )
          open_region = -1
        }
      }
    } else if depth == 1 &&
      !active &&
      (scan.matches("--algorithm") || scan.matches("--fair")) {
      guard tokens.is_empty() else {
        raise pcal_error(scan.here(), "multiple algorithm blocks in one source")
      }
      active = true
      tokens.push(scan.token())
    } else if depth == 1 && active && !pcal_space(scan.peek(0)) {
      tokens.push(scan.token())
    } else if depth == 0 &&
      open_region < 0 &&
      (is_ident_cont(scan.peek(0)) || scan.peek(0) == '"') {
      let token = scan.token()
      if is_ident_start(chars[token.start]) {
        names[token.text] = true
      }
    } else {
      scan.take()
    }
  }
  guard !active else {
    raise pcal_error(scan.here(), "unterminated algorithm comment")
  }
  guard open_region < 0 else {
    raise pcal_error(scan.here(), "missing END TRANSLATION marker")
  }
  { chars, tokens, comment_end, regions, names, }
}

///|
priv struct PcalParser {
  source : PcalSource
  mut pos : Int32
  mut c_syntax : Bool
}

///|
fn PcalParser::peek(self : PcalParser, offset : Int32) -> PcalToken {
  self.source.tokens
  .get(self.pos + offset)
  .unwrap_or(self.source.tokens[self.source.tokens.length() - 1])
}

///|
fn PcalParser::at(self : PcalParser, word : String) -> Bool {
  self.peek(0).text == word
}

///|
fn PcalParser::eat(self : PcalParser, word : String) -> Bool {
  if self.at(word) {
    self.pos += 1
    true
  } else {
    false
  }
}

///|
fn PcalParser::expect(self : PcalParser, word : String) -> Unit raise TlaError {
  guard self.eat(word) else {
    let token = self.peek(0)
    raise pcal_error(token, "expected '\{word}', found '\{token.text}'")
  }
}

///|
fn pcal_identifier(token : PcalToken) -> Bool {
  let chars = token.text.to_array()
  chars.all(is_ident_cont) && chars.any(is_ident_start)
}

///|
fn PcalParser::name(self : PcalParser) -> PcalToken raise TlaError {
  let token = self.peek(0)
  guard pcal_identifier(token) else {
    raise pcal_error(token, "expected an identifier, found '\{token.text}'")
  }
  self.pos += 1
  token
}

///|
fn pcal_close(text : String) -> String? {
  match text {
    "(" => Some(")")
    "[" => Some("]")
    "{" => Some("}")
    "<<" => Some(">>")
    _ => None
  }
}

///|
fn PcalParser::expression(
  self : PcalParser,
  stops : Array[String],
) -> PcalExpr raise TlaError {
  let start = self.peek(0)
  let tokens : PcalExpr = []
  let delimiters : Array[String] = []
  let mut let_depth = 0
  let mut binder_depth = 0
  while !self.at("") {
    let token = self.peek(0)
    let text = token.text
    if delimiters.is_empty() &&
      let_depth == 0 &&
      (text != "," || binder_depth == 0) &&
      stops.contains(text) {
      break
    }
    if [
        "assert", "await", "begin", "call", "end", "goto", "macro", "print", "procedure",
        "process", "return", "skip", "variable", "variables", "when", "with", "while",
      ].contains(text) {
      raise pcal_error(
        token,
        "unexpected PlusCal keyword '\{text}' in expression",
      )
    }
    match pcal_close(text) {
      Some(close) => delimiters.push(close)
      None =>
        match text {
          ")" | "]" | "}" | ">>" => {
            guard delimiters.pop() == Some(text) else {
              raise pcal_error(token, "unexpected '\{text}' in expression")
            }
          }
          "LET" if delimiters.is_empty() => let_depth += 1
          "IN" if delimiters.is_empty() => let_depth -= 1
          "\\A" | "\\E" | "CHOOSE" if delimiters.is_empty() => binder_depth += 1
          ":" if delimiters.is_empty() && binder_depth > 0 => binder_depth -= 1
          ":=" | "||" | ";" =>
            raise pcal_error(token, "unexpected '\{text}' in expression")
          _ => ()
        }
    }
    tokens.push(token)
    self.pos += 1
  }
  guard !tokens.is_empty() &&
    delimiters.is_empty() &&
    let_depth == 0 &&
    binder_depth == 0 else {
    raise pcal_error(start, "expected a complete TLA+ expression")
  }
  tokens
}

///|
fn PcalParser::declarations(
  self : PcalParser,
  stops : Array[String],
) -> Array[PcalDecl] raise TlaError {
  let declarations = []
  while true {
    declarations.push(self.declaration(stops))
    if !self.eat(",") {
      return declarations
    }
  }
  declarations
}

///|
fn PcalParser::declaration(
  self : PcalParser,
  stops : Array[String],
) -> PcalDecl raise TlaError {
  let name = self.name()
  let domain = self.eat("\\in")
  let value = if domain || self.eat("=") { self.expression(stops) } else { [] }
  { name, domain, value, }
}

///|
fn PcalParser::with_bindings(
  self : PcalParser,
) -> Array[PcalDecl] raise TlaError {
  let end = if self.c_syntax {
    self.expect("(")
    ")"
  } else {
    "do"
  }
  let bindings = []
  while true {
    let binding = self.declaration([",", ";", end])
    guard !binding.value.is_empty() else {
      raise pcal_error(binding.name, "with binding needs '=' or '\\in'")
    }
    bindings.push(binding)
    if self.eat(end) {
      return bindings
    }
    if !self.eat(",") {
      self.expect(";")
    }
    if self.eat(end) {
      return bindings
    }
  }
  bindings
}

///|
fn PcalParser::variables(self : PcalParser) -> Array[PcalDecl] raise TlaError {
  let locals = []
  while self.eat("variables") || self.eat("variable") {
    let stops = [
      ",", ";", "define", "macro", "procedure", "begin", "process", "fair", "variable",
      "variables", "end",
    ]
    while true {
      for decl in self.declarations(stops) {
        locals.push(decl)
      }
      if !self.eat(";") {
        if self.c_syntax {
          self.expect(";")
        }
        break
      }
      if !pcal_identifier(self.peek(0)) ||
        stops.contains(self.peek(0).text) ||
        !["=", "\\in", ",", ";"].contains(self.peek(1).text) {
        break
      }
    }
  }
  locals
}

///|
fn PcalParser::arguments(self : PcalParser) -> Array[PcalExpr] raise TlaError {
  self.expect("(")
  let args = []
  if !self.eat(")") {
    args.push(self.expression([",", ")"]))
    while self.eat(",") {
      args.push(self.expression([",", ")"]))
    }
    self.expect(")")
  }
  args
}

///|
fn PcalParser::sequence(
  self : PcalParser,
  ends : Array[String],
) -> Array[PcalLine] raise TlaError {
  let lines = []
  while !ends.contains(self.peek(0).text) {
    let line = self.statement(ends)
    lines.push(line)
    if !self.eat(";") && !ends.contains(self.peek(0).text) {
      match line.statement {
        Block(_) if self.c_syntax => ()
        _ => self.expect(";")
      }
    }
  }
  lines
}

///|
fn PcalParser::braced(self : PcalParser) -> Array[PcalLine] raise TlaError {
  self.expect("{")
  let body = self.sequence(["}"])
  self.expect("}")
  body
}

///|
fn PcalParser::branch_body(
  self : PcalParser,
  ends : Array[String],
) -> Array[PcalLine] raise TlaError {
  if self.c_syntax {
    if self.at("{") {
      self.braced()
    } else {
      [self.statement(ends)]
    }
  } else {
    self.sequence(ends)
  }
}

///|
fn PcalParser::finish(self : PcalParser, word : String) -> Unit raise TlaError {
  self.expect("end")
  self.expect(word)
}

///|
fn PcalParser::condition(
  self : PcalParser,
  stop : String,
) -> PcalExpr raise TlaError {
  if self.c_syntax {
    self.expect("(")
    let condition = self.expression([")"])
    self.expect(")")
    condition
  } else {
    let condition = self.expression([stop])
    self.expect(stop)
    condition
  }
}

///|
fn PcalParser::if_statement(
  self : PcalParser,
  ends : Array[String],
) -> PcalStmt raise TlaError {
  let condition = self.condition("then")
  let then_body = self.branch_body(ends)
  let else_body = if self.eat("elsif") {
    let at = self.peek(0)
    let statement = self.if_statement(ends)
    [
      {
        at,
        label: None,
        fairness: "",
        statement,
        end_line: self.peek(-1).line,
      },
    ]
  } else if self.eat("else") {
    self.branch_body(ends)
  } else {
    []
  }
  Branch(condition, then_body, else_body)
}

///|
fn PcalParser::assignment(
  self : PcalParser,
  stops : Array[String],
) -> PcalAssignment raise TlaError {
  let name = self.name()
  let fields = []
  while true {
    if self.eat("[") {
      let field = self.expression([",", "]"])
      if self.eat(",") {
        let tuple = [{ ..field[0], text: "<<", }]
        tuple.append(field)
        while true {
          tuple.push({ ..self.peek(0), text: ",", })
          tuple.append(self.expression([",", "]"]))
          if !self.eat(",") {
            break
          }
        }
        tuple.push({ ..self.peek(0), text: ">>", })
        fields.push(tuple)
      } else {
        fields.push(field)
      }
      self.expect("]")
    } else if self.eat(".") {
      let field = self.name()
      fields.push([{ ..field, text: "\"\{field.text}\"", }])
    } else {
      break
    }
  }
  self.expect(":=")
  { target: { name, fields, }, value: self.expression(stops), }
}

///|
fn PcalParser::statement(
  self : PcalParser,
  ends : Array[String],
) -> PcalLine raise TlaError {
  let at = self.peek(0)
  let label = if pcal_identifier(at) && self.peek(1).text == ":" {
    self.pos += 2
    Some(at)
  } else {
    None
  }
  let fairness = if label is Some(_) && (self.at("+") || self.at("-")) {
    let text = self.peek(0).text
    self.pos += 1
    text
  } else {
    ""
  }
  let token = self.peek(0)
  let stops = [";"]
  for stop in ends {
    stops.push(stop)
  }
  let statement = match token.text {
    "{" if self.c_syntax => Block(self.braced())
    "if" => {
      self.pos += 1
      if self.c_syntax {
        stops.push("else")
        stops.push("elsif")
        self.if_statement(stops)
      } else {
        let branch = self.if_statement(["elsif", "else", "end"])
        self.finish("if")
        branch
      }
    }
    "either" => {
      self.pos += 1
      let branch_ends = if self.c_syntax {
        stops.push("or")
        stops
      } else {
        ["or", "end"]
      }
      let branches = [self.branch_body(branch_ends)]
      self.expect("or")
      branches.push(self.branch_body(branch_ends))
      while self.eat("or") {
        branches.push(self.branch_body(branch_ends))
      }
      if !self.c_syntax {
        self.finish("either")
      }
      Either(branches)
    }
    "while" => {
      self.pos += 1
      let condition = self.condition("do")
      let body = self.branch_body(if self.c_syntax { stops } else { ["end"] })
      if !self.c_syntax {
        self.finish("while")
      }
      Loop(condition, body)
    }
    "with" => {
      self.pos += 1
      let declarations = self.with_bindings()
      let body = self.branch_body(if self.c_syntax { stops } else { ["end"] })
      if !self.c_syntax {
        self.finish("with")
      }
      Bind(declarations, body)
    }
    "skip" => {
      self.pos += 1
      Skip
    }
    "assert" | "await" | "when" | "print" => {
      self.pos += 1
      let expr = self.expression(stops)
      match token.text {
        "assert" => Assert(expr)
        "print" => Print(expr)
        _ => Await(expr)
      }
    }
    "goto" => {
      self.pos += 1
      Jump(self.name())
    }
    "call" => {
      self.pos += 1
      let name = self.name()
      Call(name, self.arguments())
    }
    "return" => {
      self.pos += 1
      Return
    }
    "break" | "continue" | "for" =>
      raise pcal_error(token, "unsupported statement '\{token.text}'")
    _ if pcal_identifier(token) =>
      if self.peek(1).text == "(" {
        let name = self.name()
        MacroCall(name, self.arguments())
      } else {
        stops.push("||")
        let assigns = [self.assignment(stops)]
        while self.eat("||") {
          assigns.push(self.assignment(stops))
        }
        Assign(assigns)
      }
    _ =>
      raise pcal_error(
        token,
        "unsupported or unexpected statement '\{token.text}'",
      )
  }
  { at, label, fairness, statement, end_line: self.peek(-1).line, }
}

///|
fn PcalParser::body(
  self : PcalParser,
  kind : String,
) -> Array[PcalLine] raise TlaError {
  if self.c_syntax {
    self.braced()
  } else {
    self.expect("begin")
    let body = self.sequence(["end"])
    self.finish(kind)
    body
  }
}

///|
fn PcalParser::routine(
  self : PcalParser,
  kind : String,
) -> PcalRoutine raise TlaError {
  let name = self.name()
  self.expect("(")
  let params = if self.at(")") { [] } else { self.declarations([",", ")"]) }
  self.expect(")")
  let locals = if kind == "procedure" { self.variables() } else { [] }
  let body = self.body(kind)
  let _ = self.eat(";")
  { name, params, locals, body, }
}

///|
fn PcalParser::definition(
  self : PcalParser,
  directive : PcalToken,
) -> String raise TlaError {
  let first = self.peek(0)
  let start = if self.c_syntax {
    self.expect("{")
    first.end
  } else {
    directive.end
  }
  let mut braces = 0
  while !self.at("") {
    let token = self.peek(0)
    if (self.c_syntax && braces == 0 && self.at("}")) ||
      (!self.c_syntax && self.at("end") && self.peek(1).text == "define") {
      let end = token.start
      if self.c_syntax {
        self.pos += 1
      } else {
        self.finish("define")
      }
      let _ = self.eat(";")
      return pcal_slice(self.source.chars, start, end)
    }
    if self.at("{") {
      braces += 1
    } else if self.at("}") {
      braces -= 1
    }
    self.pos += 1
  }
  raise pcal_error(first, "unterminated define block")
}

///|
fn parse_pcal(source : PcalSource) -> PcalAlgorithm raise TlaError {
  guard !source.tokens.is_empty() else {
    raise ParseError("PlusCal 1:1: no algorithm block found")
  }
  let p : PcalParser = { source, pos: 0, c_syntax: false, }
  let mut fair = p.eat("--fair")
  p.expect(if fair { "algorithm" } else { "--algorithm" })
  let name = p.name()
  p.c_syntax = p.eat("{")
  let globals = p.variables()
  let definitions = []
  let macros = []
  let procedures = []
  while !p.at("") {
    let directive = p.peek(0)
    if p.eat("define") {
      definitions.push(p.definition(directive))
    } else if p.eat("macro") {
      macros.push(p.routine("macro"))
    } else if p.eat("procedure") {
      procedures.push(p.routine("procedure"))
    } else {
      break
    }
  }
  let processes = []
  let mut body = []
  if p.at("process") ||
    (
      p.at("fair") &&
      (p.peek(1).text == "process" || p.peek(2).text == "process")
    ) {
    while p.at("process") || p.at("fair") {
      let fairness = if p.eat("fair") {
        if p.eat("+") {
          "+"
        } else {
          "weak"
        }
      } else {
        ""
      }
      p.expect("process")
      let parens = p.eat("(")
      let name = p.name()
      let domain = p.eat("\\in")
      if !domain {
        p.expect("=")
      }
      let ids = p.expression(
        if parens {
          [")"]
        } else {
          ["variables", "variable", "begin"]
        },
      )
      if parens {
        p.expect(")")
      }
      let locals = p.variables()
      let body = p.body("process")
      let _ = p.eat(";")
      processes.push({ name, domain, ids, fairness, locals, body, })
    }
    if !p.c_syntax {
      p.finish("algorithm")
    }
  } else {
    if p.eat("fair") {
      fair = true
      let _ = p.eat("+")
    }
    body = p.body("algorithm")
  }
  if p.c_syntax {
    p.expect("}")
  }
  let _ = p.eat(";")
  // A historical style puts explanatory prose after a complete C algorithm
  // in the same TLA+ comment. P-syntax has an explicit end marker as well.
  { name, fair, globals, definitions, macros, procedures, processes, body, }
}
