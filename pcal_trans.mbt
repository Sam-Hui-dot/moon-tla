///|
/// Coordinates in the original module, inclusive and one-based.
#derive(Debug, Eq, ToJson)
pub(all) struct PlusCalLocation {
  label : String
  process : String
  procedure : String?
  start_line : Int32
  end_line : Int32
}

///|
/// Generated TLA+ operator names and their PlusCal origins.
pub struct PlusCalSourceMap {
  labels : Map[String, PlusCalLocation]
  groups : Map[String, Bool]
}

///|
priv struct PcalVar {
  name : String
  indexed : Bool
}

///|
priv struct PcalOwner {
  name : PcalToken
  entry : Int32
  nodes : Array[Int32]
  labels : Map[String, Int32]
  scope : Map[String, PcalVar]
  params : Array[PcalVar]
  locals : Array[PcalVar]
  procedure : PcalRoutine?
  process : PcalProcess?
  calls : Map[String, Bool]
}

///|
priv struct PcalCompiler {
  graph : PcalGraph
  vars : Array[String]
  multi : Bool
  mut pc : Bool
  procedures : Map[String, PcalOwner]
  occupied : Map[String, Bool]
  symbols : Map[String, Bool]
  mut serial : Int32
  mut uses_default : Bool
}

///|
priv struct PcalAction {
  end_line : Ref[Int32]
  compiler : PcalCompiler
  owner : PcalOwner
  self_id : String
  bindings : Map[String, String]
  updates : Map[String, String]
  frames : Array[Map[String, String]]
}

///|
fn pcal_join(
  items : Array[String],
  separator : String,
  empty : String,
) -> String {
  if items.is_empty() {
    empty
  } else {
    items.join(separator)
  }
}

///|
fn pcal_and(items : Array[String]) -> String {
  pcal_join(items, " /\\ ", "TRUE")
}

///|
fn pcal_or(items : Array[String]) -> String {
  pcal_join(items, " \\/ ", "FALSE")
}

///|
fn PcalCompiler::fresh(self : PcalCompiler) -> String {
  while true {
    self.serial += 1
    let name = "pcalTmp\{self.serial}"
    if !self.symbols.contains(name) {
      return name
    }
  }
  abort("unreachable")
}

///|
fn PcalCompiler::variable(
  self : PcalCompiler,
  decl : PcalDecl,
  indexed : Bool,
) -> PcalVar {
  let name = if self.occupied.contains(decl.name.text) {
    self.fresh()
  } else {
    decl.name.text
  }
  self.occupied[name] = true
  self.vars.push(name)
  if decl.value.is_empty() {
    self.uses_default = true
  }
  { name, indexed, }
}

///|
fn PcalVar::read(self : PcalVar, id : String, value : String) -> String {
  if self.indexed {
    "\{value}[\{id}]"
  } else {
    value
  }
}

///|
fn PcalVar::write(self : PcalVar, id : String, value : String) -> String {
  if self.indexed {
    "[\{self.name} EXCEPT ![\{id}] = \{value}]"
  } else {
    value
  }
}

///|
fn PcalAction::names(
  self : PcalAction,
  scope : Map[String, PcalVar],
) -> Map[String, String] {
  let names = pcal_default_names()
  for source, v in scope {
    let value = self.updates.get(v.name).unwrap_or(v.name)
    names[source] = v.read(self.self_id, value)
  }
  if self.self_id != "" {
    names["self"] = self.self_id
  }
  for name, value in self.bindings {
    names[name] = value
  }
  names
}

///|
fn PcalAction::expr(self : PcalAction, expr : PcalExpr) -> String {
  pcal_render(expr, self.names(self.owner.scope))
}

///|
fn PcalAction::complete(self : PcalAction, pc : String) -> String {
  let conjuncts = []
  let unchanged = []
  for v in self.compiler.vars {
    if v == "pc" {
      let target = if self.compiler.multi {
        "[pc EXCEPT ![\{self.self_id}] = \{pc}]"
      } else {
        pc
      }
      conjuncts.push("pc' = \{target}")
    } else {
      match self.updates.get(v) {
        Some(value) => conjuncts.push("\{v}' = \{value}")
        None => unchanged.push(v)
      }
    }
  }
  if unchanged.length() == 1 {
    conjuncts.push("UNCHANGED \{unchanged[0]}")
  } else if !unchanged.is_empty() {
    conjuncts.push("UNCHANGED <<\{unchanged.join(", ")}>>")
  }
  pcal_and(conjuncts)
}

