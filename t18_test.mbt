///|
test "t18: LET local INSTANCE captures outer bindings, shadows aliases, and supports cfg override delegation" {
  let lib =
    #|---- MODULE BaseRule ----
    #|VARIABLE x
    #|Allowed(v) == v <= 1
    #|Init == x = 0
    #|Next == IF Allowed(x) THEN x' = x + 1 ELSE UNCHANGED x
    #|Safe == x <= 2
    #|====
  let mc =
    #|---- MODULE MCRule ----
    #|EXTENDS BaseRule
    #|RelaxedAllowed(v) ==
    #|  LET B == INSTANCE BaseRule IN
    #|  \/ B!Allowed(v)
    #|  \/ v = 2
    #|====
  let cfg_ok =
    #|INIT Init
    #|NEXT Next
    #|INVARIANT Safe
  let ok_res = @moon-tla.check_spec_sources_with_modules(mc, cfg_ok, [lib])
  assert_eq(ok_res.status, Ok)
  assert_eq(ok_res.distinct_states, 3)

  let cfg_override =
    #|INIT Init
    #|NEXT Next
    #|CONSTANT Allowed <- RelaxedAllowed
    #|INVARIANT Safe
  let fail_res = @moon-tla.check_spec_sources_with_modules(mc, cfg_override, [
    lib,
  ])
  assert_eq(fail_res.status, InvariantViolation("Safe"))
  assert_eq(fail_res.distinct_states, 4)
}

///|
test "t18: LET local INSTANCE shadowing outer instance and capturing outer LET/params" {
  let src =
    #|---- MODULE Main ----
    #|EXTENDS Integers
    #|VARIABLE res
    #|M == INSTANCE Box WITH V <- 100
    #|Compute(base) ==
    #|  LET shift == base + 1
    #|      M(k) == INSTANCE Box WITH V <- shift + k
    #|  IN M(5)!Get + (LET M == INSTANCE Box WITH V <- 2 IN M!Get)
    #|Init == res = Compute(10) + M!Get
    #|Next == UNCHANGED res
    #|Inv == res = 118
    #|====
    #|---- MODULE Box ----
    #|CONSTANT V
    #|Get == V
    #|====
  let r = @moon-tla.check_spec_sources(
    src, "INIT Init\nNEXT Next\nINVARIANT Inv",
  )
  assert_eq(r.status, Ok)
  assert_eq(r.distinct_states, 1)
}

///|
test "t18: LET local INSTANCE inside action and nested LET INSTANCE chains" {
  let src =
    #|---- MODULE Main ----
    #|EXTENDS Integers
    #|VARIABLE x
    #|Init == x = 0
    #|Next ==
    #|  LET S(v) == INSTANCE Stepper
    #|  IN x < 3 /\ S(x)!Inc
    #|Bound == x <= 3
    #|====
    #|---- MODULE Stepper ----
    #|EXTENDS Integers
    #|VARIABLE v
    #|Inc ==
    #|  LET D == INSTANCE Delta WITH Step <- 1
    #|  IN v' = v + D!Amount
    #|====
    #|---- MODULE Delta ----
    #|CONSTANT Step
    #|Amount == Step
    #|====
  let r = @moon-tla.check_spec_sources(
    src, "INIT Init\nNEXT Next\nINVARIANT Bound\nCHECK_DEADLOCK FALSE",
  )
  assert_eq(r.status, Ok)
  assert_eq(r.distinct_states, 4)
  assert_eq(r.diameter, 4)
}

