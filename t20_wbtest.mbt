///|
test "T20: named record sets with infinite codomains remain symbolic under subset inclusion" {
  let ctx = build_eval_ctx(
    parse_module(
      (
        #|---- MODULE Boxes ----
        #|EXTENDS Integers
        #|Boxes == [age : Int, payload : [id : Nat]]
        #|Alias == Boxes
        #|====
      ),
    ),
    default_config(),
  )
  for (id, expected) in [("0", true), ("-1", false)] {
    let expr = parse_expr_str(
      "{[age |-> -1, payload |-> [id |-> \{id}]]} \\subseteq Alias",
    )
    assert_eq(eval_expr(ctx, expr), Bool(expected))
  }
}

///|
test "T20: universal constraint on an assigned successor filters once" {
  let src =
    #|---- MODULE Guard ----
    #|VARIABLE x
    #|Init == x = 0
    #|Next == /\ x' \in {0,1}
    #|        /\ \A i \in {1,2} : (x' = 0 \/ x' < i)
    #|====
  let res = check_spec_sources(src, "INIT Init\nNEXT Next")
  assert_eq((res.distinct_states, res.states_generated), (1, 2))
}

///|
test "T20: a refinement edge keeps projections apart under prime and nested ENABLED" {
  let ctx = build_eval_ctx(
    parse_module(
      (
        #|---- MODULE Project ----
        #|VARIABLE f
        #|D == {"a"}
        #|P == [k \in D |-> f[k].v]
        #|Q == [k \in D |-> f[k].w]
        #|Edge == /\ P["a"] = 1 /\ P'["a"] = 2
        #|        /\ Q["a"] = 3 /\ P["a"] = 1
        #|        /\ P'["a"] = 2 /\ UNCHANGED Q
        #|        /\ ENABLED (f' = f /\ P' = P)
        #|====
      ),
    ),
    default_config(),
  )
  fn state(n : Int64) -> Array[TlaVal] {
    [Func([(Str("a"), Func([(Str("v"), Int(n)), (Str("w"), Int(3L))]))])]
  }
  let edge = ctx.lookup_op("Edge").unwrap().body
  assert_true(eval_edge_pred_ctx(ctx, state(1L), state(2L), edge, "Edge"))
  assert_false(eval_edge_pred_ctx(ctx, state(2L), state(1L), edge, "Edge"))
}
