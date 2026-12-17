///|
test "compiled leading guards preserve disjunctive and existential multiplicity" {
  let source =
    #|---- MODULE GuardMultiplicity ----
    #|VARIABLE x
    #|S == {1, 2}
    #|Init == x = 0
    #|Next == (x = 0 \/ x < 1) /\ (\E i \in S : i > x) /\ x' = 1
    #|====
  let module_ = parse_module(source)
  let ctx = build_eval_ctx(module_, default_config())
  let expr = ctx.lookup_op("Next").unwrap().body
  let plan = prepare_search_actions(ctx, expr, 1, compile_guards=true)
  let optimized = []
  let ordinary = []
  let curr = [TlaVal::Int(0L)]
  visit_search_actions(plan, ctx, curr, expr, ["x"], (_, state) => {
    optimized.push(state)
    true
  })
  visit_search_actions(None, ctx, curr, expr, ["x"], (_, state) => {
    ordinary.push(state)
    true
  })
  assert_eq(ordinary.length(), 4)
  assert_eq(optimized, ordinary)
}

///|
test "compiled constant reads revalidate a moving key and a shrinking domain" {
  let src =
    #|---- MODULE MovingKey ----
    #|VARIABLE f
    #|K == 2
    #|Read == f[K]
    #|====
  let ctx = build_eval_ctx(parse_module(src), default_config())
  let read = compile_search_value(ctx, ctx.lookup_op("Read").unwrap().body).unwrap()
  assert_eq(read([Func([(Int(2L), Int(7L))])]), Int(7L))
  assert_eq(read([Func([(Int(0L), Int(1L)), (Int(2L), Int(8L))])]), Int(8L))
  assert_eq(read([Tuple([Int(1L), Int(9L)])]), Int(9L))
  let missing = Result::Ok(read([Func([(Int(0L), Int(1L))])])) catch {
    e => Err(e)
  }
  assert_true(missing is Err(EvalError(_)))
}

///|
test "component fingerprint collisions compare both domain and range" {
  let memo : ComponentMemo = { slots: FixedArray::make(1, None), }
  for
    value in [
      TlaVal::Func([(Str("a"), Str("X"))]),
      Func([(Str("b"), Str("X"))]),
      Func([(Str("b"), Str("Y"))]),
      Func([(Str("b"), Str("Y"))]),
      Func([(Str("b"), Set([Int(1L)]))]),
    ] {
    assert_eq(component_fingerprint(value, Some(memo)), fingerprint_val(value))
  }
}

///|
test "T16: dynamic witnesses preserve suffix order, empty domains and early exit" {
  let source =
    #|---- MODULE Choices ----
    #|VARIABLES f, out, done
    #|Next == /\ ~done
    #|        /\ \E v \in f[0] : out' = [out EXCEPT ![0] = v]
    #|        /\ done' = TRUE
    #|        /\ UNCHANGED f
    #|====
  let m = parse_module(source)
  let ctx = build_eval_ctx(m, default_config())
  let expr = ctx.lookup_op("Next").unwrap().body
  let plan = prepare_search_actions(ctx, expr, 3, compile_guards=true)
  assert_true(
    plan is Some([Direct(_, ops)]) &&
    ops.any(op => op is ChooseUpdate(_, _, _, _)),
  )
  for dom in [TlaVal::Set([]), Set([Int(0L), Int(1L)])] {
    let curr = [
      make_func([(Int(0L), dom)]),
      make_func([(Int(0L), Int(0L))]),
      Bool(false),
    ]
    for limit in [1, 3] {
      let results = []
      for choice in [None, plan] {
        let output = []
        visit_search_actions(choice, ctx, curr, expr, m.variables, (_, v) => {
          output.push(v)
          output.length() < limit
        })
        results.push(output)
      }
      assert_eq(results[0], results[1])
    }
  }
}

///|
test "T16: static update hints revalidate keys, preserve sharing and missing-key errors" {
  let src =
    #|---- MODULE Update ----
    #|VARIABLE x
    #|Remove == [x EXCEPT ![2] = @ \ {1}]
    #|====
  let ctx = build_eval_ctx(parse_module(src), default_config())
  let expr = ctx.lookup_op("Remove").unwrap().body
  let update = compile_search_value(ctx, expr).unwrap()
  let unchanged = make_func([(Int(2L), Set([]))])
  for
    value in [
      unchanged,
      make_func([(Int(0L), Set([])), (Int(2L), Set([Int(1L)]))]),
      Tuple([Set([]), Set([Int(1L)])]),
    ] {
    assert_eq(update([value]), eval_expr({ ..ctx, curr: Some([value]), }, expr))
  }
  assert_true(physical_equal(update([unchanged]), unchanged))
  let missing = Result::Ok(update([make_func([(Int(3L), Set([]))])])) catch {
    e => Err(e)
  }
  assert_true(missing is Err(EvalError(_)))
}

///|
test "T16: implication preserves duplicate witnesses only in action context" {
  let source =
    #|---- MODULE Witness ----
    #|VARIABLE x
    #|S == {1,2}
    #|Init == x = 0
    #|Next == /\ (x = 0 => \E i \in S : i > x)
    #|        /\ x' = 1
    #|Safety == x = 0 => \E i \in S : i > x
    #|====
  for coverage in [true, false] {
    let r = check_spec_sources(
      source,
      "INVARIANT Safety",
      options=check_options(coverage~),
    )
    assert_eq(r.status, Ok)
    assert_eq(r.distinct_states, 2)
    assert_eq(r.states_generated, 4)
    assert_eq(r.graph_edges.length(), 2)
  }
}
