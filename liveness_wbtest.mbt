///|
test "iterative Tarjan preserves DFS order and restricts later runs to sparse seeds" {
  let n = 24000
  let adj = Array::makei(n, i => if i + 1 == n { [] } else { [(i + 1, "next")] })
  let search = SccSearch::new(n)
  let components = search.components(adj, Array::makei(n, i => i))
  assert_eq(components.length(), n)
  assert_eq(components[0], [n - 1])
  assert_eq(components[n - 1], [0])
  adj[n - 1].push((n - 2, "back"))
  assert_eq(search.components(adj, [0, n - 2, n - 1]), [[0], [n - 1, n - 2]])
}

///|
test "fairness edge lookup handles sparse and high-fanout rows" {
  let targets = Array::makei(40, i => i * 2)
  let edges : PreparedFairness = {
    kind: Strong,
    enabled: [true, true, false],
    taken_edges: [Some(targets), Some([5]), None],
    view_taken_edges: None,
    view_taken_ordinals: None,
  }
  assert_true(edges.took(0, 0))
  assert_true(edges.took(0, 78))
  assert_false(edges.took(0, 79))
  assert_false(edges.took(0, 1))
  assert_true(edges.took(1, 5))
  assert_false(edges.took(2, 5))
}

///|
test "fairness remains enabled when an action constraint excludes its successor" {
  let source =
    #|---- MODULE ConstrainedFairness ----
    #|VARIABLE x
    #|Init == x = 0
    #|Stay == UNCHANGED x
    #|Change == x = 0 /\ x' = 1
    #|Next == Stay \/ Change
    #|Spec == Init /\ [][Next]_x /\ WF_x(Change)
    #|ForbidChange == UNCHANGED x
    #|Reach == <>(x = 1)
    #|====
  let config = "SPECIFICATION Spec\nPROPERTY Reach\nACTION_CONSTRAINT ForbidChange"
  let result = check_spec_sources(source, config)
  assert_eq(result.status, Ok)
  assert_eq(result.distinct_states, 1)
}

///|
test "action property reports the violating edge of a diamond" {
  let source =
    #|---- MODULE Diamond ----
    #|VARIABLE x
    #|Init == x = 0
    #|Left == x = 0 /\ x' = 1
    #|Right == x = 0 /\ x' = 2
    #|LeftJoin == x = 1 /\ x' = 3
    #|RightJoin == x = 2 /\ x' = 3
    #|Stay == x = 3 /\ UNCHANGED x
    #|Next == Left \/ Right \/ LeftJoin \/ RightJoin \/ Stay
    #|Property == [][~RightJoin]_x
    #|====
  let result = check_spec_sources(
    source, "INIT Init\nNEXT Next\nPROPERTY Property",
  )
  assert_eq(result.status, LivenessViolation("Property"))
  assert_eq(result.trace.map(step => step.values[0]), [
    Int(0L),
    Int(2L),
    Int(3L),
  ])
  assert_eq(result.trace[2].action, "RightJoin")
}

///|
test "weak fairness witness visits a disabled waypoint for each untaken action" {
  let adj = [
    [(1, "short"), (2, "detour"), (3, "other")],
    [(0, "back")],
    [(0, "return")],
    [(0, "return")],
  ]
  let fairness : Array[PreparedFairness] = [
    {
      kind: Weak,
      enabled: [true, true, false, true],
      taken_edges: [None, None, None, None],
      view_taken_edges: None,
      view_taken_ordinals: None,
    },
    {
      kind: Weak,
      enabled: [true, true, true, false],
      taken_edges: [None, None, None, None],
      view_taken_edges: None,
      view_taken_ordinals: None,
    },
  ]
  let comps = find_fair_sccs(4, adj, [true, true, true, true], fairness)
  assert_eq(comps.length(), 1)
  let cycle = find_fair_cycle_in_scc(
    4,
    adj,
    comps[0],
    [true, true, true, true],
    0,
    fairness,
  )
  assert_true(cycle.contains((2, "detour")))
  assert_true(cycle.contains((3, "other")))
  assert_eq(cycle.last(), Some((0, "return")))
}

///|
test "nested temporal operands use GBA in specialized liveness patterns" {
  let source =
    #|---- MODULE NestedPatterns ----
    #|VARIABLE x
    #|Init == x = 0
    #|Next == UNCHANGED x
    #|Never == <>(x = 1)
    #|AlwaysZero == [](x = 0)
    #|PersistenceImpliesRecurrence == <>[]AlwaysZero => []<>Never
    #|TriggeredStability == [](AlwaysZero => <>[]Never)
    #|Stability == <>[]Never
    #|Recurrence == []<>Never
    #|TriggeredEventually == [](AlwaysZero => <>Never)
    #|LeadsTo == AlwaysZero ~> Never
    #|Holds == []<>AlwaysZero
    #|====
  let cfg = "INIT Init\nNEXT Next\nPROPERTY "
  for
    name in [
      "PersistenceImpliesRecurrence", "TriggeredStability", "Stability", "Recurrence",
      "TriggeredEventually", "LeadsTo",
    ] {
    let result = check_spec_sources(source, cfg + name)
    assert_eq(result.status, LivenessViolation(name))
    assert_true(result.lasso_loop_start is Some(_))
  }
  assert_eq(check_spec_sources(source, cfg + "Holds").status, Ok)
}

