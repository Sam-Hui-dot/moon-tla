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

///|
test "T22: compiled record membership keeps key order, empty domains and lazy fallback" {
  let source =
    #|---- MODULE Types ----
    #|EXTENDS Integers, Sequences
    #|VARIABLES f, x
    #|Item == [z : Seq(Nat), a : Nat \cup {-1}]
    #|Good == /\ f \in [{2, 1} -> Item]
    #|        /\ x \in 1..Len(f[1].z)
    #|        /\ x = 1 \/ (1 \div 0 = 1)
    #|Cycle == Cycle
    #|====
  let ctx = build_eval_ctx(parse_module(source), default_config())
  guard prepare_invariant(ctx, "Good") is InvariantPredicate(_, check) else {
    fail("expected mixed membership plan")
  }
  let record = eval_expr(ctx, parse_expr_str("[z |-> <<0>>, a |-> -1]"))
  let empty = eval_expr(ctx, parse_expr_str("[a |-> 3, z |-> <<>>]"))
  assert_true(check([Tuple([record, empty]), Int(1L)]))
  assert_false(check([Tuple([empty, record]), Int(1L)]))
  assert_false(check([Tuple([record]), Int(1L)]))
  assert_false(check([Tuple([record, Int(0L)]), Int(2L)]))
  assert_true(search_membership(ctx, Ident("Cycle"), { val: 10, }) is None)
  guard search_membership(ctx, parse_expr_str("[{} -> Item]"), { val: 64, })
    is Some(accepts) else {
    fail("expected empty function domain")
  }
  assert_true(accepts(Tuple([])))
  assert_false(accepts(Tuple([record])))
  let shadow = ctx.with_local("Item", Set([Int(9L)]))
  guard search_membership(shadow, Ident("Item"), { val: 16, })
    is Some(bound_set) else {
    fail("expected local set")
  }
  assert_true(bound_set(Int(9L)))
  assert_false(bound_set(record))
}

///|
test "T22: LET value reuse respects prime, EXCEPT @, binders and a dead branch" {
  let source =
    #|---- MODULE Values ----
    #|VARIABLE x
    #|Read == LET V == x
    #|            Bad == 1 \div 0
    #|        IN <<V, V, V', IF V = 1 THEN V ELSE Bad>>
    #|Update == LET Old == @
    #|              Twice == Old + Old
    #|          IN [<<[a |-> 2], [a |-> 5]>> EXCEPT ![1].a = Twice, ![2].a = Twice]
    #|====
  let base = build_eval_ctx(parse_module(source), default_config())
  let ctx = { ..base, curr: Some([Int(1L)]), next: Some([Some(Int(7L))]), }
  assert_eq(
    eval_expr(ctx, Ident("Read")),
    Tuple([Int(1L), Int(1L), Int(7L), Int(1L)]),
  )
  assert_eq(
    eval_expr(ctx, Ident("Update")),
    eval_expr(ctx, parse_expr_str("<<[a |-> 4], [a |-> 10]>>")),
  )
  let expr = parse_expr_str(
    "LET Y == i Z == Y + Y IN <<Y, Z, [i \\in 2..3 |-> Z]>>",
  )
  assert_eq(
    eval_expr(ctx.with_local("i", Int(1L)), expr),
    Tuple([Int(1L), Int(2L), Func([(Int(2L), Int(4L)), (Int(3L), Int(6L))])]),
  )
}
