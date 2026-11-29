///|
test "v0.4.0: INSTANCE WITH refinement mapping (named & parameterized)" {
  let multi_src =
    #|---- MODULE MainRef ----
    #|EXTENDS Integers
    #|VARIABLE x
    #|vars == <<x>>
    #|A == INSTANCE AbsCounter WITH c <- x, Limit <- 2
    #|Init == x = 0
    #|Next == (x < 2 /\ x' = x + 1) \/ (x = 2 /\ UNCHANGED x)
    #|RefinesSpec == A!AbsSpec
    #|RefinesSafe == A!AbsSafe
    #|====
    #|---- MODULE AbsCounter ----
    #|EXTENDS Integers
    #|CONSTANT Limit
    #|VARIABLE c
    #|AbsInit == c = 0
    #|AbsNext == c < Limit /\ c' = c + 1
    #|AbsSpec == AbsInit /\ [][AbsNext]_c
    #|AbsSafe == c <= Limit
    #|====
  let cfg =
    #|INIT Init
    #|NEXT Next
    #|INVARIANT RefinesSafe
    #|PROPERTY RefinesSpec
  let res = @moon-tla.check_spec_sources(multi_src, cfg)
  assert_eq(res.status, Ok)
  assert_eq(res.distinct_states, 3)

  // Negative refinement counterexample: jumping directly 0 -> 2 violates [][AbsNext]_c
  let buggy_src =
    #|---- MODULE MainRefBuggy ----
    #|EXTENDS Integers
    #|VARIABLE x
    #|A == INSTANCE AbsCounter WITH c <- x, Limit <- 2
    #|Init == x = 0
    #|Next == (x = 0 /\ x' = 2) \/ (x = 2 /\ UNCHANGED x)
    #|RefinesSpec == A!AbsSpec
    #|====
    #|---- MODULE AbsCounter ----
    #|EXTENDS Integers
    #|CONSTANT Limit
    #|VARIABLE c
    #|AbsInit == c = 0
    #|AbsNext == c < Limit /\ c' = c + 1
    #|AbsSpec == AbsInit /\ [][AbsNext]_c
    #|====
  let res_bad = @moon-tla.check_spec_sources(
    buggy_src, "INIT Init\nNEXT Next\nPROPERTY RefinesSpec",
  )
  assert_eq(res_bad.status, LivenessViolation("RefinesSpec"))
  assert_eq(res_bad.trace.length(), 2)
}

///|
test "v0.4.0: general nested LTL via GPVW Generalized Buchi Automaton (pass & fair lasso)" {
  let pass_spec =
    #|---- MODULE NestedOk ----
    #|EXTENDS Integers
    #|VARIABLES phase, count
    #|vars == <<phase, count>>
    #|Init == phase = "boot" /\ count = 0
    #|WarmUp == phase = "boot" /\ count < 2 /\ count' = count + 1 /\ UNCHANGED phase
    #|GoLive == phase = "boot" /\ count = 2 /\ phase' = "live" /\ UNCHANGED count
    #|TickLive == phase = "live" /\ count' = (IF count = 2 THEN 3 ELSE 2) /\ UNCHANGED phase
    #|Next == WarmUp \/ GoLive \/ TickLive
    #|Spec == Init /\ [][Next]_vars /\ WF_vars(WarmUp) /\ WF_vars(GoLive) /\ WF_vars(TickLive)
    #|NestedGoal == <>(phase = "live" /\ [](count >= 2))
    #|RecToStable == ([]<>(count = 3)) => (<>[](phase = "live"))
    #|====
  let res_ok = @moon-tla.check_spec_sources(
    pass_spec, "SPECIFICATION Spec\nPROPERTY NestedGoal\nPROPERTY RecToStable",
  )
  assert_eq(res_ok.status, Ok)
  assert_eq(res_ok.distinct_states, 5)

  let fail_spec =
    #|---- MODULE NestedFail ----
    #|EXTENDS Integers
    #|VARIABLES mode, x
    #|vars == <<mode, x>>
    #|Init == mode = "a" /\ x = 0
    #|StepA == mode = "a" /\ mode' = "b" /\ x' = 1
    #|StepB == mode = "b" /\ mode' = "a" /\ x' = 0
    #|Next == StepA \/ StepB
    #|Spec == Init /\ [][Next]_vars /\ WF_vars(StepA) /\ WF_vars(StepB)
    #|NeverStaysHigh == <>(mode = "b" /\ [](x = 1))
    #|====
  let res_fail = @moon-tla.check_spec_sources(
    fail_spec, "SPECIFICATION Spec\nPROPERTY NeverStaysHigh",
  )
  assert_eq(res_fail.status, LivenessViolation("NeverStaysHigh"))
  assert_true(res_fail.lasso_loop_start is Some(_))
  assert_true(res_fail.trace.length() >= 3)
}

///|
test "v0.4.0: external module loading via check_spec_sources_with_modules" {
  let lib =
    #|---- MODULE LibUtil ----
    #|EXTENDS Integers
    #|CONSTANT MaxV
    #|VARIABLE v
    #|Bounded == v >= 0 /\ v <= MaxV
    #|====
  let main_src =
    #|---- MODULE UsesLib ----
    #|EXTENDS Integers
    #|VARIABLE x
    #|U == INSTANCE LibUtil WITH v <- x, MaxV <- 3
    #|Init == x = 0
    #|Next == x < 3 /\ x' = x + 1
    #|Inv == U!Bounded
    #|====
  let res = @moon-tla.check_spec_sources_with_modules(
    main_src,
    "INIT Init\nNEXT Next\nINVARIANT Inv\nCHECK_DEADLOCK FALSE",
    [lib],
  )
  assert_eq(res.status, Ok)
  assert_eq(res.distinct_states, 4)
}
