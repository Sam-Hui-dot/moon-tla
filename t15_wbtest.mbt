///|
test "typed mutex evidence rejects non-Boolean flags even with identical display data" {
  let src =
    #|---- MODULE Evidence ----
    #|VARIABLES pc, flag
    #|Init == pc = <<"checked", "idle">> /\ flag = <<FALSE, FALSE>>
    #|A == pc[2] = "idle" /\ pc' = <<"checked", "checked">> /\ UNCHANGED flag
    #|B == pc[2] = "checked" /\ pc' = <<"cs", "checked">> /\ flag' = <<TRUE, FALSE>>
    #|C == pc[1] = "cs" /\ pc' = <<"cs", "cs">> /\ flag' = <<TRUE, TRUE>>
    #|Next == A \/ B \/ C
    #|MutualExclusion == ~(pc[1] = "cs" /\ pc[2] = "cs")
    #|====
  let r = check_spec_sources(src, "INVARIANT MutualExclusion")
  let d = diagnose_mutex(r).unwrap()
  assert_eq(d.root_step, Some(4))
  assert_eq(d.mutex.unwrap().occupant, "1")
  assert_eq(d.mutex.unwrap().entrant, "2")
  let step = r.trace[2]
  for
    flags in [
      TlaVal::Tuple([Str("TRUE"), Bool(false)]),
      Tuple([Bool(false), Bool(false)]),
      Tuple([Bool(true)]),
    ] {
    r.trace[2] = { ..step, values: [step.values[0], flags], }
    assert_true(diagnose_mutex(r) is None)
  }
}
