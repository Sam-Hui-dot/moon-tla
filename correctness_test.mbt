///|
fn expect_check_error(
  src : String,
  cfg : String,
  message : String,
) -> Unit raise {
  let outcome = Ok(@moon-tla.check_spec_sources(src, cfg)) catch { e => Err(e) }
  guard outcome is Err(@moon-tla.CheckError(actual)) else {
    fail("expected a model-checking diagnostic")
  }
  assert_true(actual.contains(message))
}

///|
test "SPECIFICATION rejects duplicate box actions in either conjunct order" {
  let src =
    #|---- MODULE DuplicateBox ----
    #|VARIABLE x
    #|Init == x = 0
    #|Step1 == x' = 1
    #|Step2 == x' = 2
    #|S1 == Init /\ [][Step1]_x /\ [][Step2]_x
    #|S2 == [][Step2]_x /\ [][Step1]_x /\ Init
    #|====
  expect_check_error(src, "SPECIFICATION S1", "multiple")
  expect_check_error(src, "SPECIFICATION S2", "multiple")
}

///|
test "SPECIFICATION diagnoses unsupported always conjuncts in both orders" {
  let src =
    #|---- MODULE AlwaysClause ----
    #|VARIABLE x
    #|Init == x = 0
    #|Step == x' = 1
    #|Safe == x = 0
    #|S1 == Init /\ [][Step]_x /\ []Safe
    #|S2 == []Safe /\ [][Step]_x /\ Init
    #|====
  expect_check_error(src, "SPECIFICATION S1", "unsupported temporal conjunct")
  expect_check_error(src, "SPECIFICATION S2", "unsupported temporal conjunct")
}

///|
test "stuttering subscript must describe the complete state" {
  let src =
    #|---- MODULE StutterSubscript ----
    #|VARIABLES x, y
    #|Init == x = 0 /\ y = 0
    #|Step == x' = 1 /\ UNCHANGED y
    #|Vars == <<y, x>>
    #|Full == Init /\ [][Step]_Vars
    #|Partial == Init /\ [][Step]_x
    #|====
  expect_check_error(src, "SPECIFICATION Partial", "subscript must cover all")
  let result = @moon-tla.check_spec_sources(src, "SPECIFICATION Full")
  assert_eq(result.status, Ok)
  assert_eq(result.distinct_states, 2)
}

///|
test "deferred action uses the same LET and parameter bindings in either conjunct order" {
  let src =
    #|---- MODULE DeferredLet ----
    #|EXTENDS Integers
    #|VARIABLES x, y
    #|Init == x = 0 /\ y = 0
    #|Write(k) == LET Add(v) == v + k IN y' = Add(x')
    #|Before == (x = 0 /\ Write(7) /\ x' = 1) \/ UNCHANGED <<x, y>>
    #|After == (x = 0 /\ x' = 1 /\ Write(7)) \/ UNCHANGED <<x, y>>
    #|Inv == x = 0 \/ y = 8
    #|====
  for action in ["Before", "After"] {
    let result = @moon-tla.check_spec_sources(
      src,
      "INIT Init\nNEXT \{action}\nINVARIANT Inv",
    )
    assert_eq(result.status, Ok)
    assert_eq(result.distinct_states, 2)
  }
}

///|
test "each deferred quantified assignment retains its own binding" {
  let src =
    #|---- MODULE DeferredQuantifier ----
    #|EXTENDS Integers
    #|VARIABLES x, y
    #|Init == x = 0 /\ y = 0
    #|Next == (x = 0 /\ (\E i \in {5, 7} : y' = x' + i) /\ x' = 1) \/ UNCHANGED <<x, y>>
    #|Legal == (x = 0 /\ y = 0) \/ (x = 1 /\ y \in {6, 8})
    #|====
  let result = @moon-tla.check_spec_sources(
    src, "INIT Init\nNEXT Next\nINVARIANT Legal",
  )
  assert_eq(result.status, Ok)
  assert_eq(result.distinct_states, 3)
}

///|
test "general LTL lasso traverses WF and SF actions and replays each step" {
  let src =
    #|---- MODULE FairReplay ----
    #|VARIABLE x
    #|Init == x = 0
    #|A == x = 0 /\ x' = 1
    #|B == x = 1 /\ x' = 0
    #|Idle == UNCHANGED x
    #|Next == Idle \/ A \/ B
    #|Spec == Init /\ [][Next]_x /\ WF_x(A) /\ SF_x(B)
    #|StaysOne == <>(x = 1 /\ [](x = 1))
    #|====
  let result = @moon-tla.check_spec_sources(
    src, "SPECIFICATION Spec\nPROPERTY StaysOne",
  )
  assert_eq(result.status, LivenessViolation("StaysOne"))
  guard result.lasso_loop_start is Some(anchor) else {
    fail("expected a lasso")
  }
  let trace = result.trace
  assert_eq(trace[anchor - 1].state_id, trace[trace.length() - 1].state_id)
  let mut took_a = false
  let mut took_b = false
  for i in 1..<trace.length() {
    let before = trace[i - 1].bindings[0].value
    let after = trace[i].bindings[0].value
    match trace[i].action {
      "A" => {
        assert_eq((before, after), ("0", "1"))
        if i >= anchor {
          took_a = true
        }
      }
      "B" => {
        assert_eq((before, after), ("1", "0"))
        if i >= anchor {
          took_b = true
        }
      }
      "Stuttering" | "Idle" => assert_eq(before, after)
      _ => fail("unexpected action in the counterexample")
    }
  }
  assert_true(took_a)
  assert_true(took_b)
}