///|
fn PcalAction::assign(
  self : PcalAction,
  at : PcalToken,
  assigns : Array[PcalAssignment],
  next : Int32,
) -> String raise TlaError {
  let values : Map[String, String] = Map([])
  for assignment in assigns {
    let target = assignment.target
    let name = target.name.text
    guard !self.bindings.contains(name) && self.owner.scope.get(name) is Some(v) else {
      raise pcal_error(
        at,
        "assignment to undeclared or read-only variable '\{name}'",
      )
    }
    guard !self.updates.contains(v.name) else {
      raise pcal_error(
        at,
        "a label is required before assigning '\{name}' again",
      )
    }
    let rhs = self.expr(assignment.value)
    let indexes = target.fields.map(field => "[\{self.expr(field)}]")
    let path = (if v.indexed { "[\{self.self_id}]" } else { "" }) +
      indexes.join("")
    let value = if path == "" {
      rhs
    } else {
      let base = values.get(v.name).unwrap_or(v.name)
      // Each RHS sees the state before the parallel assignment, including
      // the old value denoted by @ in an indexed update.
      let value = if values.contains(v.name) &&
        pcal_mentions_at(assignment.value) {
        "[\{v.name} EXCEPT !\{path} = \{rhs}]\{path}"
      } else {
        rhs
      }
      "[\{base} EXCEPT !\{path} = \{value}]"
    }
    values[v.name] = value
  }
  let updates = self.updates.copy()
  let lets = []
  for name, value in values {
    let tmp = self.compiler.fresh()
    lets.push("\{tmp} == \{value}")
    updates[name] = tmp
  }
  let action = { ..self, updates, }
  let rest = action.emit(next, false)
  "(LET \{lets.join("\n     ")} IN (\{rest}))"
}

///|
fn PcalAction::destination(
  self : PcalAction,
  target : PcalToken,
) -> String raise TlaError {
  if target.text == "Done" {
    return "\"Done\""
  } else if self.owner.labels.get(target.text) is Some(index) {
    let label = self.compiler.graph.nodes[index].label.unwrap()
    return "\"\{label}\""
  } else {
    raise pcal_error(
      target,
      "undefined label '\{target.text}' in '\{self.owner.name.text}'",
    )
  }
}

///|
fn PcalAction::stack(self : PcalAction) -> String {
  if self.compiler.multi {
    "stack[\{self.self_id}]"
  } else {
    "stack"
  }
}

///|
fn PcalAction::with_stack(self : PcalAction, stack : String) -> Unit {
  self.updates["stack"] = if self.compiler.multi {
    "[stack EXCEPT ![\{self.self_id}] = \{stack}]"
  } else {
    stack
  }
}

///|
fn PcalAction::restore(
  self : PcalAction,
  old : String,
  at : PcalToken,
) -> Unit raise TlaError {
  for v in self.owner.params + self.owner.locals {
    guard !self.updates.contains(v.name) else {
      raise pcal_error(at, "a label is required before restoring '\{v.name}'")
    }
    self.updates[v.name] = v.write(self.self_id, "Head(\{old}).\{v.name}")
  }
}

///|
fn PcalAction::return_from(
  self : PcalAction,
  at : PcalToken,
) -> String raise TlaError {
  guard self.owner.procedure is Some(_) else {
    raise pcal_error(at, "return is only valid inside a procedure")
  }
  let stack = self.stack()
  let action = { ..self, updates: self.updates.copy(), }
  action.restore(stack, at)
  action.with_stack("Tail(\{stack})")
  action.complete("Head(\{stack}).pc")
}

