///|
test "T22: action LET cannot freeze a primed read across disjuncts" {
  let src =
    #|---- MODULE Branches ----
    #|VARIABLES x, y
    #|Init == x = 0 /\ y = 0
    #|Next == LET V == x'
    #|            Twice == V + V
    #|        IN /\ x' \in {1, 2}
    #|           /\ y' = Twice
    #|Good == y = x + x
    #|====
  let result = @moon-tla.check_spec_sources(
    src, "INIT Init\nNEXT Next\nINVARIANT Good",
  )
  assert_eq(result.status, Ok)
  assert_eq(result.distinct_states, 3)
  assert_eq(result.states_generated, 7)
}
