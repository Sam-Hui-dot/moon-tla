///|
fn pcal_mentions_at(expr : PcalExpr) -> Bool {
  expr.any(token => {
    token.text == "@" ||
    (token.substitution is Some(value) && pcal_mentions_at(value))
  })
}

///|
// Preserve relative indentation of TLA+ conjunction and disjunction lists. A
// parenthesized multiline expression starts on its own line so its original
// columns remain meaningful inside any generated action.
fn pcal_render(expr : PcalExpr, names : Map[String, String]) -> String {
  if expr.is_empty() {
    return "defaultInitValue"
  }
  let first = expr[0]
  let multiline = expr[expr.length() - 1].line > first.line
  let buffer = StringBuilder()
  buffer.write_char('(')
  let mut previous = first
  for i, token in expr {
    if multiline && (i == 0 || token.line > previous.line) {
      buffer.write_char('\n')
      for n = 0; n < token.column + 1; n = n + 1 {
        buffer.write_char(' ')
      }
    } else if i > 0 && token.start != previous.end {
      buffer.write_char(' ')
    }
    let field = i > 0 && (previous.text == "." || previous.text == "!")
    let record_key = i + 1 < expr.length() &&
      expr[i + 1].text == "|->" &&
      i > 0 &&
      (previous.text == "[" || previous.text == ",")
    let operator = i + 1 < expr.length() && expr[i + 1].text == "=="
    buffer.write_string(
      if field || record_key || operator {
        token.text
      } else if token.substitution is Some(value) {
        pcal_render(value, names)
      } else {
        names.get(token.text).unwrap_or(token.text)
      },
    )
    previous = token
  }
  if multiline {
    buffer.write_string("\n  ")
  }
  buffer.write_char(')')
  buffer.to_string()
}

///|
fn pcal_constant_true(expr : PcalExpr) -> Bool {
  expr.length() == 1 && expr[0].text == "TRUE"
}

///|
fn pcal_default_names() -> Map[String, String] {
  Map([])
}

///|
fn pcal_plain(expr : PcalExpr) -> String {
  pcal_render(expr, pcal_default_names())
}

///|
fn pcal_substitute(expr : PcalExpr, args : Map[String, PcalExpr]) -> PcalExpr {
  expr.mapi((i, token) => {
    let field = i > 0 && (expr[i - 1].text == "." || expr[i - 1].text == "!")
    match args.get(token.text) {
      Some(value) if !field => { ..token, substitution: Some(value), }
      _ => token
    }
  })
}

///|
fn pcal_macro_target(
  target : PcalTarget,
  args : Map[String, PcalExpr],
) -> PcalTarget raise TlaError {
  let fields = target.fields.map(field => pcal_substitute(field, args))
  match args.get(target.name.text) {
    None => { ..target, fields, }
    Some(expr) => {
      guard !expr.is_empty() && pcal_identifier(expr[0]) else {
        raise pcal_error(
          target.name,
          "macro assignment argument must name a variable or component",
        )
      }
      let tokens = pcal_macro_lvalue(expr)
      tokens.push({ ..target.name, text: ":=", })
      tokens.push({ ..target.name, text: "TRUE", })
      tokens.push({ ..target.name, text: "", })
      let source : PcalSource = {
        chars: [],
        tokens,
        comment_end: -1,
        regions: [],
        names: Map([]),
      }
      let parser : PcalParser = { source, pos: 0, c_syntax: false, }
      let base = parser.assignment([]).target
      for field in fields {
        base.fields.push(field)
      }
      base
    }
  }
}

///|
fn pcal_macro_lvalue(expr : PcalExpr) -> PcalExpr {
  if expr[0].substitution is Some(base) {
    let tokens = pcal_macro_lvalue(base)
    for i = 1; i < expr.length(); i = i + 1 {
      tokens.push(expr[i])
    }
    tokens
  } else {
    expr.copy()
  }
}

///|
fn pcal_expand_macros(
  body : Array[PcalLine],
  macros : Map[String, PcalRoutine],
  args : Map[String, PcalExpr],
  expansion : Array[String],
) -> Array[PcalLine] raise TlaError {
  let lines = []
  fn expand(body : Array[PcalLine]) -> Array[PcalLine] raise TlaError {
    pcal_expand_macros(body, macros, args, expansion)
  }
  for line in body {
    let statement = match line.statement {
      MacroCall(name, values) => {
        guard macros.get(name.text) is Some(macro_) else {
          raise pcal_error(name, "undefined macro '\{name.text}'")
        }
        guard !expansion.contains(name.text) else {
          raise pcal_error(name, "recursive macro '\{name.text}'")
        }
        guard values.length() == macro_.params.length() else {
          raise pcal_error(
            name,
            "wrong number of arguments to macro '\{name.text}'",
          )
        }
        let bindings = Map([])
        for i, param in macro_.params {
          let value = values[i]
          bindings[param.name.text] = if value.length() == 1 &&
            args.get(value[0].text) is Some(original) {
            original
          } else {
            pcal_substitute(value, args)
          }
        }
        expansion.push(name.text)
        let expanded = pcal_expand_macros(
          macro_.body,
          macros,
          bindings,
          expansion,
        )
        let _ = expansion.pop()
        Expansion(expanded)
      }
      Assign(assigns) => {
        let expanded = []
        for assignment in assigns {
          expanded.push({
            target: pcal_macro_target(assignment.target, args),
            value: pcal_substitute(assignment.value, args),
          })
        }
        Assign(expanded)
      }
      Await(expr) => Await(pcal_substitute(expr, args))
      Assert(expr) => Assert(pcal_substitute(expr, args))
      Print(expr) => Print(pcal_substitute(expr, args))
      Branch(condition_, left, right) =>
        Branch(pcal_substitute(condition_, args), expand(left), expand(right))
      Either(arms) => {
        let expanded = []
        for arm in arms {
          expanded.push(expand(arm))
        }
        Either(expanded)
      }
      Bind(decls, body) => {
        let scope = args.copy()
        let bindings = []
        for decl in decls {
          bindings.push({ ..decl, value: pcal_substitute(decl.value, scope), })
          scope.remove(decl.name.text)
        }
        Bind(bindings, pcal_expand_macros(body, macros, scope, expansion))
      }
      Loop(condition_, body) =>
        Loop(pcal_substitute(condition_, args), expand(body))
      Block(body) => Block(expand(body))
      Call(name, values) =>
        Call(name, values.map(value => pcal_substitute(value, args)))
      _ => line.statement
    }
    lines.push({ ..line, statement, })
  }
  lines
}