///|
fn PcalAction::call(
  self : PcalAction,
  callee : PcalToken,
  arguments : Array[PcalExpr],
  successor : Int32,
) -> String raise TlaError {
  guard self.compiler.procedures.get(callee.text) is Some(owner) &&
    owner.procedure is Some(routine) else {
    raise pcal_error(callee, "undefined procedure '\{callee.text}'")
  }
  guard arguments.length() == owner.params.length() else {
    raise pcal_error(
      callee,
      "wrong number of arguments to procedure '\{callee.text}'",
    )
  }
  let action = { ..self, updates: self.updates.copy(), }
  let stack = self.stack()
  let mut tail = stack
  let next = self.compiler.graph.nodes[self.compiler.graph.after_bindings(
      successor,
    )]
  let return_pc = match next.label {
    Some(label) => "\"\{label}\""
    None =>
      match next.op {
        Stop(label) => "\"\{label}\""
        Step(Jump(target), _) => {
          self.end_line.val = self.end_line.val.max(next.end_line)
          self.destination(target)
        }
        Step(Return, _) if self.owner.procedure is Some(_) => {
          self.end_line.val = self.end_line.val.max(next.end_line)
          action.restore(stack, callee)
          tail = "Tail(\{stack})"
          "Head(\{stack}).pc"
        }
        _ =>
          raise pcal_error(
            next.at,
            "a procedure call needs a labeled continuation",
          )
      }
  }
  let fields = ["procedure |-> \"\{routine.name.text}\"", "pc |-> \{return_pc}"]
  let param_names = pcal_default_names()
  let lets = []
  for i, v in owner.params + owner.locals {
    guard !self.updates.contains(v.name) else {
      raise pcal_error(
        callee,
        "a label is required before calling a procedure that sets '\{v.name}'",
      )
    }
    let old_value = action.updates.get(v.name).unwrap_or(v.name)
    fields.push("\{v.name} |-> \{v.read(self.self_id, old_value)}")
    let (decl, expr) = if i < owner.params.length() {
      (routine.params[i], self.expr(arguments[i]))
    } else {
      let decl = routine.locals[i - owner.params.length()]
      let names = self.names(owner.scope)
      for key, value in param_names {
        names[key] = value
      }
      (decl, pcal_render(decl.value, names))
    }
    let tmp = self.compiler.fresh()
    lets.push("\{tmp} == \{expr}")
    param_names[decl.name.text] = tmp
    action.updates[v.name] = v.write(self.self_id, tmp)
  }
  action.with_stack("<<[\{fields.join(", ")}]>> \\o \{tail}")
  let entry = self.compiler.graph.nodes[owner.entry].label.unwrap()
  let rest = action.complete("\"\{entry}\"")
  if lets.is_empty() {
    rest
  } else {
    "(LET \{lets.join("\n     ")} IN (\{rest}))"
  }
}

///|
fn PcalAction::bind(
  self : PcalAction,
  declarations : Array[PcalDecl],
  index : Int32,
  next : Int32,
) -> String raise TlaError {
  if index == declarations.length() {
    return self.emit(next, false)
  }
  let decl = declarations[index]
  let value = self.expr(decl.value)
  let name = self.compiler.fresh()
  let bindings = self.bindings.copy()
  bindings[decl.name.text] = name
  let action = { ..self, bindings, }
  let rest = action.bind(declarations, index + 1, next)
  if decl.domain {
    "(\\E \{name} \\in \{value} : \{rest})"
  } else {
    "(LET \{name} == \{value} IN (\{rest}))"
  }
}

///|
fn PcalAction::emit(
  self : PcalAction,
  index : Int32,
  entry : Bool,
) -> String raise TlaError {
  let node = self.compiler.graph.nodes[index]
  if !entry && node.label is Some(label) {
    return self.complete("\"\{label}\"")
  }
  self.end_line.val = self.end_line.val.max(node.end_line)
  match node.op {
    Stop(label) => self.complete("\"\{label}\"")
    Test(condition_, yes, _, true) if pcal_constant_true(condition_) =>
      self.emit(yes, false)
    Test(condition_, yes, no, _) => {
      let condition = self.expr(condition_)
      let then_action = self.emit(yes, false)
      let else_action = self.emit(no, false)
      "(IF \{condition} THEN (\{then_action}) ELSE (\{else_action}))"
    }
    Choose(branches) => {
      let arms = []
      for branch in branches {
        arms.push("(\{self.emit(branch, false)})")
      }
      "(\{pcal_or(arms)})"
    }
    Enter(decls, next) => {
      let frames = self.frames.copy()
      frames.push(self.bindings)
      let action = { ..self, frames, }
      action.bind(decls, 0, next)
    }
    Leave(next) => {
      let frames = self.frames.copy()
      let action = { ..self, frames, bindings: frames.pop().unwrap(), }
      action.emit(next, false)
    }
    Step(statement, next) =>
      match statement {
        Assign(assignments) => self.assign(node.at, assignments, next)
        Skip => self.emit(next, false)
        Await(expr) => "\{self.expr(expr)} /\\ (\{self.emit(next, false)})"
        Assert(expr) =>
          "Assert(\{self.expr(expr)}, \"PlusCal assertion at \{node.at.line}:\{node.at.column}\") /\\ (\{self.emit(next, false)})"
        Print(expr) =>
          "PrintT(\{self.expr(expr)}) /\\ (\{self.emit(next, false)})"
        Jump(target) => self.complete(self.destination(target))
        Call(target, arguments) => self.call(target, arguments, next)
        Return => self.return_from(node.at)
        _ => abort("compound PlusCal statement in an atomic node")
      }
  }
}

