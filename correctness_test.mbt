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

///|
test "Init resolves variable slots from its partial state" {
  let src =
    #|---- MODULE InitDependencies ----
    #|VARIABLES x, y
    #|Init == y = x + 1 /\ x \in 1..3
    #|Next == UNCHANGED <<x, y>>
    #|Safe == y = x + 1
    #|====
  let result = @moon-tla.check_spec_sources(
    src, "INIT Init\nNEXT Next\nINVARIANT Safe",
  )
  assert_eq(result.status, Ok)
  assert_eq(result.distinct_states, 3)
}

///|
test "Init stops while enumerating independent membership constraints" {
  let src =
    #|---- MODULE InitWide ----
    #|VARIABLES x, y, z
    #|Init == /\ x \in 1..100000
    #|        /\ y \in 1..100000
    #|        /\ z = x + y
    #|Next == UNCHANGED <<x, y, z>>
    #|====
  let result = @moon-tla.check_spec_sources(
    src,
    "INIT Init\nNEXT Next",
    options=@moon-tla.check_options(max_states=7),
  )
  assert_eq(result.status, StateLimitReached(7))
  assert_eq(result.distinct_states, 7)
  assert_eq(result.states_generated, 7)
  assert_eq(result.transitions, 0)
}

///|
test "Init streams explicit Cartesian and function set domains" {
  let src =
    #|---- MODULE InitProducts ----
    #|VARIABLE x
    #|Pairs == (1..100000) \X (1..100000)
    #|InitPairs == x \in Pairs
    #|InitFunctions == x \in [1..30 -> BOOLEAN]
    #|InitRecords == x \in [a: 1..100000, b: 1..100000]
    #|Next == UNCHANGED x
    #|====
  for init in ["InitPairs", "InitFunctions", "InitRecords"] {
    let result = @moon-tla.check_spec_sources(
      src,
      "INIT \{init}\nNEXT Next",
      options=@moon-tla.check_options(max_states=3),
    )
    assert_eq(result.status, StateLimitReached(3))
    assert_eq(result.states_generated, 3)
  }
}

///|
test "Init counts completed candidates before deduplication and filters first" {
  let src =
    #|---- MODULE InitCandidateCount ----
    #|VARIABLE x
    #|Filtered == x \in 1..30 /\ x = 30
    #|Duplicated == Filtered \/ Filtered
    #|Next == UNCHANGED x
    #|====
  let options = @moon-tla.check_options(max_states=1)
  let result = @moon-tla.check_spec_sources(
    src,
    "INIT Filtered\nNEXT Next",
    options~,
  )
  assert_eq(result.status, Ok)
  assert_eq(result.states_generated, 2)
  let limited = @moon-tla.check_spec_sources(
    src,
    "INIT Duplicated\nNEXT Next",
    options~,
  )
  assert_eq(limited.status, StateLimitReached(1))
  assert_eq(limited.distinct_states, 1)
  assert_eq(limited.states_generated, 1)
}

///|
test "named assumptions are evaluated with the configured constants" {
  let src =
    #|---- MODULE NamedAssume ----
    #|CONSTANT N
    #|ASSUME Positive == N > 0
    #|VARIABLE x
    #|Init == x = N
    #|Next == UNCHANGED x
    #|====
  let cfg = "INIT Init\nNEXT Next\nCONSTANT N = "
  expect_check_error(src, cfg + "0", "ASSUME predicate evaluated to FALSE")
  assert_eq(@moon-tla.check_spec_sources(src, cfg + "1").status, Ok)
}

///|
test "cfg constant operator substitution uses the left-arrow token" {
  let src =
    #|---- MODULE CfgOverride ----
    #|CONSTANT DomainToUse
    #|VariableDomain == {1, 2}
    #|VARIABLE x
    #|Init == x \in DomainToUse
    #|Next == UNCHANGED x
    #|====
  let cfg = "INIT Init\nNEXT Next\nCONSTANT DomainToUse <- VariableDomain"
  assert_eq(@moon-tla.check_spec_sources(src, cfg).distinct_states, 2)
}

