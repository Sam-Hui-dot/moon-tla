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
