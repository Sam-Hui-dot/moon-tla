///|
test "action temporal atoms read the current outgoing transition" {
  let src =
    #|---- MODULE EdgeAtoms ----
    #|VARIABLE x
    #|Init == x = 0
    #|Flip == x' = 1 - x
    #|Up == x = 0 /\ x' = 1
    #|Spec == Init /\ [][Flip]_x /\ WF_x(Flip)
    #|Unfair == Init /\ [][Flip]_x
    #|Recurring == []<><<Up>>_x
    #|Guarded == [](x = 0 => [Up]_x)
    #|Progress == (x = 0) ~> <<Up>>_x
    #|Stable == <>[](x' = x)
    #|====
  for prop in ["Recurring", "Guarded", "Progress"] {
    let result = @moon-tla.check_spec_sources(
      src,
      "SPECIFICATION Spec\nPROPERTY \{prop}",
    )
    assert_eq(result.status, Ok)
  }
  let result = @moon-tla.check_spec_sources(
    src, "SPECIFICATION Unfair\nPROPERTY Recurring",
  )
  assert_eq(result.status, LivenessViolation("Recurring"))
  assert_true(result.lasso_loop_start is Some(_))
  let result = @moon-tla.check_spec_sources(
    src, "SPECIFICATION Spec\nPROPERTY Stable",
  )
  assert_eq(result.status, LivenessViolation("Stable"))
  assert_true(result.lasso_loop_start is Some(_))
}

///|
test "implicit stutters and concrete same-view edges have different action truth" {
  let src =
    #|---- MODULE EdgeView ----
    #|VARIABLES x, hidden
    #|Init == x = 0 /\ hidden = 0
    #|Change == UNCHANGED x /\ hidden' = 1
    #|Spec == Init /\ [][Change]_<<x, hidden>>
    #|Projection == x
    #|NeverMoves == []([](hidden' = hidden))
    #|ViewStep == [](x = 0 => [hidden' = 1]_<<x, hidden>>)
    #|====
  let cfg = "SPECIFICATION Spec\nVIEW Projection\nPROPERTY "
  let good = @moon-tla.check_spec_sources(src, cfg + "ViewStep")
  assert_eq(good.status, Ok)
  assert_eq(good.distinct_states, 1)
  let bad = @moon-tla.check_spec_sources(src, cfg + "NeverMoves")
  assert_eq(bad.status, LivenessViolation("NeverMoves"))
  assert_true(
    bad.trace
    .iter()
    .any(step => step.action == "Action" || step.action == "Change"),
  )
}

///|
test "composition shares intermediate state and preserves next-step and ITF semantics" {
  let src =
    #|---- MODULE Composer ----
    #|VARIABLES x, y
    #|Init == x = 0 /\ y = 0
    #|First == x' \in {1, 2} /\ UNCHANGED y
    #|Second == y' = x + y /\ UNCHANGED x
    #|Third == x' = x + y /\ UNCHANGED y
    #|Next == (x = 0 /\ ((First \cdot Second) \cdot Third)) \/ UNCHANGED <<x, y>>
    #|Safe == (x = 0 /\ y = 0) \/ x = 2 * y
    #|ActionOK == [][(First \cdot (Second \cdot Third))]_<<x, y>>
    #|Bad == x # 4
    #|====
  let cfg = "INIT Init\nNEXT Next"
  let result = @moon-tla.check_spec_sources(
    src,
    cfg + "\nINVARIANT Safe\nPROPERTY ActionOK",
  )
  assert_eq(result.status, Ok)
  assert_eq(result.distinct_states, 3)
  let simulation = @moon-tla.simulation_from_sources(src, cfg)
  let initial = simulation.init_states()[0]
  let steps = simulation.next_steps(initial)
  assert_eq(steps.length(), 3)
  let result = @moon-tla.check_spec_sources(src, cfg + "\nINVARIANT Bad")
  assert_eq(result.status, InvariantViolation("Bad"))
  let replay = @moon-tla.validate_trace_sources(
    src,
    @moon-tla.export_trace_itf_json(result),
    cfg_source=cfg,
  )
  assert_true(replay.valid)
}

///|
test "fairness under finite implication and disjunction participates in refinement" {
  let src =
    #|---- MODULE FairInner ----
    #|VARIABLE x
    #|Init == x = 0
    #|Next == x' = 1 - x
    #|Spec == Init /\ [][Next]_x /\ (\A i \in 0..1 : i = 1 => WF_x(Next))
    #|Unfair == Init /\ [][Next]_x
    #|FairOr == WF_x(Next) \/ SF_x(Next)
    #|FairChoice == Init /\ [][Next]_x /\ FairOr
    #|Wrapped(p) == p => [](<>WF_x(Next))
    #|Progress == []<>(x = 1)
    #|WrappedProp == Wrapped(TRUE)
    #|====
  for
    cfg in [
      "SPECIFICATION Spec\nPROPERTY FairOr", "SPECIFICATION FairChoice\nPROPERTY Progress",
      "SPECIFICATION FairChoice\nPROPERTY WrappedProp",
    ] {
    let result = @moon-tla.check_spec_sources(src, cfg)
    assert_eq(result.status, Ok)
  }
  let bad = @moon-tla.check_spec_sources(
    src, "SPECIFICATION Unfair\nPROPERTY FairOr",
  )
  assert_eq(bad.status, LivenessViolation("FairOr"))
}

///|
test "composition reports missing intermediate assignments and malformed syntax" {
  let src =
    #|---- MODULE ComposeBoundary ----
    #|VARIABLES x, y
    #|Init == x = 0 /\ y = 0
    #|First == x' = 1
    #|Second == x' = x + 1 /\ UNCHANGED y
    #|Next == First \cdot Second
    #|====
  let result = Ok(@moon-tla.check_spec_sources(src, "INIT Init\nNEXT Next")) catch {
    e => Err(e)
  }
  guard result is Err(@moon-tla.CheckError(message)) else {
    fail("expected a model-checking diagnostic")
  }
  assert_true(message.contains("variable 'y' was not assigned"))
  let malformed = src.replace(old="First \\cdot Second", new="First \\cdot")
  let parsed = Ok(@moon-tla.parse_module(malformed)) catch { e => Err(e) }
  assert_true(parsed is Err(@moon-tla.ParseError(_)))
}

///|
test "only the matching parallel VIEW edge can satisfy fairness" {
  let src =
    #|---- MODULE ParallelView ----
    #|VARIABLES visible, hidden
    #|Init == visible = 0 /\ hidden = 0
    #|Next == UNCHANGED visible /\ hidden' \in {0, 1, 2}
    #|Marked == Next /\ hidden' = 1
    #|Projection == visible
    #|Spec == Init /\ [][Next]_<<visible, hidden>> /\ WF_hidden(Marked)
    #|Progress == []<><<Marked>>_hidden
    #|====
  let result = @moon-tla.check_spec_sources(
    src, "SPECIFICATION Spec\nVIEW Projection\nPROPERTY Progress",
  )
  assert_eq(result.status, Ok)
  assert_eq(result.distinct_states, 1)
}
