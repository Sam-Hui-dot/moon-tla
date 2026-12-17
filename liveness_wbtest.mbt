///|
fn test_live_graph(rows : Array[Array[(Int32, String)]]) -> LiveGraph[String] {
  let graph = LiveGraph::new()
  for u, row in rows {
    for (v, action) in row {
      graph.append(u, v, action)
    }
  }
  graph
}

///|
test "iterative Tarjan preserves DFS order and restricts later runs to sparse seeds" {
  let n = 24000
  let adj = LiveGraph::new()
  for i in 0..<(n - 1) {
    adj.append(i, i + 1, "next")
  }
  let search = SccSearch::new(n)
  fn collect(allowed : Array[Int32]) -> Array[Array[Int32]] {
    let result = []
    search.visit_components(adj, allowed, comp => {
      result.push(comp.copy())
      true
    })
    result
  }
  let components = collect(Array::makei(n, i => i))
  assert_eq(components.length(), n)
  assert_eq(components[0], [n - 1])
  assert_eq(components[n - 1], [0])
  adj.append(n - 1, n - 2, "back")
  assert_eq(collect([0, n - 2, n - 1]), [[0], [n - 1, n - 2]])
}

///|
test "fairness edge bits distinguish neighbors and 32-bit word boundaries" {
  let fc = PreparedFairness::new(Strong, 3, 80)
  for k in [0, 31, 32, 78] {
    fc.mark(k)
  }
  for k in 0..<80 {
    assert_eq(fc.took(k), [0, 31, 32, 78].contains(k))
  }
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
  let adj = test_live_graph([
    [(1, "short"), (2, "detour"), (3, "other")],
    [(0, "back")],
    [(0, "return")],
    [(0, "return")],
  ])
  let fairness : Array[PreparedFairness] = [
    { kind: Weak, enabled: [true, true, false, true], taken: [0U], },
    { kind: Weak, enabled: [true, true, true, false], taken: [0U], },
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
  let adj = test_live_graph([[(1, "Exit")], [(1, "Stay")]])
  let expr = parse_expr_str("~[]<>(x = 0)")
  for kind in [Weak, Strong] {
    let fairness : Array[PreparedFairness] = [
      // Ordinal zero leaves the component. A synthetic stutter cannot
      // claim its bit, even when that is the only marked outgoing edge.
      { kind, enabled: [true, false], taken: [1U], },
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

///|
test "nested GBA and fair SCC distinguish intermittent WF from SF with exact cycles" {
  let source =
    #|---- MODULE NestedFair ----
    #|EXTENDS Naturals
    #|VARIABLE x
    #|Init == x = 0
    #|Turn == x < 2 /\ x' = 1 - x
    #|Finish == x = 0 /\ x' = 2
    #|Next == Turn \/ Finish
    #|Weak == Init /\ [][Next]_x /\ WF_x(Turn) /\ WF_x(Finish)
    #|Strong == Init /\ [][Next]_x /\ WF_x(Turn) /\ SF_x(Finish)
    #|Done == <>(x = 2)
    #|Nested == <>(x = 2 /\ [](x = 2))
    #|====
  for prop in ["Done", "Nested"] {
    for spec in ["Weak", "Strong"] {
      let result = check_spec_sources(
        source,
        "SPECIFICATION \{spec}\nPROPERTY \{prop}\nCHECK_DEADLOCK FALSE",
      )
      assert_eq(
        (result.distinct_states, result.states_generated, result.diameter),
        (3, 4, 2),
      )
      if spec == "Weak" {
        assert_eq(result.status, LivenessViolation(prop))
        assert_eq(result.lasso_loop_start, Some(1))
        assert_eq(result.trace.map(step => step.state_id), [0, 1, 0, 1, 0])
        assert_eq(result.trace[1:].map(step => step.action), [
          "Turn", "Turn", "Turn", "Turn",
        ])
      } else {
        assert_eq(result.status, Ok)
        assert_eq(result.lasso_loop_start, None)
        assert_true(result.trace.is_empty())
      }
    }
  }
}

///|
test "fair Next honors the projected variable and an excluded exit" {
  let source =
    #|---- MODULE FairProjection ----
    #|EXTENDS Naturals
    #|VARIABLES x, y
    #|vars == <<x, y>>
    #|Init == x = 0 /\ y = 0
    #|Next == (x' = 1 /\ UNCHANGED y) \/ (UNCHANGED x /\ y' = 1 - y)
    #|Spec == Init /\ [][Next]_vars /\ WF_x(Next)
    #|Lock == UNCHANGED x
    #|Goal == <>(x = 1)
    #|Nested == <>(x = 1 /\ [](x = 1))
    #|====
  for prop in ["Goal", "Nested"] {
    for filtered in [false, true] {
      let cfg = "SPECIFICATION Spec\nPROPERTY \{prop}" +
        (if filtered { "\nACTION_CONSTRAINT Lock" } else { "" })
      let result = check_spec_sources(source, cfg)
      assert_eq(result.status, Ok)
      assert_eq(result.distinct_states, if filtered { 2 } else { 4 })
      assert_eq(result.states_generated, if filtered { 5 } else { 9 })
    }
  }
}

///|
test "wide rows mark all parallel targets without leaking between obligations" {
  let source =
    #|---- MODULE WideFair ----
    #|EXTENDS Naturals
    #|VARIABLE x
    #|Init == x = 0
    #|Choose == x = 0 /\ x' \in 1..40
    #|Back == x > 0 /\ x' = 0
    #|OnlyLast == x = 0 /\ x' = 40
    #|Next == Choose \/ OnlyLast \/ Back
    #|Spec == Init /\ [][Next]_x /\ WF_x(Choose) /\ WF_x(Back) /\ SF_x(OnlyLast)
    #|Live == []<>(x = 40)
    #|Nested == []<>(x = 40 /\ <>(x = 0))
    #|====
  for prop in ["Live", "Nested"] {
    let result = check_spec_sources(
      source,
      "SPECIFICATION Spec\nPROPERTY \{prop}",
    )
    assert_eq(result.status, Ok)
    assert_eq(
      (result.distinct_states, result.states_generated, result.diameter),
      (41, 82, 2),
    )
    // The visual snapshot deduplicates endpoints, unlike the search graph.
    assert_eq(result.transitions, 81)
    assert_eq(result.graph_edges.length(), 80)
    assert_eq(
      result.graph_edges.filter(e => e.from == 0 && e.to == 40).length(),
      1,
    )
  }
}

///|
test "empty rows, early Tarjan stop and resumed search preserve source order" {
  let adj = test_live_graph([[], [(2, "go")], [], [(3, "a"), (3, "b")], []])
  assert_eq(Array::makei(5, i => adj.degree(i)), [0, 1, 0, 2, 0])
  assert_eq(adj.edge(adj.start(3)), (3, "a"))
  assert_eq(adj.edge(adj.start(3) + 1), (3, "b"))
  let search = SccSearch::new(5)
  let seen = []
  search.visit_components(adj, [1, 2, 3], comp => {
    seen.push(comp.copy())
    false
  })
  assert_eq(seen, [[2]])
  search.visit_components(adj, [1, 2, 3], comp => {
    seen.push(comp.copy())
    true
  })
  assert_eq(seen, [[2], [2], [1], [3]])
}