///|
test "t18: LET local INSTANCE rejects cycles, duplicate aliases, and missing modules" {
  let self_cycle =
    #|---- MODULE Self ----
    #|VARIABLE x
    #|Init == LET S == INSTANCE Self IN x = 0
    #|Next == UNCHANGED x
    #|====
  let r1 = Ok(@moon-tla.check_spec_sources(self_cycle, "INIT Init\nNEXT Next")) catch {
    e => Err(e)
  }
  guard r1 is Err(@moon-tla.CheckError(m1)) else {
    fail("expected cycle error")
  }
  assert_true(m1.contains("cyclic INSTANCE: Self -> Self"))

  let mutual_cycle =
    #|---- MODULE A ----
    #|VARIABLE x
    #|Init == LET BRef == INSTANCE B IN x = BRef!Val
    #|Next == UNCHANGED x
    #|====
    #|---- MODULE B ----
    #|Val == LET ARef == INSTANCE A IN 1
    #|====
  let r2 = Ok(
    @moon-tla.check_spec_sources(mutual_cycle, "INIT Init\nNEXT Next"),
  ) catch {
    e => Err(e)
  }
  guard r2 is Err(@moon-tla.CheckError(m2)) else {
    fail("expected mutual cycle error")
  }
  assert_true(m2.contains("cyclic INSTANCE: A -> B -> A"))

  let dup_alias =
    #|---- MODULE Dup ----
    #|VARIABLE x
    #|Init ==
    #|  LET M == INSTANCE Box WITH V <- 1
    #|      M == INSTANCE Box WITH V <- 2
    #|  IN x = M!Get
    #|Next == UNCHANGED x
    #|====
    #|---- MODULE Box ----
    #|CONSTANT V
    #|Get == V
    #|====
  let r3 = Ok(@moon-tla.check_spec_sources(dup_alias, "INIT Init\nNEXT Next")) catch {
    e => Err(e)
  }
  guard r3 is Err(@moon-tla.CheckError(m3)) else {
    fail("expected duplicate alias error")
  }
  assert_true(m3.contains("duplicate local INSTANCE alias 'M'"))

  let missing =
    #|---- MODULE Miss ----
    #|VARIABLE x
    #|Init == LET M == INSTANCE NoSuchMod IN x = M!A
    #|Next == UNCHANGED x
    #|====
  let r4 = Ok(@moon-tla.check_spec_sources(missing, "INIT Init\nNEXT Next")) catch {
    e => Err(e)
  }
  guard r4 is Err(@moon-tla.CheckError(m4)) else {
    fail("expected missing module error")
  }
  assert_true(m4.contains("not found"))
}

///|
test "t18: built-in binary and unary operators as higher-order operator arguments" {
  let src =
    #|---- MODULE OpArgs ----
    #|EXTENDS Integers, Sequences, FiniteSets, Folds
    #|VARIABLE ok
    #|Apply1(op(_), a) == op(a)
    #|Apply2(op(_, _), a, b) == op(a, b)
    #|Forward2(op(_, _), s, base) == FoldSet(op, base, s)
    #|ReduceSetLocal(op(_, _), set, base) ==
    #|  LET iter[s \in SUBSET set] ==
    #|        IF s = {} THEN base
    #|        ELSE LET x == CHOOSE x \in s : TRUE
    #|             IN op(x, iter[s \ {x}])
    #|  IN iter[set]
    #|INTERSECTION(S) == ReduceSetLocal(\intersect, S, UNION S)
    #|Init ==
    #|  ok = (
    #|    /\ INTERSECTION({{1, 2, 3}, {2, 3, 4}, {0, 2, 3}}) = {2, 3}
    #|    /\ Forward2(\intersect, {{1, 2}, {2, 3}}, {1, 2, 3}) = {2}
    #|    /\ FoldSet(\union, {}, {{1}, {2, 3}}) = {1, 2, 3}
    #|    /\ FoldSet(+, 0, {1, 2, 3, 4}) = 10
    #|    /\ FoldSet( *, 1, {2, 3, 4}) = 24
    #|    /\ FoldLeft(-, 10, <<1, 2, 3>>) = 4
    #|    /\ FoldLeft(\o, <<>>, <<<<1>>, <<2, 3>>>>) = <<1, 2, 3>>
    #|    /\ FoldSet(/\, TRUE, {TRUE, TRUE}) = TRUE
    #|    /\ FoldSet(\/, FALSE, {FALSE, TRUE}) = TRUE
    #|    /\ Apply2(\subseteq, {1, 2}, {1, 2, 3}) = TRUE
    #|    /\ Apply2(\, {1, 2, 3}, {2}) = {1, 3}
    #|    /\ SortSeq(<<3, 1, 2>>, <) = <<1, 2, 3>>
    #|    /\ SelectSeq(<<TRUE, FALSE, TRUE>>, ~) = <<FALSE>>
    #|    /\ Apply1(~, FALSE) = TRUE
    #|    /\ Apply1(-., 7) = -7
    #|    /\ Apply1(UNION, {{1}, {2}}) = {1, 2}
    #|    /\ Apply1(DOMAIN, <<10, 20>>) = {1, 2}
    #|    /\ Apply1(SUBSET, {1}) = {{}, {1}}
    #|  )
    #|Next == UNCHANGED ok
    #|Inv == ok = TRUE
    #|====
  let r = @moon-tla.check_spec_sources(
    src, "INIT Init\nNEXT Next\nINVARIANT Inv",
  )
  assert_eq(r.status, Ok)
  assert_eq(r.distinct_states, 1)
}

