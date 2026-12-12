///|
priv enum PcalOp {
  Stop(String)
  Step(PcalStmt, Int32)
  Test(PcalExpr, Int32, Int32, Bool)
  Choose(Array[Int32])
  Enter(Array[PcalDecl], Int32)
  Leave(Int32)
}

///|
priv struct PcalNode {
  at : PcalToken
  // Outermost call first, then nested calls and the original statement.
  source_order : Array[Int32]
  mut start_line : Int32
  mut end_line : Int32
  mut label : String?
  mut fairness : String
  mut op : PcalOp
}

///|
priv struct PcalGraph {
  nodes : Array[PcalNode]
  labels : Map[String, Int32]
  mut automatic : Int32
  mut add_labels : Bool
}

///|
fn PcalGraph::node(self : PcalGraph, at : PcalToken, op : PcalOp) -> Int32 {
  let index = self.nodes.length()
  self.nodes.push({
    at,
    source_order: [at.start],
    start_line: at.line,
    end_line: at.line,
    label: None,
    fairness: "",
    op,
  })
  index
}

///|
fn PcalGraph::fresh_label(self : PcalGraph) -> String {
  self.automatic += 1
  "Lbl_\{self.automatic}"
}

///|
fn PcalGraph::label(
  self : PcalGraph,
  index : Int32,
  explicit : PcalToken?,
  fairness : String,
) -> Unit raise TlaError {
  let node = self.nodes[index]
  let label = match explicit {
    Some(token) => {
      guard token.text != "Done" && token.text != "Error" else {
        raise pcal_error(token, "'\{token.text}' is an implicit label")
      }
      token.text
    }
    None => {
      if node.label is Some(_) || node.op is Stop(_) {
        return
      }
      guard self.add_labels else {
        raise pcal_error(node.at, "statement requires a label")
      }
      self.fresh_label()
    }
  }
  guard node.label is None else {
    raise pcal_error(node.at, "two labels on the same statement")
  }
  guard !self.labels.contains(label) else {
    raise pcal_error(node.at, "duplicate label '\{label}'")
  }
  self.labels[label] = index
  node.label = Some(label)
  node.fairness = fairness
}

///|
fn pcal_children(stmt : PcalStmt) -> Array[Array[PcalLine]] {
  match stmt {
    Branch(_, left, right) => [left, right]
    Either(arms) => arms
    Bind(_, body) | Loop(_, body) | Block(body) | Expansion(body) => [body]
    _ => []
  }
}

///|
fn pcal_has_labels(body : Array[PcalLine]) -> Bool {
  body.any(line => {
    line.label is Some(_) || pcal_children(line.statement).any(pcal_has_labels)
  })
}

///|
fn pcal_splits(body : Array[PcalLine]) -> Bool {
  body.any(line => {
    line.label is Some(_) ||
    (match line.statement {
      Jump(_) | Call(_, _) | Return | Loop(_, _) => true
      _ => pcal_children(line.statement).any(pcal_splits)
    })
  })
}

///|
fn PcalGraph::after_bindings(self : PcalGraph, index : Int32) -> Int32 {
  let mut target = index
  while self.nodes[target].op is Leave(next) {
    target = next
  }
  target
}

///|
fn PcalGraph::sequence(
  self : PcalGraph,
  body : Array[PcalLine],
  tail : Int32,
  in_with : Bool,
) -> Int32 raise TlaError {
  let mut next = tail
  for i = body.length() - 1; i >= 0; i = i - 1 {
    let line = body[i]
    if in_with && (line.label is Some(_) || line.statement is Loop(_, _)) {
      raise pcal_error(
        line.at,
        "with body cannot contain a label or a while statement",
      )
    }
    // The continuation of a while can be part of its false branch. Other
    // compound statements with internal control transfers need a new step.
    let issue_boundary = match line.statement {
      Jump(_) | Return => i + 1 < body.length()
      Call(_, _) => {
        let target = self.nodes[self.after_bindings(next)]
        target.label is None &&
        !(target.op is Step(Return, _) ||
        target.op is Step(Jump(_), _) ||
        target.op is Stop(_))
      }
      Branch(_, left, right) =>
        i + 1 < body.length() && (pcal_splits(left) || pcal_splits(right))
      Either(arms) => i + 1 < body.length() && arms.any(pcal_splits)
      _ => false
    }
    if issue_boundary {
      if in_with && !(self.nodes[next].op is Stop(_)) {
        raise pcal_error(
          line.at,
          "a control transfer in with cannot require a new step",
        )
      }
      self.label(next, None, "")
    }
    let index = match line.statement {
      Block(lines) | Expansion(lines) => {
        let first = self.nodes.length()
        let head = self.sequence(lines, next, in_with)
        // Empty wrappers borrow their continuation. Only an explicit label
        // can extend that statement, and an exit is never a statement.
        if head == next {
          if line.label is None {
            continue
          }
          guard !(self.nodes[head].op is Stop(_)) else {
            raise pcal_error(
              line.at,
              "label on empty block has no following statement",
            )
          }
          self.nodes[head].start_line = line.at.line
        } else if line.statement is Expansion(_) {
          // Every step of a split macro belongs to its outermost call site.
          for j = first; j < self.nodes.length(); j = j + 1 {
            self.nodes[j].start_line = line.at.line
            self.nodes[j].end_line = line.end_line
            self.nodes[j].source_order.insert(0, line.at.start)
          }
        } else if line.label is Some(_) {
          let node = self.nodes[head]
          node.start_line = line.at.line
          if !pcal_splits(lines) {
            node.end_line = line.end_line
          }
        }
        self.label_statement(head, line)
        next = head
        continue
      }
      Branch(condition_, left, right) => {
        let yes = self.sequence(left, next, in_with)
        let no = self.sequence(right, next, in_with)
        self.node(line.at, Test(condition_, yes, no, false))
      }
      Either(arms) => {
        let choices = []
        for arm in arms {
          choices.push(self.sequence(arm, next, in_with))
        }
        self.node(line.at, Choose(choices))
      }
      Bind(bindings, lines) => {
        let leave = self.node(line.at, Leave(next))
        let enter = self.sequence(lines, leave, true)
        self.node(line.at, Enter(bindings, enter))
      }
      Loop(condition_, lines) => {
        let index = self.node(line.at, Stop("Error"))
        let yes = self.sequence(lines, index, in_with)
        self.nodes[index].op = Test(condition_, yes, next, true)
        index
      }
      statement => self.node(line.at, Step(statement, next))
    }
    let node = self.nodes[index]
    node.start_line = line.at.line
    // Compound statements with nested labels span multiple atomic actions.
    // Only charge their header and the nodes actually emitted for this step.
    node.end_line = if pcal_children(line.statement).any(pcal_splits) {
      match node.op {
        Test(condition, _, _, _) => condition.last().unwrap().line
        _ => line.at.line
      }
    } else {
      line.end_line
    }
    self.label_statement(index, line)
    next = index
  }
  next
}

