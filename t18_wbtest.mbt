///|
test "t18 wb: LET INSTANCE desugars to LetIn and prunes unreachable defs" {
  let src =
    #|---- MODULE Main ----
    #|VARIABLE x
    #|Init == x = 0
    #|Next ==
    #|  LET L == INSTANCE Lib WITH Off <- 1
    #|  IN x' = L!Inc(x) /\ x < 2
    #|====
    #|---- MODULE Lib ----
    #|CONSTANT Off
    #|LOCAL Helper(v) == v + Off
    #|Inc(v) == Helper(v)
    #|UnusedA == 100
    #|UnusedB == UnusedA + 1
    #|====
  let mods = parse_modules(src)
  let lib_mods : Map[String, TlaModule] = Map([])
  for m in mods {
    lib_mods[m.name] = m
  }
  assert_eq(mods[0].referenced_modules(), ["Lib"])
  let expanded = expand_instances(mods[0], lib_mods)
  guard expanded.find_def("Next") is Some(next_def) else {
    fail("missing Next")
  }
  guard next_def.body is LetIn(local_defs, _) else {
    fail("expected LetInst to lower into LetIn")
  }
  let names = local_defs.map(d => d.name)
  assert_true(names.contains("L!Inc"))
  assert_true(names.iter().any(n => n.contains("Helper")))
  assert_false(names.contains("L!UnusedA"))
  assert_false(names.contains("L!UnusedB"))
}

///|
test "t18 wb: nested submodules with identical names in different modules do not collide" {
  let mod_a =
    #|---- MODULE ModA ----
    #|---- MODULE Inner ----
    #|Val == 10
    #|====
    #|LOCAL I == INSTANCE Inner
    #|GetA == I!Val
    #|====
  let mod_b =
    #|---- MODULE ModB ----
    #|---- MODULE Inner ----
    #|Val == 20
    #|====
    #|LOCAL I == INSTANCE Inner
    #|GetB == I!Val
    #|====
  let main =
    #|---- MODULE Main ----
    #|EXTENDS ModA, ModB
    #|VARIABLE x
    #|Init == x = GetA + GetB
    #|Next == UNCHANGED x
    #|Inv == x = 30
    #|====
  let r = check_spec_sources_with_modules(
    main,
    "INIT Init\nNEXT Next\nINVARIANT Inv",
    [mod_a, mod_b],
  )
  assert_eq(r.status, Ok)
  assert_eq(r.distinct_states, 1)
}

///|
test "t18 wb: QualifiedCall enforces per-segment arity even when total arg count matches" {
  let src =
    #|---- MODULE Main ----
    #|VARIABLE x
    #|M(a, b) == INSTANCE Sub WITH A <- a, B <- b
    #|Init == x = M(1)!Add(2, 3)
    #|Next == UNCHANGED x
    #|====
    #|---- MODULE Sub ----
    #|CONSTANTS A, B
    #|Add(c) == A + B + c
    #|====
  let outcome : Result[CheckResult, TlaError] = Ok(
    check_spec_sources(src, "INIT Init\nNEXT Next"),
  ) catch {
    e => Err(e)
  }
  guard outcome is Err(CheckError(msg)) else {
    fail("expected CheckError on instance segment arity mismatch")
  }
  assert_true(msg.contains("instance 'M' expects 2 args, got 1"))
}

///|
test "t18 wb: symbolic subseteq avoids enumerating infinite sets" {
  let expr1 = parse_expr_str("{1, 2, 3} \\subseteq {n \\in Nat : n > 0}")
  assert_eq(eval_expr_standalone(expr1), Bool(true))
  let expr2 = parse_expr_str("{0, 1} \\subseteq {n \\in Nat : n > 0}")
  assert_eq(eval_expr_standalone(expr2), Bool(false))
  let expr3 = parse_expr_str("{<<1, 2>>, <<>>} \\subseteq Seq(Nat)")
  assert_eq(eval_expr_standalone(expr3), Bool(true))
}
