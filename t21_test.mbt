///|
test "T21: a named string enumeration preserves the first failing BFS prefix" {
  let src =
    #|---- MODULE Jobs ----
    #|VARIABLES job, pending
    #|Jobs == {"write", "archive", "read"}
    #|Init == job \in Jobs /\ pending = TRUE
    #|Next == UNCHANGED job /\ pending' = FALSE
    #|Safe == pending \/ job # "write"
    #|====
  let cfg = "INIT Init\nNEXT Next"
  let res = @moon-tla.check_spec_sources(src, cfg + "\nINVARIANT Safe")
  assert_eq(res.status, InvariantViolation("Safe"))
  assert_eq(
    (res.distinct_states, res.states_generated, res.diameter),
    (4, 4, 2),
  )
  assert_eq(res.trace.length(), 2)
  assert_true(
    @moon-tla.validate_trace_sources(
      src,
      @moon-tla.export_trace_itf_json(res),
      cfg_source=cfg,
    ).valid,
  )
}