///|
fn PcalCompiler::owner(
  self : PcalCompiler,
  globals : Map[String, PcalVar],
  name : PcalToken,
  params : Array[PcalDecl],
  locals : Array[PcalDecl],
  body : Array[PcalLine],
  process : PcalProcess?,
  procedure : PcalRoutine?,
) -> PcalOwner raise TlaError {
  let scope = globals.copy()
  let indexed = process is Some({ domain: true, .. }) ||
    (self.multi && procedure is Some(_))
  let param_vars = []
  let local_vars = []
  let seen : Map[String, Bool] = Map([])
  for i, decl in params + locals {
    if process is Some(_) && globals.contains(decl.name.text) {
      raise pcal_error(
        decl.name,
        "process variable '\{decl.name.text}' redeclares a global",
      )
    }
    guard !seen.contains(decl.name.text) else {
      raise pcal_error(
        decl.name,
        "duplicate local variable '\{decl.name.text}'",
      )
    }
    seen[decl.name.text] = true
    let variable = self.variable(decl, indexed)
    if i < params.length() {
      param_vars.push(variable)
    } else {
      local_vars.push(variable)
    }
    scope[decl.name.text] = variable
  }
  let start = self.graph.nodes.length()
  let entry = self.graph.build(
    name,
    body,
    if procedure is Some(_) {
      "Error"
    } else {
      "Done"
    },
  )
  let nodes = []
  let calls : Map[String, Bool] = Map([])
  for index = start; index < self.graph.nodes.length(); index = index + 1 {
    let node = self.graph.nodes[index]
    if node.label is Some(_) {
      nodes.push(index)
    }
    if node.op is Step(Call(target, _), _) {
      calls[target.text] = true
    }
    if node.op is Step(Jump(target), _) && target.text != "Done" {
      guard self.graph.labels.contains(target.text) else {
        raise pcal_error(
          target,
          "undefined label '\{target.text}' in '\{name.text}'",
        )
      }
    }
    if node.op is Step(Return, _) && procedure is None {
      raise pcal_error(node.at, "return is only valid inside a procedure")
    }
  }
  nodes.sort_by((left, right) => self.graph.compare_source(left, right))
  {
    name,
    scope,
    params: param_vars,
    locals: local_vars,
    procedure,
    process,
    entry,
    nodes,
    labels: self.graph.labels.copy(),
    calls,
  }
}

///|
fn PcalCompiler::local_init(
  self : PcalCompiler,
  owner : PcalOwner,
  decls : Array[PcalDecl],
  domain : String,
  id : String,
  init : Array[String],
) -> Unit {
  let context : PcalAction = {
    end_line: { val: 0, },
    compiler: self,
    owner,
    self_id: id,
    bindings: pcal_default_names(),
    updates: pcal_default_names(),
    frames: [],
  }
  for i, decl in decls {
    let v = (owner.params + owner.locals)[i]
    let op = if decl.domain { "\\in" } else { "=" }
    let value = context.expr(decl.value)
    let rhs = if !v.indexed {
      value
    } else if decl.domain {
      let names = context.names(owner.scope)
      if decl.value.any(token => {
          names.get(token.text).unwrap_or("").contains("[\{id}]") ||
          token.text == "self"
        }) {
        // Enumerate over the union of the local domains, then restrict each
        // component to the choices belonging to its process.
        init.push(
          "\{v.name} \\in [\{domain} -> UNION {\{value} : \{id} \\in \{domain}}]",
        )
        init.push("(\\A \{id} \\in \{domain} : \{v.name}[\{id}] \\in \{value})")
        continue
      }
      "[\{domain} -> \{value}]"
    } else {
      "[\{id} \\in \{domain} |-> \{value}]"
    }
    init.push("\{v.name} \{op} \{rhs}")
  }
}

