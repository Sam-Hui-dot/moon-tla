///|
test "T22: local sets and operator arguments shadow built-in membership" {
  let src =
    #|---- MODULE ShadowSets ----
    #|EXTENDS Naturals, Sequences, FiniteSets
    #|VARIABLE x
    #|Init == x = 0
    #|Next == UNCHANGED x
    #|Zero(S) == {0}
    #|Apply(Seq(_)) == 0 \in Seq({1}) /\ <<1>> \notin Seq({1})
    #|Local == LET Seq(S) == {0} Nat == {9}
    #|         IN <<Seq({1}), 0 \in Seq({1}), <<1>> \in Seq({1}), 0 \in Nat, 9 \in Nat>>
    #|Safe == /\ Local = <<{0}, TRUE, FALSE, FALSE, TRUE>>
    #|        /\ Apply(Zero)
    #|        /\ LET Nat == {9} Seq(S) == {0}
    #|           IN IsFiniteSet(Nat) /\ IsFiniteSet(Seq({1})) /\ {9} \subseteq Nat
    #|        /\ \A Nat \in {{9}} : 0 \notin Nat /\ Nat = {9}
    #|        /\ \A BOOLEAN \in {{1}} : 1 \in BOOLEAN
    #|====
  let res = @moon-tla.check_spec_sources(
    src, "INIT Init\nNEXT Next\nINVARIANT Safe",
  )
  assert_eq(res.status, Ok)
}

///|
test "T22: checker and trace replay resolve EmptyBag before quantified locals" {
  let src =
    #|---- MODULE ReservedBag ----
    #|EXTENDS Naturals, Bags
    #|VARIABLE x
    #|Init == x = 0
    #|Next == UNCHANGED x
    #|Safe == \A EmptyBag \in {1} : EmptyBag \in Nat
    #|====
  let cfg = "INIT Init\nNEXT Next\nINVARIANT Safe"
  let res = @moon-tla.check_spec_sources(src, cfg)
  assert_eq(res.status, InvariantViolation("Safe"))
  let replay = @moon-tla.validate_trace_sources(
    src,
    @moon-tla.export_trace_itf_json(res),
    cfg_source=cfg,
  )
  guard replay.failure is Some(failure) else { fail("expected Safe violation") }
  assert_eq(failure.step, 0)
  assert_eq(failure.reason, "INVARIANT Safe is false")
}
