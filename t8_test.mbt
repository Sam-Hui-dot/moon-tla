///|
test "GBA disjunction retains the concrete target behind VIEW" {
  let src =
    #|---- MODULE ViewFallback ----
    #|VARIABLE hidden
    #|Init == hidden = 0
    #|Step == hidden' = 1
    #|Spec == Init /\ [][Step]_hidden
    #|Projection == 0
    #|Stable == [](hidden' = hidden) \/ <>FALSE
    #|====
  let result = @moon-tla.check_spec_sources(
    src, "SPECIFICATION Spec\nVIEW Projection\nPROPERTY Stable",
  )
  assert_eq(result.distinct_states, 1)
  assert_eq(result.status, LivenessViolation("Stable"))
}

///|
fn mapped_rows(src : String) -> Array[@moon-tla.ActionCoverageRow] raise {
  let plain = @moon-tla.check_pluscal_spec(src, "")
  let result = @moon-tla.check_pluscal_spec(
    src,
    "",
    options=@moon-tla.check_options(coverage=true),
  )
  assert_eq(result.status, Ok)
  assert_eq({ ..result, coverage: None, }, plain)
  let rows = result.coverage.unwrap().actions
  assert_eq(
    rows.fold(init=0, (n, r) => n + r.generated),
    result.states_generated,
  )
  assert_eq(rows.fold(init=0, (n, r) => n + r.distinct), result.distinct_states)
  assert_true(result.to_json().stringify().contains("\"source\":{"))
  assert_true(@moon-tla.render_result_text(result).contains("PlusCal source"))
  assert_true(
    @moon-tla.render_result_markdown(result).contains("PlusCal source"),
  )
  rows.filter(row => row.source is Some(_))
}

///|
test "automatic labels retain original lines across multiline assignments" {
  let src =
    #|---- MODULE Counter ----
    #|(* --algorithm Counter
    #|variables x = 0;
    #|begin
    #|  x :=
    #|    1;
    #|  x := 2;
    #|end algorithm; *)
    #|====
  let rows = mapped_rows(src)
  assert_eq(rows.map(r => r.action), ["Lbl_1", "Lbl_2"])
  let first = rows[0].source.unwrap()
  assert_eq(
    (first.process, first.label, first.start_line, first.end_line),
    ("Counter", "Lbl_1", 5, 6),
  )
  assert_eq(rows[1].source.unwrap().start_line, 7)
  let ordinary = @moon-tla.check_spec_sources(
    @moon-tla.translate_pluscal(src),
    "SPECIFICATION Spec",
    options=@moon-tla.check_options(coverage=true),
  )
  assert_false(ordinary.to_json().stringify().contains("\"source\""))
  assert_false(
    @moon-tla.render_result_markdown(ordinary).contains("PlusCal source"),
  )
}

///|
test "set processes retain renamed and dead labels per owner" {
  let src =
    #|---- MODULE Workers ----
    #|(* --algorithm Workers {
    #|  process (Worker \in {1, 2}) {
    #|    Start: goto Done;
    #|    Unused: skip;
    #|  }
    #|  process (Manager = 3) {
    #|    Start: skip;
    #|  }
    #|} *)
    #|====
  let rows = mapped_rows(src)
  assert_eq(rows.map(r => r.action), ["Start_", "Unused", "Start"])
  assert_eq(rows.map(r => r.source.unwrap().process), [
    "Worker", "Worker", "Manager",
  ])
  assert_eq(rows[0].source.unwrap().label, "Start")
  assert_eq(rows[0].generated, 8)
  assert_eq(rows[1].source.unwrap().start_line, 5)
  assert_true(rows[1].dead)
  assert_eq(rows[2].generated, 4)
}

///|
test "procedure actions identify the caller, declaration and original label" {
  let src =
    #|---- MODULE Caller ----
    #|EXTENDS Sequences
    #|(* --algorithm Caller {
    #|  variable x = 0;
    #|  procedure Write() {
    #|    Enter: x := 1;
    #|           return;
    #|  }
    #|  { Enter: call Write(); }
    #|} *)
    #|====
  let rows = mapped_rows(src)
  assert_eq(rows.map(r => r.action), ["Enter_", "Enter"])
  let loc = rows[0].source.unwrap()
  assert_eq(
    (loc.process, loc.procedure, loc.label),
    ("Caller", Some("Write"), "Enter"),
  )
  assert_eq((loc.start_line, loc.end_line), (6, 7))
  assert_eq(rows[1].source.unwrap().procedure, None)
}