///|
fn pcal_owner_id(owner : PcalOwner, multi : Bool) -> String {
  match owner.process {
    Some(process) if !process.domain => pcal_plain(process.ids)
    _ => if multi { "self" } else { "" }
  }
}

///|
fn pcal_operator(name : String, id : String) -> String {
  if id == "" {
    name
  } else {
    "\{name}(\{id})"
  }
}

///|
fn PcalCompiler::labels(
  self : PcalCompiler,
  owner : PcalOwner,
  id : String,
  output : Array[String],
  origins : PlusCalSourceMap,
  process : String,
  original : Map[Int32, String],
) -> Array[String] raise TlaError {
  let actions = []
  let action : PcalAction = {
    end_line: { val: 0, },
    compiler: self,
    owner,
    self_id: id,
    bindings: pcal_default_names(),
    updates: pcal_default_names(),
    frames: [],
  }
  let formal = if id == "self" { "self" } else { "" }
  for index in owner.nodes {
    let label = self.graph.nodes[index].label.unwrap()
    let name = pcal_operator(label, formal)
    let node = self.graph.nodes[index]
    action.end_line.val = node.start_line
    let consequent = action.emit(index, true)
    origins.labels[label] = {
      label: original[index],
      process,
      procedure: owner.procedure.map(p => p.name.text),
      start_line: node.start_line,
      end_line: action.end_line.val,
    }
    if self.pc {
      let pc = if self.multi { "pc[\{id}]" } else { "pc" }
      output.push("\{name} == (\{pc} = \"\{label}\") /\\ (\{consequent})")
    } else {
      output.push("\{name} == \{consequent}")
    }
    actions.push(name)
  }
  actions
}

///|
fn PcalCompiler::fairness(
  self : PcalCompiler,
  owner : PcalOwner,
  action : String,
  id : String,
  mode : String,
  result : Array[String],
) -> Unit {
  let exclusions = []
  for index in owner.nodes {
    let node = self.graph.nodes[index]
    let label = node.label.unwrap()
    if node.fairness == "-" {
      exclusions.push("\"\{label}\"")
    } else if node.fairness == "+" && mode != "+" {
      let formal = if owner.procedure is Some(_) || id == "self" {
        id
      } else {
        ""
      }
      result.push("SF_vars(\{pcal_operator(label, formal)})")
    }
  }
  let kind = if mode == "+" { "SF" } else { "WF" }
  let guard_ = if exclusions.is_empty() {
    ""
  } else {
    "pc[\{id}] \\notin {\{exclusions.join(", ")}} /\\ "
  }
  result.push("\{kind}_vars(\{guard_}\{action})")
}

///|
fn PcalCompiler::called_by(
  self : PcalCompiler,
  owner : PcalOwner,
) -> Map[String, Bool] {
  let todo = []
  for name, _ in owner.calls {
    todo.push(name)
  }
  let found : Map[String, Bool] = Map([])
  for i = 0; i < todo.length(); i = i + 1 {
    let name = todo[i]
    if !found.contains(name) && self.procedures.get(name) is Some(procedure) {
      found[name] = true
      for callee, _ in procedure.calls {
        todo.push(callee)
      }
    }
  }
  found
}

///|
fn pcal_collect_symbols(
  body : Array[PcalLine],
  symbols : Map[String, Bool],
) -> Unit {
  for line in body {
    if line.label is Some(label) {
      symbols[label.text] = true
    }
    for child in pcal_children(line.statement) {
      pcal_collect_symbols(child, symbols)
    }
  }
}