///|
test "ALIAS and POSTCONDITION delimit surrounding configuration sections" {
  let cfg = @moon-tla.parse_cfg(
    "INVARIANT Safe\nALIAS View\nPOSTCONDITION Done\nCONSTANT A",
  )
  assert_eq(cfg.invariants, ["Safe"])
  assert_eq(cfg.trace_alias, Some("View"))
  assert_eq(cfg.postcondition, Some("Done"))
  for directive in ["ALIAS", "POSTCONDITION"] {
    let duplicate = "\{directive} One\n\{directive} Two"
    let result = Ok(@moon-tla.parse_cfg(duplicate)) catch { e => Err(e) }
    guard result is Err(@moon-tla.CfgError(message)) else {
      fail("expected duplicate directive diagnostic")
    }
    assert_true(message.contains("\{directive} can appear only once"))
  }
}

///|
test "external EXTENDS must be implemented before checking" {
  let src =
    #|---- MODULE UnknownExtension ----
    #|EXTENDS External
    #|VARIABLE x
    #|Init == x = 0
    #|Next == UNCHANGED x
    #|====
  expect_check_error(
    src, "INIT Init\nNEXT Next", "unsupported EXTENDS module 'External'",
  )
}

///|
test "INSTANCE enumerates unchanged tuples with mixed mapped expressions" {
  let src =
    #|---- MODULE TupleInstance ----
    #|VARIABLES x, y, z
    #|Impl == INSTANCE Interface WITH a <- x, b <- y, c <- z + 1
    #|Init == x = 0 /\ y = 0 /\ z = 0
    #|Next == Impl!Keep /\ z' = z
    #|====
    #|---- MODULE Interface ----
    #|VARIABLES a, b, c
    #|Keep == UNCHANGED <<a, <<b, c>>>>
    #|====
  let result = @moon-tla.check_spec_sources(src, "INIT Init\nNEXT Next")
  assert_eq(result.status, Ok)
  assert_eq(result.transitions, 1)
}

///|
test "step properties can prime a named state expression" {
  let src =
    #|---- MODULE PrimedName ----
    #|VARIABLE x
    #|Count == x + 1
    #|Init == x = 1
    #|Next == x' = 0
    #|Spec == Init /\ [][Next]_x
    #|Decrease == [][Count' < Count]_x
    #|====
  let result = @moon-tla.check_spec_sources(
    src, "SPECIFICATION Spec\nPROPERTY Decrease",
  )
  assert_eq(result.status, Ok)
}

///|
test "temporal IF observes future states in the selected branch" {
  let src =
    #|---- MODULE TemporalIf ----
    #|VARIABLE x
    #|Init == x \in {0, 1}
    #|Next == x' = 1 - x
    #|Fair == Init /\ [][Next]_x /\ WF_x(Next)
    #|Unfair == Init /\ [][Next]_x
    #|EventuallyOther == IF x = 0 THEN <>(x = 1) ELSE <>(x = 0)
    #|====
  let cfg = "\nPROPERTY EventuallyOther"
  assert_eq(
    @moon-tla.check_spec_sources(src, "SPECIFICATION Fair" + cfg).status,
    Ok,
  )
  let result = @moon-tla.check_spec_sources(src, "SPECIFICATION Unfair" + cfg)
  assert_eq(result.status, LivenessViolation("EventuallyOther"))
  assert_true(result.lasso_loop_start is Some(_))
}

///|
test "EXTENDS merges a diamond and isolates each module's LOCAL names" {
  let root =
    #|---- MODULE Diamond ----
    #|EXTENDS LeftBranch, RightBranch
    #|LOCAL Start == 9
    #|Init == x = LeftStart + RightStart + Start
    #|Next == UNCHANGED x
    #|Safe == x = 14
    #|====

  let common =
    #|---- MODULE Common ----
    #|EXTENDS Naturals
    #|CONSTANT K
    #|VARIABLE x
    #|LOCAL Start == K
    #|Shared == Start
    #|====

  let left =
    #|---- MODULE LeftBranch ----
    #|EXTENDS Common
    #|LOCAL Start == 1
    #|LeftStart == Shared + Start
    #|====

  let right =
    #|---- MODULE RightBranch ----
    #|EXTENDS Common
    #|LOCAL Start == 2
    #|RightStart == Shared + Start
    #|====

  let cfg = "INIT Init\nNEXT Next\nCONSTANT K = 1\nINVARIANT Safe"
  let result = @moon-tla.check_spec_sources_with_modules(root, cfg, [
    common, left, right,
  ])
  assert_eq(result.status, Ok)
  assert_eq(result.variables, ["x"])
  assert_eq(
    @moon-tla.check_spec_sources(
      root + "\n" + common + "\n" + left + "\n" + right,
      cfg,
    ).status,
    Ok,
  )
}

