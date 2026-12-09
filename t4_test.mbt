///|
test "finite recursive functions evaluate at a point and materialize finite domains" {
  let source =
    #|---- MODULE RecursiveFunction ----
    #|EXTENDS Naturals
    #|VARIABLE x
    #|Fact[n \in 0..5] == IF n = 0 THEN 1 ELSE n * Fact[n - 1]
    #|Local == LET F[i, j \in 0..2] ==
    #|              IF i = 0 THEN j ELSE F[i - 1, j] + 1
    #|         IN F[2, 1]
    #|Init == x = Fact[5]
    #|Next == UNCHANGED x
    #|Safe == x = 120 /\ Local = 3 /\ 3 \in DOMAIN Fact
    #|====
  let checked = @moon-tla.check_spec_sources(source, "INVARIANT Safe")
  assert_eq(checked.status, Ok)
}

///|
test "a recursive cycle reports the revisited function key" {
  let expression =
    #|LET F[i \in {0}] == F[i] IN F[0]
  let result = Ok(
    @moon-tla.eval_expr_standalone(@moon-tla.parse_expr_str(expression)),
  ) catch {
    err => Err(err)
  }
  guard result is Err(@moon-tla.EvalError(message)) else {
    fail("expected a recursion diagnostic")
  }
  assert_true(message.contains("revisits key 0"))
}

///|
test "Bags accepts standard backslash operator spellings" {
  let expression =
    #|BagCardinality((SetToBag({1}) \oplus SetToBag({1, 2})) \ominus SetToBag({2}))
  assert_eq(
    @moon-tla.eval_expr_standalone(@moon-tla.parse_expr_str(expression)),
    Int(2L),
  )
}

///|
test "primed named predicate reads only assigned slots in a nondeterministic domain" {
  let source =
    #|---- MODULE PrimeBound ----
    #|VARIABLES x, y
    #|Ready == x = 1
    #|Init == x = 0 /\ y = FALSE
    #|Next == x' = 1 /\ y' \in {FALSE, Ready'}
    #|Safe == y => Ready
    #|====
  let checked = @moon-tla.check_spec_sources(source, "INVARIANT Safe")
  assert_eq(checked.status, Ok)
  assert_eq(checked.distinct_states, 3)
  assert_eq(checked.states_generated, 7)
  assert_eq(checked.diameter, 2)
}

///|
test "ALIAS renders counterexample and debugger bindings with a primed field" {
  let source =
    #|---- MODULE AliasView ----
    #|EXTENDS Naturals
    #|VARIABLE x
    #|Init == x = 0
    #|Next == x' = (x + 1) % 3
    #|Safe == x < 2
    #|Display == [current |-> x + 10, following |-> x' + 10]
    #|====
  let cfg = "INVARIANT Safe\nALIAS Display"
  let plain = @moon-tla.check_spec_sources(source, "INVARIANT Safe")
  let aliased = @moon-tla.check_spec_sources(source, cfg)
  assert_eq(aliased.status, plain.status)
  assert_eq(aliased.states_generated, plain.states_generated)
  assert_eq(aliased.distinct_states, plain.distinct_states)
  assert_eq(aliased.trace[0].bindings[1].name, "following")
  assert_eq(aliased.trace[0].bindings[1].value, "11")
  assert_eq(aliased.trace[2].bindings[1].value, "12")
  let debugger = @moon-tla.simulation_from_sources(source, cfg)
  debugger.select_initial(0)
  debugger.advance(0)
  assert_eq(debugger.trace()[0].bindings, aliased.trace[0].bindings)
  assert_eq(debugger.current_state(), [Int(1L)])
}

///|
test "POSTCONDITION checks the final BFS statistics after a successful search" {
  let source =
    #|---- MODULE Postcondition ----
    #|EXTENDS TLC, Naturals
    #|VARIABLE x
    #|Init == x = 0
    #|Next == x' = (x + 1) % 3
    #|Good == /\ TLCGet("stats").diameter = 3
    #|        /\ TLCGet("distinct") = 3
    #|        /\ TLCGet("generated") = 4
    #|        /\ TLCGet("queue") = 0
    #|Bad == ~Good
    #|Unsafe == x < 2
    #|====
  assert_eq(
    @moon-tla.check_spec_sources(source, "POSTCONDITION Good").status,
    Ok,
  )
  let result = @moon-tla.check_spec_sources(source, "POSTCONDITION Bad")
  assert_eq(result.status, PostconditionViolation("Bad"))
  assert_eq(result.distinct_states, 3)
  assert_eq(result.trace.length(), 0)
  let early = @moon-tla.check_spec_sources(
    source, "INVARIANT Unsafe\nPOSTCONDITION Bad",
  )
  assert_eq(early.status, InvariantViolation("Unsafe"))
}

///|
test "priming ENABLED preserves complete successor action context" {
  let source =
    #|---- MODULE PrimeEnabled ----
    #|VARIABLES x, y
    #|Init == x = 0 /\ y = 0
    #|Action == x = 1 /\ x' = 0 /\ UNCHANGED y
    #|Ready == ENABLED Action
    #|Next == x' = 1 /\ Ready' /\ y' = 0
    #|====
  let result = @moon-tla.check_spec_sources(source, "")
  assert_eq(result.status, Ok)
  assert_eq(result.distinct_states, 2)
  assert_eq(result.states_generated, 3)
}
