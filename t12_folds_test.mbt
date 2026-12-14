///|
fn fold_value(expression : String) -> @moon-tla.TlaVal raise @moon-tla.TlaError {
  @moon-tla.eval_expr_standalone(@moon-tla.parse_expr_str(expression))
}

///|
test "Folds uses a right-associated choice order, named and forwarded LAMBDAs" {
  let source =
    #|---- MODULE FoldChecks ----
    #|EXTENDS Folds, SequencesExt, Functions, FiniteSetsExt
    #|VARIABLE n
    #|Init == n = 1
    #|Next == n' = 3
    #|Pair(a,b) == <<a,b>>
    #|ChooseLast(s) == Max(s)
    #|Forward(op(_,_), transform(_), s) ==
    #|   MapThenFoldSet(op, 0, transform, ChooseLast, s)
    #|Check(k) ==
    #|   LET Offset(x) == x + k
    #|       Sum(a,b) == a+b+k
    #|   IN /\ Forward(Pair, LAMBDA x : x+k, {1,3,2}) = <<3+k,<<2+k,<<1+k,0>>>>>>
    #|      /\ Forward(Sum, Offset, {1,2}) = 3 + 4*k
    #|      /\ FoldSet(LAMBDA a,b: a+b+k, 0, {1,2}) = 3 + 2*k
    #|Expected ==
    #|   /\ Check(n)
    #|   /\ FoldSet(Pair,0,{{1,2},{3}}) = <<{3},<<{1,2},0>>>>
    #|   /\ FoldSet(Pair,0,{<<1,2>>,<<3>>}) = <<<<3>>,<<<<1,2>>,0>>>>
    #|   /\ MapThenFoldSet(Pair,0,LAMBDA x:x,LAMBDA s:CHOOSE x \in s:TRUE,{{1,2},{3}}) = <<{3},<<{1,2},0>>>>
    #|   /\ FoldFunction(Pair,0,[i \in {{1,2},{3}} |-> Cardinality(i)]) = <<1,<<2,0>>>>
    #|   /\ FoldSet(Pair,0,{3,1,2,1}) = Pair(1,Pair(2,Pair(3,0)))
    #|   /\ FoldFunction(Pair,0,<<3,1,2>>) = Pair(3,Pair(1,Pair(2,0)))
    #|   /\ FoldFunctionOnSet(Pair,0,[i \in 2..6 |-> 2*i],{5,2}) = Pair(4,Pair(10,0))
    #|   /\ FoldFunction(+,0,[a |-> 2,b |-> 2]) = 4
    #|   /\ FoldLeft(Pair,0,<<1,2,3>>) = Pair(Pair(Pair(0,1),2),3)
    #|   /\ FoldRight(Pair,<<1,2,3>>,0) = Pair(1,Pair(2,Pair(3,0)))
    #|   /\ FoldLeft(Append,<<>>,<<1,2>>) = <<1,2>>
    #|   /\ FoldRight(Cons,<<1,2>>,<<>>) = <<1,2>>
    #|====
  let r = @moon-tla.check_spec_sources(source, "INVARIANT Expected")
  assert_eq(r.status, Ok)
  assert_eq(r.distinct_states, 2)
}

///|
test "folds are equivalent to the explicit recursive CommunityModules definition" {
  let source =
    #|---- MODULE Reference ----
    #|EXTENDS Folds, SequencesExt, Functions, FiniteSetsExt
    #|VARIABLE x
    #|Init == x = 0
    #|Next == UNCHANGED x
    #|Ref(op(_,_), base, f(_), choose(_), S) ==
    #|  LET iter[s \in SUBSET S] ==
    #|    IF s = {} THEN base
    #|    ELSE LET v == choose(s) IN op(f(v),iter[s \ {v}])
    #|  IN iter[S]
    #|Pair(a,b) == <<a,b>>
    #|Id(i) == i
    #|Square(i) == i*i
    #|Expected ==
    #|  \A s \in SUBSET (1..4) :
    #|    /\ FoldSet(Pair,0,s) = Ref(Pair,0,Id,Min,s)
    #|    /\ MapThenFoldSet(Pair,0,Square,Max,s) = Ref(Pair,0,Square,Max,s)
    #|    /\ FoldFunctionOnSet(Pair,0,<<1,4,9,16>>,s) = Ref(Pair,0,Square,Min,s)
    #|    /\ FoldFunction(Pair,0,[i \in s |-> i*i]) = Ref(Pair,0,Square,Min,s)
    #|    /\ Quantify(s,LAMBDA i: i > 2) = Cardinality({i \in s: i > 2})
    #|====
  assert_eq(
    @moon-tla.check_spec_sources(source, "INVARIANT Expected").status,
    Ok,
  )
}