///|
test "t18: operator arguments preserve unary prefix parsing, reject arity mismatch and bad infix" {
  let bad_syntax = Ok(@moon-tla.parse_expr_str("1 + * 2")) catch { e => Err(e) }
  assert_true(bad_syntax is Err(@moon-tla.ParseError(_)))

  let prefix_ok =
    #|---- MODULE PrefixInCall ----
    #|EXTENDS Integers
    #|VARIABLE v
    #|Pair(a, b) == <<a, b>>
    #|Init == v = Pair(-3, ~FALSE)
    #|Next == UNCHANGED v
    #|Inv == v = <<-3, TRUE>>
    #|====
  assert_eq(
    @moon-tla.check_spec_sources(
      prefix_ok, "INIT Init\nNEXT Next\nINVARIANT Inv",
    ).status,
    Ok,
  )

  let wrong_arity_bin_to_unary =
    #|---- MODULE WrongArity1 ----
    #|VARIABLE x
    #|Apply1(op(_), a) == op(a)
    #|Init == x = Apply1(\intersect, {1})
    #|Next == UNCHANGED x
    #|====
  let e1 = Ok(
    @moon-tla.check_spec_sources(
      wrong_arity_bin_to_unary, "INIT Init\nNEXT Next",
    ),
  ) catch {
    e => Err(e)
  }
  assert_true(e1 is Err(@moon-tla.EvalError(_)))

  let wrong_arity_unary_to_bin =
    #|---- MODULE WrongArity2 ----
    #|EXTENDS Folds
    #|VARIABLE x
    #|Init == x = FoldSet(~, TRUE, {TRUE})
    #|Next == UNCHANGED x
    #|====
  let e2 = Ok(
    @moon-tla.check_spec_sources(
      wrong_arity_unary_to_bin, "INIT Init\nNEXT Next",
    ),
  ) catch {
    e => Err(e)
  }
  assert_true(e2 is Err(@moon-tla.EvalError(_)))

  let with_builtin =
    #|---- MODULE WithBuiltin ----
    #|VARIABLE x
    #|C == INSTANCE Combine WITH Op <- \intersect
    #|Init == x = C!Run({1, 2}, {2, 3})
    #|Next == UNCHANGED x
    #|Inv == x = {2}
    #|====
    #|---- MODULE Combine ----
    #|CONSTANT Op(_, _)
    #|Run(a, b) == Op(a, b)
    #|====
  assert_eq(
    @moon-tla.check_spec_sources(
      with_builtin, "INIT Init\nNEXT Next\nINVARIANT Inv",
    ).status,
    Ok,
  )
}

