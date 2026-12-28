///|
test "T22: inner LET and operator arguments hide outer definitions" {
  let source =
    #|---- MODULE Shadow ----
    #|F(n) == n + 100
    #|Apply(F(_), n) == F(n)
    #|Mask(F(_)) == LET X == 8 F(i) == X + i IN F(1)
    #|Result == LET F(n) == n + 2
    #|              G(n) == n + 3
    #|          IN <<Apply(G, 1), Mask(G), LET F(n) == n IN F(1), F(1)>>
    #|====
  let ctx = build_eval_ctx(parse_module(source), default_config())
  assert_eq(
    eval_expr(ctx, Ident("Result")),
    Tuple([Int(4L), Int(9L), Int(1L), Int(3L)]),
  )
}