///|
fn pcal_compile(
  source : PcalSource,
  algorithm : PcalAlgorithm,
  origins : PlusCalSourceMap,
) -> String raise TlaError {
  let multi = !algorithm.processes.is_empty()
  let graph : PcalGraph = {
    nodes: [],
    labels: Map([]),
    automatic: 0,
    add_labels: false,
  }
  let symbols = source.names.copy()
  for token in source.tokens {
    if pcal_identifier(token) {
      symbols[token.text] = true
    }
  }
  pcal_collect_symbols(algorithm.body, symbols)
  let compiler : PcalCompiler = {
    graph,
    vars: [],
    multi,
    pc: true,
    procedures: Map([]),
    occupied: Map([]),
    symbols,
    serial: 0,
    uses_default: false,
  }
  for
    name in [
      "pc", "stack", "vars", "Init", "Next", "Spec", "ProcSet", "Termination", "Terminating",
      "self", "defaultInitValue",
    ] {
    compiler.occupied[name] = true
  }
  let globals : Map[String, PcalVar] = Map([])
  let init = []
  for declaration in algorithm.globals {
    let name = declaration.name.text
    guard !compiler.occupied.contains(name) else {
      raise pcal_error(
        declaration.name,
        "duplicate or reserved global variable '\{name}'",
      )
    }
    let variable = compiler.variable(declaration, false)
    globals[name] = variable
    let op = if declaration.domain { "\\in" } else { "=" }
    init.push("\{name} \{op} \{pcal_plain(declaration.value)}")
  }
  compiler.vars.push("pc")
  let has_stack = !algorithm.procedures.is_empty()
  if has_stack {
    compiler.vars.push("stack")
  }
  let macros : Map[String, PcalRoutine] = Map([])
  for routine in algorithm.macros {
    guard !macros.contains(routine.name.text) else {
      raise pcal_error(routine.name, "duplicate macro '\{routine.name.text}'")
    }
    guard !pcal_has_labels(routine.body) &&
      !routine.params.any(param => !param.value.is_empty()) else {
      raise pcal_error(
        routine.name,
        "macro cannot declare labels or parameter initializers",
      )
    }
    macros[routine.name.text] = routine
  }
  let procedures = []
  let processes = []
  graph.add_labels = !multi &&
    !pcal_has_labels(algorithm.body) &&
    !algorithm.procedures.any(routine => pcal_has_labels(routine.body))
  for routine in algorithm.procedures {
    let name = routine.name.text
    guard !compiler.occupied.contains(name) && !macros.contains(name) else {
      raise pcal_error(
        routine.name,
        "duplicate or reserved procedure name '\{name}'",
      )
    }
    compiler.occupied[name] = true
    for decl in routine.params + routine.locals {
      guard !decl.domain else {
        raise pcal_error(
          decl.name,
          "procedure initializers must be deterministic",
        )
      }
    }
    let body = pcal_expand_macros(routine.body, macros, Map([]), [])
    let owner = compiler.owner(
      globals,
      routine.name,
      routine.params,
      routine.locals,
      body,
      None,
      Some(routine),
    )
    compiler.procedures[name] = owner
    procedures.push(owner)
  }
  for process in algorithm.processes {
    let name = process.name.text
    guard !compiler.occupied.contains(name) && !macros.contains(name) else {
      raise pcal_error(
        process.name,
        "duplicate or reserved process name '\{name}'",
      )
    }
    compiler.occupied[name] = true
    let body = pcal_expand_macros(process.body, macros, Map([]), [])
    processes.push(
      compiler.owner(
        globals,
        process.name,
        [],
        process.locals,
        body,
        Some(process),
        None,
      ),
    )
  }
  if !multi {
    let body = pcal_expand_macros(algorithm.body, macros, Map([]), [])
    let owner = compiler.owner(
      globals,
      algorithm.name,
      [],
      [],
      body,
      None,
      None,
    )
    processes.push(owner)
  }
  // With one unconditional loop per process, every reachable control
  // location is determined by the process identity.
  if !has_stack &&
    compiler.vars.length() > 1 &&
    processes.all(owner => {
      let body = match owner.process {
        Some(process) => process.body
        None => algorithm.body
      }
      body.length() == 1 &&
      owner.nodes.length() == 1 &&
      (body[0].statement is Loop(condition, _) && pcal_constant_true(condition)) &&
      graph.nodes[owner.entry].fairness == ""
    }) &&
    !graph.nodes.any(node => node.op is Step(Jump(_), _)) {
    compiler.pc = false
    let _ = compiler.vars.remove(algorithm.globals.length())
  }
  graph.number_labels()
  let original = Map([])
  for i, node in graph.nodes {
    if node.label is Some(label) {
      original[i] = label
    }
  }
  compiler.rename_labels(procedures + processes)
  compiler.validate_calls()
  let domains = algorithm.processes.map(process => {
    let value = pcal_plain(process.ids)
    if process.domain {
      value
    } else {
      "{\{value}}"
    }
  })
  let output = []
  if compiler.uses_default {
    output.push("CONSTANT defaultInitValue")
  }
  output.push("VARIABLES \{compiler.vars.join(", ")}")
  for definition in algorithm.definitions {
    output.push(definition)
  }
  output.push("vars == <<\{compiler.vars.join(", ")}>>")
  if multi {
    let proc_set = if domains.length() == 1 {
      domains[0]
    } else {
      "UNION {\{domains.join(", ")}}"
    }
    output.push("ProcSet == \{proc_set}")
  }
  if has_stack {
    init.push(
      if multi {
        "stack = [self \\in ProcSet |-> <<>>]"
      } else {
        "stack = <<>>"
      },
    )
  }
  for owner in procedures {
    let routine = owner.procedure.unwrap()
    compiler.local_init(
      owner,
      routine.params + routine.locals,
      "ProcSet",
      if multi {
        "self"
      } else {
        ""
      },
      init,
    )
  }
  if multi && compiler.pc {
    let mut choices = "\"Done\""
    for i = processes.length() - 1; i >= 0; i = i - 1 {
      let owner = processes[i]
      let label = graph.nodes[owner.entry].label.unwrap()
      choices = if i == processes.length() - 1 {
        "\"\{label}\""
      } else {
        "IF self \\in \{domains[i]} THEN \"\{label}\" ELSE \{choices}"
      }
    }
    init.push("pc = [self \\in ProcSet |-> \{choices}]")
  } else if compiler.pc {
    let label = graph.nodes[processes[0].entry].label.unwrap()
    init.push("pc = \"\{label}\"")
  }
  for i, owner in processes {
    if owner.process is Some(process) {
      compiler.local_init(
        owner,
        process.locals,
        domains[i],
        pcal_owner_id(owner, multi),
        init,
      )
    }
  }
  output.push("Init == \{pcal_and(init)}")
  let next = []
  for owner in procedures {
    let id = if multi { "self" } else { "" }
    let callers = processes.filter(p => {
      compiler.called_by(p).contains(owner.name.text)
    })
    let process = callers.map(p => p.name.text).join(", ")
    origins.groups[owner.name.text] = true
    let actions = compiler.labels(owner, id, output, origins, process, original)
    let name = pcal_operator(owner.name.text, id)
    output.push("\{name} == \{pcal_or(actions)}")
    next.push(if multi { "(\\E self \\in ProcSet : \{name})" } else { name })
  }
  let fairness = []
  for i, owner in processes {
    let id = pcal_owner_id(owner, multi)
    let actions = compiler.labels(
      owner,
      id,
      output,
      origins,
      owner.name.text,
      original,
    )
    if owner.process is Some(process) {
      origins.groups[owner.name.text] = true
      let name = pcal_operator(
        process.name.text,
        if process.domain {
          "self"
        } else {
          ""
        },
      )
      output.push("\{name} == \{pcal_or(actions)}")
      next.push(
        if process.domain {
          "(\\E self \\in \{domains[i]} : \{name})"
        } else {
          name
        },
      )
      if process.fairness != "" {
        let conditions = []
        compiler.fairness(owner, name, id, process.fairness, conditions)
        let called = compiler.called_by(owner)
        for procedure in procedures {
          if called.contains(procedure.name.text) {
            let call_name = pcal_operator(procedure.name.text, id)
            compiler.fairness(
              procedure,
              call_name,
              id,
              process.fairness,
              conditions,
            )
          }
        }
        let formula = pcal_and(conditions)
        fairness.push(
          if process.domain {
            "(\\A self \\in \{domains[i]} : \{formula})"
          } else {
            formula
          },
        )
      }
    } else {
      next.append(actions)
    }
  }
  if compiler.pc {
    let done = if multi {
      "(\\A self \\in ProcSet : pc[self] = \"Done\")"
    } else {
      "(pc = \"Done\")"
    }
    output.push("Terminating == \{done} /\\ UNCHANGED vars")
    output.push("Termination == <>\{done}")
    next.push("Terminating")
  }
  output.push("Next == \{pcal_or(next)}")
  let spec = ["Init", "[][Next]_vars"]
  if algorithm.fair {
    spec.push("WF_vars(Next)")
  }
  spec.append(fairness)
  output.push("Spec == \{pcal_and(spec)}")
  output.join("\n\n") + "\n"
}