///|
test "general LTL lasso visits a state disabling an untaken weakly fair action" {
  let src =
    #|---- MODULE WeakDisabled ----
    #|VARIABLE x
    #|Init == x = 0
    #|Toggle == (x = 0 /\ x' = 1) \/ (x = 1 /\ x' = 0)
    #|Finish == x = 0 /\ x' = 2
    #|Idle == UNCHANGED x
    #|Next == Idle \/ Toggle \/ Finish
    #|Spec == Init /\ [][Next]_x /\ WF_x(Finish)
    #|Finishes == <>(x = 2 /\ [](x = 2))
    #|====
  let result = @moon-tla.check_spec_sources(
    src, "SPECIFICATION Spec\nPROPERTY Finishes",
  )
  assert_eq(result.status, LivenessViolation("Finishes"))
  guard result.lasso_loop_start is Some(anchor) else {
    fail("expected a lasso")
  }
  let cycle = result.trace[anchor - 1:]
  assert_true(cycle.iter().any(step => step.bindings[0].value == "1"))
  assert_false(cycle.iter().any(step => step.bindings[0].value == "2"))
}

///|
test "INSTANCE WITH protects substitutions from quantifiers, parameters and LET binders" {
  let src =
    #|---- MODULE UseWith ----
    #|VARIABLE x
    #|A == INSTANCE CaptureLib WITH C <- x
    #|Init == x = 7
    #|Next == UNCHANGED x
    #|Inv == A!ByQuantifier /\ A!ByParameter(1) /\ A!ByLet
    #|====
    #|---- MODULE CaptureLib ----
    #|CONSTANT C
    #|ByQuantifier == \A x \in {1} : C = 7 /\ x = 1
    #|ByParameter(x) == C = 7 /\ x = 1
    #|ByLet == LET x == 1 IN C = 7 /\ x = 1
    #|====
  let result = @moon-tla.check_spec_sources(
    src, "INIT Init\nNEXT Next\nINVARIANT Inv",
  )
  assert_eq(result.status, Ok)
}

///|
test "recursive INSTANCE reports the full module path" {
  let src =
    #|---- MODULE A ----
    #|UseB == INSTANCE B
    #|VARIABLE x
    #|Init == x = 0
    #|Next == UNCHANGED x
    #|====
    #|---- MODULE B ----
    #|UseA == INSTANCE A
    #|====
  expect_check_error(
    src, "INIT Init\nNEXT Next", "cyclic INSTANCE: A -> B -> A",
  )
}

///|
test "interval enumeration handles the signed upper endpoint and rejects enclosed overflow" {
  let edge = @moon-tla.parse_expr_str(
    "9223372036854775806..9223372036854775807",
  )
  assert_eq(
    @moon-tla.eval_expr_standalone(edge),
    Set([Int(9223372036854775806L), Int(9223372036854775807L)]),
  )
  let oversized = @moon-tla.parse_expr_str(
    "(-9223372036854775807 - 1)..9223372036854775807",
  )
  let outcome = Ok(@moon-tla.eval_expr_standalone(oversized)) catch {
    e => Err(e)
  }
  guard outcome is Err(@moon-tla.EvalError(message)) else {
    fail("expected an interval bounds error")
  }
  assert_true(message.contains("enumeration limit"))
}

///|
test "tuple get, EXCEPT and SubSeq reject indices that truncate to valid positions" {
  let tuple : @moon-tla.TlaVal = Tuple([Int(99L)])
  assert_true(@moon-tla.func_lookup(tuple, Int(4294967297L)) is None)
  for
    expression in [
      "[<<99>> EXCEPT ![4294967297] = 0]", "SubSeq(<<99>>, 4294967297, 4294967297)",
    ] {
    let parsed = @moon-tla.parse_expr_str(expression)
    let outcome = Ok(@moon-tla.eval_expr_standalone(parsed)) catch {
      e => Err(e)
    }
    assert_true(outcome is Err(@moon-tla.EvalError(_)))
  }
}

///|
test "initial states count against max_states" {
  let src =
    #|---- MODULE InitialLimit ----
    #|VARIABLE x
    #|Init == x \in {0, 1, 2}
    #|Next == UNCHANGED x
    #|====
  for limit in [0, 2] {
    let result = @moon-tla.check_spec_sources(
      src,
      "INIT Init\nNEXT Next",
      options=@moon-tla.check_options(max_states=limit),
    )
    assert_eq(result.status, StateLimitReached(limit))
    assert_eq(result.distinct_states, limit)
  }
}

///|
test "liveness uses concrete states even when the config requests symmetry" {
  let src =
    #|---- MODULE SymLiveness ----
    #|EXTENDS TLC
    #|CONSTANT Nodes
    #|VARIABLE seen
    #|Init == seen = {}
    #|Next == \E n \in Nodes : n \notin seen /\ seen' = seen \cup {n}
    #|Sym == Permutations(Nodes)
    #|Prop == <>(seen = Nodes)
    #|====
  let cfg =
    #|INIT Init
    #|NEXT Next
    #|CONSTANT Nodes = {n1, n2, n3}
    #|SYMMETRY Sym
    #|PROPERTY Prop
    #|CHECK_DEADLOCK FALSE
  let result = @moon-tla.check_spec_sources(src, cfg)
  assert_eq(result.status, LivenessViolation("Prop"))
  assert_false(result.symmetry_applied)
  assert_eq(result.distinct_states, 8)
}
