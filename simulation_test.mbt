///|
let simulation_fixture =
  #|---- MODULE Simulator ----
  #|EXTENDS Naturals
  #|VARIABLE x
  #|Init == x \in {0, 1}
  #|Slow == x < 4 /\ x' = x + 1
  #|Fast == x < 3 /\ x' = x + 2
  #|Next == Slow \/ Fast
  #|Safe == x < 3
  #|====

///|
test "simulation selects initial states, inspects arbitrary values, and branches through history" {
  let session = @moon-tla.simulation_from_sources(
    simulation_fixture, "INVARIANT Safe",
  )
  let initial = session.init_states()
  assert_eq(initial, [[Int(0L)], [Int(1L)]])
  assert_eq(session.eval_in_state([Int(2L)], "x + 5"), Int(7L))
  session.select_initial(1)
  let choices = session.next_steps(session.current_state())
  assert_eq(choices.map(choice => choice.action), ["Slow", "Fast"])
  assert_eq(choices[1].diffs[0].before, "1")
  assert_eq(choices[1].diffs[0].after, "3")
  session.advance(1)
  assert_false(
    session.check_invariants_in_state(session.current_state())[0].holds,
  )
  assert_true(session.trace_svg().contains("moon-tla-trace"))
  session.back()
  assert_true(
    session.check_invariants_in_state(session.current_state())[0].holds,
  )
  session.jump(1)
  assert_eq(session.current_state(), [Int(3L)])
  session.jump(0)
  session.advance(0)
  assert_eq(session.history_steps().length(), 2)
  assert_eq(session.current_state(), [Int(2L)])
}

///|
test "simulation seeded choices are reproducible and stop at a dead end" {
  let a = @moon-tla.simulation_from_sources(simulation_fixture, "")
  let b = @moon-tla.simulation_from_sources(simulation_fixture, "")
  a.simulate(42, 30)
  b.simulate(42, 30)
  assert_eq(a.trace(), b.trace())
  assert_eq(a.current_state(), [Int(4L)])
  assert_eq(a.next_steps(a.current_state()).length(), 0)
}

///|
test "simulation steps through a PlusCal label" {
  let source =
    #|---- MODULE Small ----
    #|EXTENDS Naturals
    #|(* --algorithm Small { variable x = 0; { Start: x := 1; } } *)
    #|====
  let sim = @moon-tla.simulation_from_sources(source, "", pluscal=true)
  sim.select_initial(0)
  assert_eq(sim.next_steps(sim.current_state())[0].action, "Start")
  sim.advance(0)
  assert_eq(sim.current_state(), [Int(1L), Str("Done")])
}

///|
test "compact BFS replays a non-first initial state and exact shortest path after eviction" {
  let source =
    #|---- MODULE Replay ----
    #|EXTENDS Naturals
    #|VARIABLES x, path
    #|Init == x = 0 /\ path \in {1, 2}
    #|Advance == x < 130 /\ x' = x + 1 /\ UNCHANGED path
    #|SkipAhead == path = 1 /\ x < 125 /\ x' = x + 5 /\ UNCHANGED path
    #|Next == SkipAhead \/ Advance
    #|Safe == ~(path = 2 /\ x = 130)
    #|AlwaysTrue == []TRUE
    #|====
  let options = @moon-tla.check_options(max_graph_nodes=4)
  let cfg = "INVARIANT Safe\nCHECK_DEADLOCK FALSE"
  let compact = @moon-tla.check_spec_sources(source, cfg, options~)
  let full = @moon-tla.check_spec_sources(
    source,
    cfg + "\nPROPERTY AlwaysTrue",
    options~,
  )
  assert_eq(compact.trace, full.trace)
  assert_eq(compact.graph_nodes, full.graph_nodes)
  assert_eq(compact.graph_edges, full.graph_edges)
  assert_eq(compact.distinct_states, full.distinct_states)
  assert_eq(compact.trace.length(), 131)
  assert_eq(compact.trace[0].bindings[1].value, "2")
  assert_eq(compact.trace[130].diffs[0].after, "130")
}

///|
test "compact BFS keeps a violation excluded by a state constraint" {
  let source =
    #|---- MODULE Filtered ----
    #|EXTENDS Naturals
    #|VARIABLE x
    #|Init == x = 0
    #|Next == x' = x + 1
    #|Bound == x < 100
    #|Safe == x < 100
    #|====
  let result = @moon-tla.check_spec_sources(
    source,
    "INVARIANT Safe\nCONSTRAINT Bound",
    options=@moon-tla.check_options(max_graph_nodes=0),
  )
  assert_eq(result.distinct_states, 100)
  assert_eq(result.trace.length(), 101)
  assert_eq(result.trace[100].bindings[0].value, "100")
  assert_eq(result.graph_edges.length(), 100)
}