///|
fn PcalCompiler::rename_labels(
  self : PcalCompiler,
  owners : Array[PcalOwner],
) -> Unit {
  let claimed = self.occupied.copy()
  let original : Map[String, Bool] = Map([])
  for node in self.graph.nodes {
    if node.label is Some(label) {
      original[label] = true
    }
  }
  // Source labels are local to a routine, while TLA+ action names share one
  // namespace. The last routine retains the original name, as in pcal.trans.
  for i = owners.length() - 1; i >= 0; i = i - 1 {
    for index in owners[i].nodes {
      let node = self.graph.nodes[index]
      let mut label = node.label.unwrap()
      if claimed.contains(label) {
        label = label + "_"
        while claimed.contains(label) || original.contains(label) {
          label = label + "_"
        }
        node.label = Some(label)
      }
      claimed[label] = true
    }
  }
}

///|
fn PcalCompiler::validate_calls(self : PcalCompiler) -> Unit raise TlaError {
  for node in self.graph.nodes {
    if node.op is Step(Call(target, arguments), _) {
      guard self.procedures.get(target.text) is Some(routine) else {
        raise pcal_error(target, "undefined procedure '\{target.text}'")
      }
      guard arguments.length() == routine.params.length() else {
        raise pcal_error(
          target,
          "wrong number of arguments to procedure '\{target.text}'",
        )
      }
    }
  }
}