///|
fn PcalGraph::label_statement(
  self : PcalGraph,
  index : Int32,
  line : PcalLine,
) -> Unit raise TlaError {
  if line.label is Some(_) || line.statement is Loop(_, _) {
    self.label(index, line.label, line.fairness)
  }
}

///|
fn PcalGraph::build(
  self : PcalGraph,
  at : PcalToken,
  body : Array[PcalLine],
  exit : String,
) -> Int32 raise TlaError {
  self.labels.clear()
  guard !body.is_empty() else {
    raise pcal_error(at, "empty process or procedure body")
  }
  let tail = self.node(at, Stop(exit))
  let body = if self.add_labels {
    self.split_assignments(body, Map([]), false)
  } else {
    body
  }
  let head = self.sequence(body, tail, false)
  guard head != tail else {
    raise pcal_error(at, "empty process or procedure body")
  }
  self.label(head, None, "")
  head
}

///|
fn pcal_writes(body : Array[PcalLine], into : Map[String, Bool]) -> Unit {
  for line in body {
    if line.statement is Assign(assignments) {
      for assignment in assignments {
        into[assignment.target.name.text] = true
      }
    }
    for child in pcal_children(line.statement) {
      pcal_writes(child, into)
    }
  }
}

///|
// Only a previously unlabeled sequential algorithm gets implicit labels.
// Track writes along each branch until the next label or mandatory boundary.
fn PcalGraph::split_assignments(
  self : PcalGraph,
  body : Array[PcalLine],
  writes : Map[String, Bool],
  in_with : Bool,
) -> Array[PcalLine] raise TlaError {
  let normalized = []
  for line in body {
    let mut label = line.label
    if label is Some(_) || line.statement is Loop(_, _) {
      writes.clear()
    }
    let assigned = Map([])
    match line.statement {
      Assign(_) | Bind(_, _) => pcal_writes([line], assigned)
      _ => ()
    }
    if assigned.iter().any(pair => writes.contains(pair.0)) {
      guard !in_with else {
        raise pcal_error(
          line.at,
          "multiple assignments to the same variable in with",
        )
      }
      label = Some({ ..line.at, text: self.fresh_label(), })
      writes.clear()
    }
    let statement = match line.statement {
      Branch(condition, yes, no) => {
        let seen_yes = writes.copy()
        let seen_no = writes.copy()
        let then_body = self.split_assignments(yes, seen_yes, in_with)
        let else_body = self.split_assignments(no, seen_no, in_with)
        for name, _ in seen_yes {
          writes[name] = true
        }
        for name, _ in seen_no {
          writes[name] = true
        }
        Branch(condition, then_body, else_body)
      }
      Either(arms) => {
        let branches = []
        let entry = writes.copy()
        for arm in arms {
          let seen = entry.copy()
          branches.push(self.split_assignments(arm, seen, in_with))
          for name, _ in seen {
            writes[name] = true
          }
        }
        Either(branches)
      }
      Bind(decls, body) =>
        Bind(decls, self.split_assignments(body, writes, true))
      Block(body) => Block(self.split_assignments(body, writes, in_with))
      Expansion(body) =>
        Expansion(self.split_assignments(body, writes, in_with))
      Loop(condition, body) =>
        Loop(condition, self.split_assignments(body, Map([]), in_with))
      _ => line.statement
    }
    if statement is Assign(_) {
      for name, _ in assigned {
        writes[name] = true
      }
    }
    if statement is Call(_, _) || statement is Return || statement is Jump(_) {
      writes.clear()
    }
    normalized.push({ ..line, label, statement, })
  }
  normalized
}

///|
fn PcalGraph::compare_source(
  self : PcalGraph,
  left : Int32,
  right : Int32,
) -> Int32 {
  let a = self.nodes[left].source_order
  let b = self.nodes[right].source_order
  // Array.compare orders by length first. Compare the call path lexically.
  for i in 0..<a.length().min(b.length()) {
    if a[i] != b[i] {
      return a[i].compare(b[i])
    }
  }
  a.length().compare(b.length())
}

///|
fn PcalGraph::number_labels(self : PcalGraph) -> Unit {
  if self.add_labels {
    let indices = []
    for index, node in self.nodes {
      if node.label is Some(_) {
        indices.push(index)
      }
    }
    indices.sort_by((left, right) => self.compare_source(left, right))
    self.automatic = 0
    for index in indices {
      let label = self.fresh_label()
      self.nodes[index].label = Some(label)
    }
  }
}
