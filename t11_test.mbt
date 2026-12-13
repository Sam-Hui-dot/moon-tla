///|
fn mapped_counter() -> String {
  let src =
    #|---- MODULE Concrete ----
    #|VARIABLE x
    #|Bar == IF x = 0 THEN 0 ELSE x - 1
    #|R == INSTANCE Abstract WITH v <- Bar
    #|Init == x = 0
    #|Next == (x < 3 /\ x' = x + 1) \/ (x = 3 /\ UNCHANGED x)
    #|Spec == Init /\ [][Next]_x /\ WF_x(Next)
    #|Refines == R!Spec
    #|Strong == SF_R!vars(R!Next)
    #|Slow == Init /\ [][Next]_x
    #|Progress == <>(x = 3)
    #|AssumeFair == Slow /\ WF_R!vars(R!Next)
    #|====
    #|---- MODULE Abstract ----
    #|VARIABLE v
    #|vars == <<v>>
    #|Init == v = 0
    #|Next == (v < 2 /\ v' = v + 1) \/ (v = 2 /\ UNCHANGED vars)
    #|Spec == Init /\ [][Next]_vars /\ WF_vars(Next)
    #|====
  src
}

///|
test "mapped Spec admits hidden steps, checks WF, SF and terminal UNCHANGED" {
  let src = mapped_counter()
  let r = @moon-tla.check_spec_sources(
    src, "SPECIFICATION Spec\nPROPERTIES Refines Strong",
  )
  assert_eq(r.status, Ok)
  assert_eq(r.distinct_states, 4)
  let assumed = @moon-tla.check_spec_sources(
    src, "SPECIFICATION AssumeFair\nPROPERTY Progress",
  )
  assert_eq(assumed.status, Ok)
  for prop in ["Refines", "Strong"] {
    let bad = @moon-tla.check_spec_sources(
      src,
      "SPECIFICATION Slow\nPROPERTY \{prop}",
    )
    assert_eq(bad.status, LivenessViolation(prop))
    let anchor = bad.lasso_loop_start.unwrap()
    assert_true(bad.trace[anchor - 1].bindings[0].value != "3")
  }
}

///|
test "mapped illegal jump is reported on the first concrete edge" {
  let src = mapped_counter().replace(old="x' = x + 1", new="x' = 3")
  let r = @moon-tla.check_spec_sources(
    src, "SPECIFICATION Spec\nPROPERTY Refines",
  )
  assert_eq(r.status, LivenessViolation("Refines"))
  assert_eq(r.trace.length(), 2)
  assert_eq(r.trace[1].bindings[0].value, "3")
  assert_eq(r.lasso_loop_start, None)
}

///|
test "prime moves the whole WITH call including free variables in nested LET and quantifiers" {
  let src =
    #|---- MODULE Concrete ----
    #|VARIABLE x
    #|Read(i) == LET F(j) == x + j IN \A k \in {i} : F(k) > 0
    #|R == INSTANCE Abstract WITH v <- Read(0)
    #|Init == x = 0
    #|Next == x' = 1
    #|Change == [][R!Step]_x
    #|ViaParam == [][R!Indirect]_x
    #|Local == [][LET B == Read(0) IN ~B /\ B']_x
    #|====
    #|---- MODULE Abstract ----
    #|VARIABLE v
    #|Step == ~v /\ v'
    #|Flip(p) == ~p /\ p'
    #|Indirect == Flip(v)
    #|====
  let r = @moon-tla.check_spec_sources(src, "PROPERTIES Change Local ViaParam")
  assert_eq(r.status, Ok)
}

///|
test "ENABLED binds its own next state, checks derived guards and admits partial assignments" {
  let src =
    #|---- MODULE Partial ----
    #|VARIABLES x, y
    #|Bar == x + 1
    #|R == INSTANCE Abstract WITH v <- Bar
    #|Init == x = 0 /\ y = 0
    #|Next == UNCHANGED <<x,y>>
    #|Ready == ENABLED (R!Step /\ x' \in 0..2)
    #|Blocked == ~ENABLED (R!Step /\ x' = 0)
    #|Unknown == ENABLED (Bar' = 100 * 100 /\ Bar' = 0)
    #|====
    #|---- MODULE Abstract ----
    #|VARIABLE v
    #|Step == v' = v + 1
    #|====
  let r = @moon-tla.check_spec_sources(src, "INVARIANTS Ready Blocked")
  assert_eq(r.status, Ok)
  let result = Ok(@moon-tla.check_spec_sources(src, "INVARIANT Unknown")) catch {
    e => Err(e)
  }
  guard result is Err(@moon-tla.CheckError(message)) else {
    fail("expected explicit ENABLED diagnostic")
  }
  assert_true(message.contains("ENABLED"))
}

///|
test "enabledness is independent of concrete outgoing and reachable edges" {
  let src =
    #|---- MODULE Hidden ----
    #|VARIABLE x
    #|Bar == x + 1
    #|Init == x = 0
    #|Next == UNCHANGED x
    #|Advance == Bar' = Bar + 1
    #|CanMove(p) == ENABLED (p' = p + 1)
    #|Ready == ENABLED Advance /\ CanMove(Bar)
    #|Fair == WF_Bar(Advance)
    #|====
  let r = @moon-tla.check_spec_sources(src, "INVARIANT Ready\nPROPERTY Fair")
  assert_eq(r.status, LivenessViolation("Fair"))
  assert_eq(r.lasso_loop_start, Some(1))
}

///|
test "mixed UNCHANGED alias constrains the projection, not its underlying slots" {
  let src =
    #|---- MODULE Mixed ----
    #|VARIABLES x, y
    #|Parity == x % 2
    #|R == INSTANCE Abstract WITH v <- Parity
    #|Init == x = 0 /\ y = 0
    #|Next == R!Hold /\ x' \in 0..3
    #|Safe == x % 2 = 0 /\ y = 0
    #|Still == [][R!Hold]_R!vars
    #|====
    #|---- MODULE Abstract ----
    #|VARIABLES v, y
    #|vars == <<v, y>>
    #|Hold == UNCHANGED vars
    #|====
  let r = @moon-tla.check_spec_sources(src, "INVARIANT Safe\nPROPERTY Still")
  assert_eq(r.status, Ok)
  assert_eq(r.distinct_states, 2)
  assert_eq(r.states_generated, 5)
}