///|
test "empty fold identities never evaluate the operator body" {
  for
    expression in [
      "FoldSet(+,17,{})", "FoldFunction(+,17,<<>>)", "FoldFunctionOnSet(+,17,<<1>>, {})",
      "MapThenFoldSet(+,17,Head,Min,{})", "FoldSeq(+,17,<<>>)", "FoldLeft(+,17,<<>>)",
      "FoldRight(+,<<>>,17)",
    ] {
    assert_eq(fold_value(expression), Int(17L))
  }
  assert_eq(fold_value("FoldSet(+,0,1..1000)"), Int(500500L))
}

///|
test "k-subsets equal filtered power sets and avoid materializing large powersets" {
  for k in -1..<7 {
    assert_eq(
      fold_value("Ksubsets(1..5,\{k})"),
      fold_value("{s \\in SUBSET (1..5): Cardinality(s) = \{k}}"),
    )
  }
  assert_eq(fold_value("kSubset(0,{})"), Set([Set([])]))
  assert_eq(fold_value("Cardinality(kSubset(2,1..100))"), Int(4950L))
  assert_eq(fold_value("Quantify({},LAMBDA x: x = 1)"), Int(0L))
}

///|
test "sequence searches return indexes and edits retain unrelated elements" {
  let seq = "<<3,1,3,2>>"
  assert_eq(fold_value("SelectInSubSeq(\{seq},LAMBDA i: i = 3)"), Int(1L))
  assert_eq(fold_value("SelectInSubSeq(\{seq},2,4,LAMBDA i: i = 3)"), Int(3L))
  assert_eq(fold_value("SelectInSeq(<<>>,LAMBDA i: TRUE)"), Int(0L))
  assert_eq(fold_value("SelectInSubSeq(\{seq},LAMBDA i: FALSE)"), Int(0L))
  assert_eq(fold_value("SelectInSubSeq(\{seq},3,2,LAMBDA i: TRUE)"), Int(0L))
  assert_eq(
    fold_value("ReplaceAt(\{seq},3,9)"),
    fold_value("[\{seq} EXCEPT ![3] = 9]"),
  )
  assert_eq(fold_value("ReplaceAt(\{seq},5,9)"), fold_value(seq))
  assert_eq(
    fold_value("Remove(\{seq},3)"),
    fold_value("SelectSeq(\{seq},LAMBDA i: i # 3)"),
  )
  assert_eq(fold_value("Remove(<<>>,2)"), Tuple([]))
  assert_eq(fold_value("SetToSeqs({})"), Set([Tuple([])]))
  assert_eq(
    fold_value("SetToSeqs({3,5,7})"),
    fold_value(
      "{f \\in [1..3 -> {3,5,7}]: \\A i,j \\in 1..3: i # j => f[i] # f[j]}",
    ),
  )
}

///|
test "ill-typed, non-shrinking and excessive enumerations fail explicitly" {
  for
    pair in [
      ("FoldSet(Head,0,{})", "arity 2"),
      ("FoldFunctionOnSet(+,0,<<1>>,{2})", "outside function domain"),
      ("MapThenFoldSet(+,0,Len,LAMBDA s: 3,{1})", "non-member"),
      ("MapThenFoldSet(+,0,Len,Min,1..4097)", "4096"),
      ("Ksubsets(1..20,10)", "50000"),
      ("SetToSeqs(1..9)", "permutation limit"),
      ("SelectInSubSeq(<<1>>,0,1,LAMBDA x: TRUE)", "outside sequence domain"),
      ("Quantify({1},LAMBDA x: 1)", "BOOLEAN"),
      ("FoldLeft(+,0,{})", "sequence"),
    ] {
    let message = try {
      ignore(fold_value(pair.0))
      ""
    } catch {
      err => @moon-tla.error_message(err)
    }
    assert_true(message.contains(pair.1), msg=pair.0 + " returned " + message)
  }
}