///|
test "EXTENDS emits cycle and hidden operator diagnostics" {
  let cyc =
    #|---- MODULE A ----
    #|EXTENDS B
    #|VARIABLE x
    #|Init == x = 0
    #|Next == UNCHANGED x
    #|====
    #|---- MODULE B ----
    #|EXTENDS A
    #|====

  let cfg = "INIT Init\nNEXT Next"
  expect_check_error(cyc, cfg, "cyclic EXTENDS: A -> B -> A")
  let hidden =
    #|---- MODULE A ----
    #|EXTENDS B
    #|VARIABLE x
    #|Init == x = Hidden
    #|Next == UNCHANGED x
    #|====
    #|---- MODULE B ----
    #|LOCAL Hidden == 1
    #|====

  let result = Ok(@moon-tla.check_spec_sources(hidden, cfg)) catch {
    e => Err(e)
  }
  guard result is Err(@moon-tla.EvalError(message)) else {
    fail("expected inherited LOCAL operator to be hidden")
  }
  assert_true(message.contains("undefined identifier 'Hidden'"))
}

///|
test "TLC view and constraint directives preserve raw successors and concrete states" {
  let src =
    #|---- MODULE BoundedView ----
    #|EXTENDS Naturals
    #|VARIABLES x, y
    #|Init == x = 0 /\ y \in 0..1
    #|Next == \/ /\ x' = x + 1
    #|           /\ y' \in 0..1
    #|        \/ /\ x' = x
    #|           /\ y' = 1 - y
    #|Small == x <= 3
    #|Natural == x \in Nat
    #|Forward == x' > x
    #|Same == y' = y
    #|Project == x
    #|Safe == x <= 3
    #|====

  let cfg =
    #|INIT Init
    #|NEXT Next
    #|CONSTRAINTS Small Natural
    #|ACTION_CONSTRAINT Forward
    #|ACTION_CONSTRAINTS Same
    #|VIEW Project
  let res = @moon-tla.check_spec_sources(src, cfg)
  assert_eq(res.status, Ok)
  assert_eq(res.distinct_states, 4)
  assert_eq(res.states_generated, 14)
  assert_eq(res.diameter, 4)
  let violation = @moon-tla.check_spec_sources(src, cfg + "\nINVARIANT Safe")
  assert_eq(violation.status, InvariantViolation("Safe"))
  assert_eq(violation.distinct_states, 4)
  assert_eq(violation.trace.length(), 5)
  assert_eq(violation.trace[4].bindings.length(), 2)
}

///|
test "state constraints still check an excluded initial candidate" {
  let src =
    #|---- MODULE ExcludedInit ----
    #|VARIABLE x
    #|Init == x = 1
    #|Next == FALSE
    #|Empty == FALSE
    #|Safe == x = 0
    #|====

  let cfg = "INIT Init\nNEXT Next\nCONSTRAINT Empty"
  let res = @moon-tla.check_spec_sources(src, cfg)
  assert_eq(res.status, Ok)
  assert_eq(res.distinct_states, 0)
  assert_eq(res.states_generated, 1)
  let violation = @moon-tla.check_spec_sources(src, cfg + "\nINVARIANT Safe")
  assert_eq(violation.status, InvariantViolation("Safe"))
  assert_eq(violation.distinct_states, 0)
  assert_eq(violation.trace.length(), 1)
}

