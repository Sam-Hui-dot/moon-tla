///|
test "T19: excluded and outside-Next witnesses still enable fairness" {
  let src =
    #|---- MODULE Excluded ----
    #|VARIABLE x
    #|Init == x = 0
    #|Stay == UNCHANGED x
    #|Step == x = 0 /\ x' = 1
    #|Next == Stay \/ Step
    #|Keep == x = 0
    #|NoChange == x' = x
    #|Outside == Init /\ [][Stay]_x /\ WF_x(Step)
    #|Filtered == Init /\ [][Next]_x /\ SF_x(Step)
    #|Goal == <>(x = 1)
    #|====
  for
    spec in [
      "Outside", "Filtered\nCONSTRAINT Keep", "Filtered\nACTION_CONSTRAINT NoChange",
    ] {
    let res = @moon-tla.check_spec_sources(
      src,
      "SPECIFICATION " + spec + "\nPROPERTY Goal",
    )
    assert_eq(res.status, Ok)
    assert_eq(res.distinct_states, 1)
  }
}

///|
test "T19: refinement mapping, multiple progress properties, WF/SF and closed lasso" {
  let spec =
    #|---- MODULE Concrete ----
    #|VARIABLE cells
    #|Keys == {"k","z"}
    #|Init == cells = [i \in Keys |-> [bit |-> 0]]
    #|Raise == cells["k"].bit = 0 /\ cells' = [cells EXCEPT !["k"].bit = 1]
    #|Clear == cells["k"].bit = 1 /\ cells' = [cells EXCEPT !["k"].bit = 0]
    #|Next == Raise \/ Clear \/ UNCHANGED cells
    #|Spec == Init /\ [][Next]_cells /\ WF_cells(Raise) /\ SF_cells(Clear)
    #|A == INSTANCE Abstract WITH bits <- [i \in Keys |-> cells[i].bit]
    #|Refinement == A!Spec
    #|Up == cells["k"].bit = 0 ~> cells["k"].bit = 1
    #|Down == cells["k"].bit = 1 ~> cells["k"].bit = 0
    #|Impossible == <>(cells["z"].bit = 1)
    #|====
  let lib =
    #|---- MODULE Abstract ----
    #|VARIABLE bits
    #|Init == bits = [i \in {"k","z"} |-> 0]
    #|Next == bits' = [bits EXCEPT !["k"] = IF @ = 1 THEN 0 ELSE 1]
    #|Spec == Init /\ [][Next]_bits
    #|====
  let cfg = "SPECIFICATION Spec\nPROPERTIES Refinement Up Down"
  let ok = @moon-tla.check_spec_sources_with_modules(spec, cfg, [lib])
  assert_eq(ok.status, Ok)
  assert_eq((ok.distinct_states, ok.states_generated, ok.diameter), (2, 5, 2))
  let bad = @moon-tla.check_spec_sources_with_modules(
    spec,
    cfg + " Impossible",
    [lib],
  )
  assert_eq(bad.status, LivenessViolation("Impossible"))
  let anchor = bad.lasso_loop_start.unwrap()
  assert_eq(bad.trace[anchor - 1].state_id, bad.trace.last().unwrap().state_id)
  assert_true(bad.trace.any(step => step.action == "Raise"))
  assert_true(bad.trace.any(step => step.action == "Clear"))
}

///|
test "T19: a flexible fairness argument is re-evaluated for each state" {
  let src =
    #|---- MODULE Flexible ----
    #|EXTENDS Integers
    #|VARIABLE x
    #|Init == x = 0
    #|Assign(v) == v # x /\ x' = v
    #|Next == x' = 1 - x \/ UNCHANGED x
    #|Spec == Init /\ [][Next]_x /\ WF_x(Assign(1 - x))
    #|Progress == \A i \in 0..1 : []<>(x = i)
    #|EmptyRange == <>[](\A i \in 1..0 : x = i)
    #|====
  let res = @moon-tla.check_spec_sources(
    src, "SPECIFICATION Spec\nPROPERTIES Progress EmptyRange",
  )
  assert_eq(res.status, Ok)
  assert_eq(res.distinct_states, 2)
}

///|
test "T19: IF guards keep witness multiplicity and record updates use the pre-state" {
  let src =
    #|---- MODULE Branches ----
    #|VARIABLE r
    #|Init == r = [v |-> 0]
    #|Next == /\ IF r.v = 0 THEN (\E i \in {1,2} : i > 0) ELSE TRUE
    #|        /\ r' = [v |-> IF r.v = 0 THEN 1 ELSE 0]
    #|====
  let res = @moon-tla.check_spec_sources(src, "INIT Init\nNEXT Next")
  assert_eq((res.distinct_states, res.states_generated), (2, 4))
}
