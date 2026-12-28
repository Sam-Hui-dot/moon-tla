///|
test "T21: string domains stream unique literals and respect early termination" {
  let ctx = build_eval_ctx(
    parse_module(
      "---- MODULE Choices ----\nKeys == {\"zebra\", \"zebra\", \"alpha\", \"bravo\"}\n====",
    ),
    default_config(),
  )
  let domain = parse_expr_str("Keys")
  let visited = []
  assert_false(
    visit_init_domain(ctx, domain, "keys", v => {
      visited.push(v)
      visited.length() < 2
    }),
  )
  assert_eq(visited, [Str("zebra"), Str("alpha")])
  assert_eq(
    eval_expr(ctx, domain),
    Set([Str("alpha"), Str("bravo"), Str("zebra")]),
  )
}