///|
test "t18: parameterized nested INSTANCE chains, capture avoidance, and submodule instantiation" {
  let src =
    #|---- MODULE Main ----
    #|EXTENDS Integers
    #|VARIABLE x
    #|A(p) == INSTANCE Mid WITH P <- p
    #|Init == x = A(10)!B(20)!Compute(5) + A(3)!Wrap(4)
    #|Next == UNCHANGED x
    #|Inv == x = 42
    #|====
    #|---- MODULE Mid ----
    #|EXTENDS Integers
    #|CONSTANT P
    #|B(q) == INSTANCE Leaf WITH Q <- P + q
    #|Wrap(r) == B(r)!Compute(0)
    #|====
    #|---- MODULE Leaf ----
    #|EXTENDS Integers
    #|CONSTANT Q
    #|q == 1000
    #|Compute(p) == LET P == 999 IN Q + p
    #|====
  let r = @moon-tla.check_spec_sources(
    src, "INIT Init\nNEXT Next\nINVARIANT Inv",
  )
  assert_eq(r.status, Ok)
  assert_eq(r.distinct_states, 1)

  // Wrong arity on nested instance segment B must fail.
  let bad_nested =
    #|---- MODULE MainBad ----
    #|EXTENDS Integers
    #|VARIABLE x
    #|A(p) == INSTANCE Mid WITH P <- p
    #|Init == x = A(10)!B(20, 30)!Compute(5)
    #|Next == UNCHANGED x
    #|====
    #|---- MODULE Mid ----
    #|EXTENDS Integers
    #|CONSTANT P
    #|B(q) == INSTANCE Leaf WITH Q <- P + q
    #|====
    #|---- MODULE Leaf ----
    #|EXTENDS Integers
    #|CONSTANT Q
    #|Compute(p) == Q + p
    #|====
  let err = Ok(@moon-tla.check_spec_sources(bad_nested, "INIT Init\nNEXT Next")) catch {
    e => Err(e)
  }
  guard err is Err(@moon-tla.CheckError(msg)) else {
    fail("expected CheckError for bad nested instance arity")
  }
  assert_true(msg.contains("instance 'A!B' expects 1 args, got 2"))
}

///|
test "t18: nested submodule with parameterized INSTANCE and unused temporal quantifier" {
  let src =
    #|---- MODULE OuterSynodLike ----
    #|EXTENDS Naturals
    #|CONSTANT Max
    #|VARIABLE out
    #|---- MODULE Inner ----
    #|VARIABLE hidden
    #|IInit == out = 0 /\ hidden = 0
    #|IStep == hidden < Max /\ hidden' = hidden + 1 /\ out' = hidden'
    #|ISpec == IInit /\ [][IStep]_<<out, hidden>>
    #|====
    #|IS(h) == INSTANCE Inner WITH hidden <- h
    #|AbstractSpec == \EE h : IS(h)!ISpec
    #|ConcreteInit == out = 0
    #|ConcreteNext == out < Max /\ out' = out + 1
    #|ConcreteSafe == out <= Max
    #|====
  let ok = @moon-tla.check_spec_sources(
    src, "CONSTANT Max = 2\nINIT ConcreteInit\nNEXT ConcreteNext\nINVARIANT ConcreteSafe\nCHECK_DEADLOCK FALSE",
  )
  assert_eq(ok.status, Ok)
  assert_eq(ok.distinct_states, 3)

  // Calling IS(h)!IInit and IS(h)!IStep concretely with a state variable works.
  let hist =
    #|---- MODULE Hist ----
    #|EXTENDS OuterSynodLike
    #|VARIABLE h
    #|HInit == IS(h)!IInit
    #|HNext == IS(h)!IStep
    #|HInv == out = h /\ h <= Max
    #|====
  let hres = @moon-tla.check_spec_sources_with_modules(
    hist,
    "CONSTANT Max = 2\nINIT HInit\nNEXT HNext\nINVARIANT HInv\nCHECK_DEADLOCK FALSE",
    [src],
  )
  assert_eq(hres.status, Ok)
  assert_eq(hres.distinct_states, 3)

  // Checking AbstractSpec directly rejects \EE cleanly.
  let bad_prop = Ok(
    @moon-tla.check_spec_sources(
      src, "CONSTANT Max = 2\nINIT ConcreteInit\nNEXT ConcreteNext\nPROPERTY AbstractSpec\nCHECK_DEADLOCK FALSE",
    ),
  ) catch {
    e => Err(e)
  }
  guard bad_prop is Err(@moon-tla.CheckError(msg)) else {
    fail("expected CheckError on \\EE property")
  }
  assert_true(msg.contains("temporal quantifier"))
}