///|
test "action safety observes excluded transitions" {
  let src =
    #|---- MODULE ExcludedAction ----
    #|VARIABLE x
    #|Init == x = 0
    #|Next == x' = x + 1
    #|NoEdge == FALSE
    #|Step == x' = x + 2
    #|OnlyPlusTwo == [][Step]_x
    #|====

  let res = @moon-tla.check_spec_sources(
    src, "INIT Init\nNEXT Next\nACTION_CONSTRAINT NoEdge\nPROPERTY OnlyPlusTwo",
  )
  assert_eq(res.status, LivenessViolation("OnlyPlusTwo"))
  assert_eq(res.distinct_states, 1)
  assert_eq(res.states_generated, 2)
  assert_eq(res.trace.length(), 2)
}

///|
test "configuration diagnoses malformed and non-boolean constraints" {
  for
    cfg in [
      "CONSTRAINT VIEW Project", "VIEW First\nVIEW Second", "ACTION_CONSTRAINT",
    ] {
    let result = Ok(@moon-tla.parse_cfg(cfg)) catch { e => Err(e) }
    assert_true(result is Err(@moon-tla.CfgError(_)))
  }
  let src =
    #|---- MODULE InvalidFilter ----
    #|VARIABLE x
    #|Init == x = 0
    #|Next == UNCHANGED x
    #|Param(a) == a
    #|Number == 1
    #|====

  let cfg = "INIT Init\nNEXT Next\n"
  let bad_view = Ok(@moon-tla.check_spec_sources(src, cfg + "VIEW Param")) catch {
    e => Err(e)
  }
  assert_true(bad_view is Err(@moon-tla.CfgError(_)))
  let bad_constraint = Ok(
    @moon-tla.check_spec_sources(src, cfg + "CONSTRAINT Number"),
  ) catch {
    e => Err(e)
  }
  assert_true(bad_constraint is Err(@moon-tla.EvalError(_)))
}

///|
test "higher-order calls capture lexical values and can forward operators" {
  let src =
    #|---- MODULE HigherOrder ----
    #|EXTENDS Naturals, Sequences, TLC
    #|VARIABLE x
    #|Apply(F(_), n) == F(n)
    #|Forward(G(_), n) == Apply(G, n)
    #|Test ==
    #|  LET offset == 4
    #|      Local(n) == n + offset
    #|      WithOffset(Op(_), offset) == Forward(Op, 1) + offset
    #|  IN /\ WithOffset(Local, 10) = 15
    #|     /\ SelectSeq(<<1, 2, 3, 4>>, LAMBDA n : n % 2 = 0) = <<2, 4>>
    #|     /\ SortSeq(<<3, 1, 2>>, LAMBDA a, b : a < b) = <<1, 2, 3>>
    #|Init == x = 0
    #|Advance(v) == v' = v + 1
    #|Next == x < 2 /\ Advance(x)
    #|Bad == Forward(LAMBDA a, b : a + b, 1) = 1
    #|====

  let cfg = "INIT Init\nNEXT Next\nCHECK_DEADLOCK FALSE\nINVARIANT "
  let res = @moon-tla.check_spec_sources(src, cfg + "Test")
  assert_eq(res.status, Ok)
  assert_eq(res.distinct_states, 3)
  let invalid = Ok(@moon-tla.check_spec_sources(src, cfg + "Bad")) catch {
    e => Err(e)
  }
  assert_true(invalid is Err(@moon-tla.EvalError(_)))
}

///|
test "bag and finite-set helpers implement finite multiset arithmetic" {
  let expr =
    #|LET a == "x" :> 2
    #|    b == "x" :> 1 @@ "y" :> 3
    #|IN /\ BagCardinality(a (+) b) = 6
    #|   /\ a (-) b = ("x" :> 1)
    #|   /\ a \sqsubseteq (a (+) b)
    #|   /\ Cardinality(SubBag(a (+) b)) = 16
    #|   /\ BagOfAll(LAMBDA v : "z", a (+) b) = ("z" :> 6)
    #|   /\ ~IsFiniteSet(Nat)
    #|   /\ IsFiniteSet(Seq({}))
  assert_eq(
    @moon-tla.eval_expr_standalone(@moon-tla.parse_expr_str(expr)),
    Bool(true),
  )
}