///|
/// Translate the PlusCal algorithm in a complete TLA+ module, replacing an
/// existing translation region or inserting one after the algorithm comment.
pub fn translate_pluscal(source : String) -> String raise TlaError {
  translate_pluscal_mapped(source).0
}

///|
/// Return the translated module and its label map before source coordinates are lost.
pub fn translate_pluscal_mapped(
  source : String,
) -> (String, PlusCalSourceMap) raise TlaError {
  let origins = { labels: Map([]), groups: Map([]), }
  let module_ = scan_pcal_source(source)
  let algorithm = parse_pcal(module_)
  let generated = pcal_compile(module_, algorithm, origins)
  let (start, end) = match module_.regions.get(0) {
    Some((start, end)) if start >= module_.comment_end &&
      module_.regions.length() == 1 => (start, end)
    None => (module_.comment_end, module_.comment_end)
    _ =>
      raise pcal_error(
        algorithm.name,
        "expected one translation region after the algorithm",
      )
  }
  let before = pcal_slice(module_.chars, 0, start)
  let after = pcal_slice(module_.chars, end, module_.chars.length())
  let separator = if before.has_suffix("\n") { "" } else { "\n" }
  (
    "\{before}\{separator}\\* BEGIN TRANSLATION\n\{generated}\\* END TRANSLATION\n\{after}",
    origins,
  )
}

///|
/// Translate a PlusCal module in memory and check it using the supplied TLC config.
pub fn check_pluscal_spec(
  source : String,
  cfg : String,
  options~ : CheckOptions = check_options(),
) -> CheckResult raise TlaError {
  check_pluscal_with_translation(source, cfg, options~).0
}

///|
/// Check and retain the exact translation used for reporting.
pub fn check_pluscal_with_translation(
  source : String,
  cfg : String,
  options~ : CheckOptions = check_options(),
) -> (CheckResult, String) raise TlaError {
  let (translated, origins) = translate_pluscal_mapped(source)
  (check_translated_pluscal(translated, origins, cfg, options~), translated)
}

///|
/// Check a translation and label map returned by translate_pluscal_mapped.
pub fn check_translated_pluscal(
  translated : String,
  origins : PlusCalSourceMap,
  cfg : String,
  options~ : CheckOptions = check_options(),
) -> CheckResult raise TlaError {
  let config = parse_cfg(cfg)
  let config = if config.specification is None &&
    config.init is None &&
    config.next is None {
    { ..config, specification: Some("Spec"), }
  } else {
    config
  }
  check_module(load_source_modules(translated, []), config, options~, origins~)
}