///|
test "VIEW singleton self-loop can take weak and strong fair actions" {
  let source =
    #|---- MODULE ViewFairness ----
    #|EXTENDS Integers
    #|VARIABLE x
    #|Init == x = 0
    #|Advance == x' = x + 2
    #|Next == Advance
    #|WeakSpec == Init /\ [][Next]_x /\ WF_x(Advance)
    #|StrongSpec == Init /\ [][Next]_x /\ SF_x(Advance)
    #|Project == 0
    #|Reach == <>(x = 1)
    #|====
  for spec in ["WeakSpec", "StrongSpec"] {
    let cfg = "SPECIFICATION \{spec}\nVIEW Project\nPROPERTY Reach"
    let result = check_spec_sources(source, cfg)
    assert_eq(result.distinct_states, 1)
    assert_eq(result.status, LivenessViolation("Reach"))
    assert_eq(result.lasso_loop_start, Some(1))
    assert_eq(result.trace[1].action, "Advance")
  }
}

///|
test "GBA cannot discharge fairness with an implicit VIEW stutter" {
  let ctx = build_eval_ctx(
    parse_module("---- MODULE Product ----\nVARIABLE x\n===="),
    default_config(),
  )
  let states : Array[StoredState] = [
    { vals: [Int(0L)], depth: 0, parent: -1, action: "Init", is_init: true, },
    { vals: [Int(1L)], depth: 1, parent: 0, action: "Exit", is_init: false, },
  ]
  let adj = [[(1, "Exit")], [(1, "Stay")]]
  let expr = parse_expr_str("~[]<>(x = 0)")
  for kind in [Weak, Strong] {
    let fairness : Array[PreparedFairness] = [
      {
        kind,
        enabled: [true, false],
        taken_edges: [Some([0]), None],
        view_taken_edges: None,
        view_taken_ordinals: None,
      },
    ]
    assert_true(
      check_general_ltl_gba(
        ctx,
        ["x"],
        states,
        adj,
        [0],
        "Property",
        expr,
        fairness,
      )
      is None,
    )
  }
}

///|
test "VIEW lasso labels the concrete fairness action instead of the parallel stay edge" {
  let source =
    #|---- MODULE ParallelView ----
    #|EXTENDS Integers
    #|VARIABLE x
    #|Init == x = 0
    #|Stay == UNCHANGED x
    #|Advance == x' = 2 - x
    #|Next == Stay \/ Advance
    #|Spec == Init /\ [][Next]_x /\ WF_x(Advance)
    #|Project == 0
    #|Reach == <>(x = 1)
    #|NestedReach == ~[]<>(x # 1)
    #|====
  for property in ["Reach", "NestedReach"] {
    let result = check_spec_sources(
      source,
      "SPECIFICATION Spec\nVIEW Project\nPROPERTY " + property,
    )
    assert_eq(result.status, LivenessViolation(property))
    assert_true(result.trace.iter().any(step => step.action == "Advance"))
  }
}

///|
test "GBA expands a temporal operator call with a state-dependent argument" {
  let source =
    #|---- MODULE TemporalCall ----
    #|EXTENDS Integers
    #|VARIABLE x
    #|Init == x = 0
    #|Next == (x = 0 /\ x' = 1) \/ (x = 1 /\ UNCHANGED x)
    #|Spec == Init /\ [][Next]_x /\ WF_x(Next)
    #|SettlesAt(v) == <>[](x = v)
    #|StateArg == []<>SettlesAt(x)
    #|Holds == []<>SettlesAt(1)
    #|Fails == []<>SettlesAt(0)
    #|====
  let cfg = "SPECIFICATION Spec\nPROPERTY "
  assert_eq(check_spec_sources(source, cfg + "Holds").status, Ok)
  assert_eq(check_spec_sources(source, cfg + "StateArg").status, Ok)
  assert_eq(
    check_spec_sources(source, cfg + "Fails").status,
    LivenessViolation("Fails"),
  )
}

///|
test "GBA preserves distinct scopes in nested bounded temporal quantifiers" {
  let source =
    #|---- MODULE TemporalQuantifiers ----
    #|VARIABLE x
    #|Init == x = 0
    #|Next == UNCHANGED x
    #|Holds == [](\E i \in {0, 1} : <>(x = i))
    #|Fails == [](\A i \in {0, 1} : <>(x = i))
    #|====
  let cfg = "INIT Init\nNEXT Next\nPROPERTY "
  assert_eq(check_spec_sources(source, cfg + "Holds").status, Ok)
  assert_eq(
    check_spec_sources(source, cfg + "Fails").status,
    LivenessViolation("Fails"),
  )
}

///|
test "GBA resolves nested LET-bound temporal operators and predicates" {
  let source =
    #|---- MODULE TemporalLet ----
    #|VARIABLE x
    #|Init == x = 0
    #|Next == UNCHANGED x
    #|Holds == LET StateZero == x = 0
    #|             Local == []StateZero
    #|         IN []<>Local
    #|Fails == LET StateOne == x = 1
    #|             Local == []StateOne
    #|         IN []<>Local
    #|====
  let cfg = "INIT Init\nNEXT Next\nPROPERTY "
  assert_eq(check_spec_sources(source, cfg + "Holds").status, Ok)
  assert_eq(
    check_spec_sources(source, cfg + "Fails").status,
    LivenessViolation("Fails"),
  )
}
