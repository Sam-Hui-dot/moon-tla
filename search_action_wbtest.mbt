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
