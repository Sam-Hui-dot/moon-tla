///|
test "T16: every named and quantified branch has a typed false guard" {
  let source =
    #|---- MODULE Stop ----
    #|CONSTANT Workers
    #|VARIABLES free, phase
    #|Init == free = [p \in Workers |-> FALSE] /\ phase = 0
    #|Advance == phase = 0 /\ phase' = 1 /\ UNCHANGED free
    #|Enter(p) == phase = 1 /\ free[p] /\ UNCHANGED <<free,phase>>
    #|Next == Advance \/ (\E p \in Workers : Enter(p))
    #|Safe == phase = 0
    #|====
  let cfg = "CONSTANT Workers = {alice, bob}"
  for coverage in [true, false] {
    let r = @moon-tla.check_spec_sources(
      source,
      cfg,
      options=@moon-tla.check_options(coverage~, max_graph_nodes=0),
    )
    assert_eq(r.status, Deadlock)
    let d = checked_diagnosis(r)
    assert_eq(d.kind, "deadlock_guard")
    assert_eq(d.root_step, Some(2))
    let actions = d.deadlock.unwrap().blocked_actions
    assert_eq(actions.length(), 3)
    assert_eq(actions[0].instance, "Advance")
    assert_eq(actions[0].guard_condition, "phase = 0")
    for worker in ["alice", "bob"] {
      assert_true(
        actions.any(a => {
          a.instance == "Enter(\{worker})" &&
          a.guard_condition == "free[\{worker}]"
        }),
      )
    }
    assert_eq(actions[0].observed, "phase = 1")
    assert_true(
      @moon-tla.render_result_markdown(r).contains("free[alice] is FALSE"),
    )
    assert_true(@moon-tla.render_trace_svg(r).contains("free[bob] is FALSE"))
    let trace = r.trace.copy()
    trace[1] = { ..trace[1], bindings: [], diffs: [], }
    assert_eq(
      @moon-tla.diagnose_counterexample({ ..r, trace, }).unwrap().kind,
      d.kind,
    )
    trace[1] = { ..trace[1], values: [], }
    assert_eq(
      @moon-tla.diagnose_counterexample({ ..r, trace, }).unwrap().kind,
      "generic",
    )
    assert_true(@moon-tla.diagnose_counterexample({ ..r, trace: [], }) is None)
  }
  let inv = @moon-tla.check_spec_sources(source, cfg + "\nINVARIANT Safe")
  assert_eq(inv.status, InvariantViolation("Safe"))
  assert_eq(@moon-tla.diagnose_counterexample(inv).unwrap().kind, "generic")
  assert_true(inv.deadlock is None)
}

///|
test "T16: a deadlocked initial state has no invented incoming edge" {
  let src =
    #|---- MODULE Blocked ----
    #|VARIABLE x
    #|Init == x = 1
    #|A == x < 1 /\ x' = 2
    #|B == x > 1 /\ x' = 0
    #|Next == A \/ B
    #|====
  let r = @moon-tla.check_spec_sources(src, "")
  let d = @moon-tla.diagnose_counterexample(r).unwrap()
  assert_eq(d.root_step, Some(1))
  assert_true(d.events.is_empty())
  assert_eq(d.deadlock.unwrap().blocked_actions.map(a => a.guard_condition), [
    "x < 1", "x > 1",
  ])
  assert_true(@moon-tla.render_trace_svg(r).contains("x &lt; 1"))
  let pass = @moon-tla.check_spec_sources(src, "CHECK_DEADLOCK FALSE")
  assert_true(@moon-tla.diagnose_counterexample(pass) is None)
}

///|
test "T16: no partial attribution for a single action, empty domain or contradictory writes" {
  for
    body in [
      "A", "A \\/ (x' = 1 /\\ x' = 2)", "A \\/ (\\E i \\in {} : x' = i)", "IF x = 1 THEN A ELSE x' = 0",
    ] {
    let src =
      #|---- MODULE Opaque ----
      #|VARIABLE x
      #|Init == x = 1
      #|A == x = 0 /\ x' = 1
      #|Next == REPLACE
      #|====
    let r = @moon-tla.check_spec_sources(
      src.replace(old="REPLACE", new=body),
      "",
    )
    assert_eq(r.status, Deadlock)
    let d = @moon-tla.diagnose_counterexample(r).unwrap()
    assert_eq(d.kind, "generic")
    assert_true(d.deadlock is None)
    assert_true(d.events.is_empty())
  }
}
