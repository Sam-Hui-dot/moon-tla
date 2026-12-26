///|
test "T19: GBA edge atoms keep concrete parallel VIEW targets and implicit stutters distinct" {
  let ctx = build_eval_ctx(
    parse_module("---- MODULE Edges ----\nVARIABLE x\n===="),
    default_config(),
  )
  let states : Array[StoredState] = [
    { vals: [Int(0L)], depth: 0, parent: -1, action: "Init", is_init: true, },
    { vals: [Int(1L)], depth: 1, parent: 0, action: "Move", is_init: false, },
  ]
  let adj = test_live_graph([[(1, "Move"), (1, "Move")], [(1, "Stay")]])
  let atom = LtlAtom::Predicate(
    StutterAction(Bin(Eq, NextVarSlot(0), IntLit(1L)), VarSlot(0)),
  )
  let targets : Map[(Int32, Int32), Array[TlaVal]] = Map([])
  targets[(0, 1)] = [Int(2L)]
  for view in [None, Some(targets)] {
    guard eval_ltl_atom(ctx, atom, states, adj, view, ["x"], "Edge")
      is OnEdge(rows) else {
      fail("expected an edge atom")
    }
    assert_eq(rows, [[true, view is None, true], [true, true]])
  }
}

///|
test "T19: only complete unguarded alternatives supply fairness, including duplicate endpoints" {
  let source =
    #|---- MODULE Alternatives ----
    #|VARIABLE x
    #|Stay == UNCHANGED x
    #|Move(p) == x = 0 /\ x' = p
    #|Blocked == x' = 2
    #|Next == Stay \/ (\E a \in {1} : Move(a)) \/ (x = 0 /\ x' = 1) \/ (x = 9 /\ Blocked)
    #|====
  let ctx = build_eval_ctx(parse_module(source), default_config())
  let step_expr = parse_expr_str("Move(b)")
  let locals = ctx.with_local("b", Int(1L)).locals
  let branches : FairBranches = {
    expected: [(step_expr, locals), (Ident("Blocked"), Empty)],
    ranges: Map([]),
    edges: [],
    current: 0,
  }
  let plan = prepare_search_actions(
    ctx,
    Ident("Next"),
    1,
    compile_guards=true,
    branches~,
  )
  assert_true(plan is Some(_))
  assert_eq(branches.ranges.get(0), Some((1, 2)))
  assert_eq(branches.ranges.get(1), None)
  let states : Array[StoredState] = [
    { vals: [Int(0L)], depth: 0, parent: -1, action: "Init", is_init: true, },
    { vals: [Int(1L)], depth: 1, parent: 0, action: "Move", is_init: false, },
  ]
  let graph = LiveGraph::new()
  for i, st in states {
    visit_search_actions(
      plan,
      ctx,
      st.vals,
      Ident("Next"),
      ["x"],
      (label, vals) => {
        branches.edges.push(branches.current)
        graph.append(i, if vals[0] == Int(0L) { 0 } else { 1 }, label)
        true
      },
      branches~,
    )
  }
  let clauses : Array[FairnessClause] = [
    {
      kind: Strong,
      vars_expr: VarSlot(0),
      action_expr: step_expr,
      bindings: [("b", Int(1L))],
    },
    {
      kind: Weak,
      vars_expr: VarSlot(0),
      action_expr: Ident("Blocked"),
      bindings: [],
    },
  ]
  let prepared = prepare_fairness(
    ctx,
    states,
    ["x"],
    SearchIndex::new(),
    empty_symmetry_spec(),
    None,
    graph,
    None,
    [],
    [],
    Ident("Next"),
    clauses,
    Some(branches),
  )
  assert_eq(prepared[0].enabled, [true, false])
  assert_eq(prepared[1].enabled, [true, true])
  assert_eq(Array::makei(4, i => prepared[0].took(i)), [
    false, true, true, false,
  ])
  for i in 0..<4 {
    assert_false(prepared[1].took(i))
  }
}

///|
test "T19: matching a rigid argument must also respect bindings used by helpers" {
  let ctx = build_eval_ctx(
    parse_module(
      (
        #|---- MODULE Bound ----
        #|VARIABLE x
        #|Hidden == other
        #|Step(p) == x = Hidden /\ x' = p
        #|====
      ),
    ),
    default_config(),
  )
  let lhs = ctx.with_local("other", Int(0L)).with_local("a", Int(1L))
  let rhs = ctx.with_local("other", Int(2L)).with_local("b", Int(1L))
  assert_false(
    same_fair_call(
      lhs,
      parse_expr_str("Step(a)"),
      parse_expr_str("Step(b)"),
      rhs.locals,
    ),
  )
}

///|
test "T19: projection checks every domain key, including missing fields and sequence domains" {
  let ctx = build_eval_ctx(
    parse_module(
      (
        #|---- MODULE Fields ----
        #|VARIABLE f
        #|Project == [k \in {"a","b"} |-> f[k].v]
        #|SeqProject == [k \in {1, 2} |-> f[k].v]
        #|====
      ),
    ),
    default_config(),
  )
  let a = TlaVal::Str("a")
  let b = TlaVal::Str("b")
  let v = TlaVal::Str("v")
  let row = TlaVal::Func([(v, Int(7L))])
  let field = ctx.lookup_op("Project").unwrap().body
  let seq = ctx.lookup_op("SeqProject").unwrap().body
  fn read(base : TlaVal, expr : Expr) -> TlaVal raise TlaError {
    eval_expr({ ..ctx, curr: Some([base]), }, expr)
  }
  assert_eq(
    read(Func([(a, row), (b, row)]), field),
    Func([(a, Int(7L)), (b, Int(7L))]),
  )
  assert_eq(read(Tuple([row, row]), seq), Tuple([Int(7L), Int(7L)]))
  for
    bad in [
      TlaVal::Func([(a, row), (Str("c"), row)]),
      Func([(a, row), (b, Tuple([]))]),
    ] {
    let result = Result::Ok(read(bad, field)) catch { e => Err(e) }
    assert_true(result is Err(EvalError(_)))
  }
}
