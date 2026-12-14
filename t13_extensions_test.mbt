///|
test "FiniteSetsExt preserves operand order, duplicate projections and empty bases" {
  let source =
    #|---- MODULE FiniteChecks ----
    #|EXTENDS FiniteSetsExt
    #|VARIABLE k
    #|Init == k = 0
    #|Next == k' = (k+1) % 6
    #|Pair(x,y) == <<x,y>>
    #|Pass(f(_), s) == MapThenSumSet(f, s)
    #|Good ==
    #|  LET s == 1..k
    #|      P(i) == (i % 2) + k
    #|      sets == {1..i : i \in s}
    #|  IN /\ ReduceSet(Pair,s,17) = FoldSet(Pair,17,s)
    #|     /\ Pass(P,s) = MapThenFoldSet(+,0,P,Min,s)
    #|     /\ FlattenSet(sets) = UNION sets
    #|     /\ Pass(LAMBDA x: k, s) = k*k
    #|====
  let result = @moon-tla.check_spec_sources(source, "INVARIANT Good")
  assert_eq(result.status, Ok)
  assert_eq(result.distinct_states, 6)
  assert_eq(fold_value("ReduceSet(+,1..10000,5)"), Int(50005005L))
  assert_eq(fold_value("MapThenSumSet(LAMBDA x: x%2,1..10000)"), Int(5000L))
  assert_eq(
    fold_value("FlattenSet({{},{{1}},{{1},{2}}})"),
    fold_value("{{1},{2}}"),
  )
}

///|
test "SequencesExt edits and last-match searches agree with one-based TLA definitions" {
  for seq in ["<<>>", "<<4>>", "<<4,2,4,3>>"] {
    for
      i in 0..<(match fold_value("Len(\{seq})") {
        Int(n) => n.to_int() + 2
        _ => 0
      }) {
      let prefix = "SubSeq(\{seq},1,\{i}-1)"
      assert_eq(
        fold_value("RemoveAt(\{seq},\{i})"),
        fold_value("\{prefix} \\o SubSeq(\{seq},\{i}+1,Len(\{seq}))"),
      )
      if i > 0 {
        assert_eq(
          fold_value("InsertAt(\{seq},\{i},9)"),
          fold_value("\{prefix} \\o <<9>> \\o SubSeq(\{seq},\{i},Len(\{seq}))"),
        )
      }
    }
    assert_eq(
      fold_value("ReplaceAll(\{seq},4,9)"),
      fold_value(
        "[i \\in DOMAIN \{seq} |-> IF \{seq}[i]=4 THEN 9 ELSE \{seq}[i]]",
      ),
    )
    assert_eq(
      fold_value("SelectLastInSeq(\{seq},LAMBDA x: x=4)"),
      fold_value(
        "LET I == {i \\in DOMAIN \{seq}: \{seq}[i]=4} IN IF I={} THEN 0 ELSE Max(I)",
      ),
    )
  }
  assert_eq(
    fold_value("SelectLastInSubSeq(<<1,2,1>>,1,2,LAMBDA x:x=1)"),
    Int(1L),
  )
  assert_eq(fold_value("SelectLastInSubSeq(<<1>>,2,1,LAMBDA x:TRUE)"), Int(0L))
  assert_eq(fold_value("SelectLastInSeq(<<1>>,LAMBDA x:FALSE)"), Int(0L))
}

///|
test "SubSeqs contains contiguous slices only, Suffixes includes the empty tuple" {
  for seq in ["<<>>", "<<2,2,2>>", "<<1,2,3>>"] {
    assert_eq(
      fold_value("Suffixes(\{seq})"),
      fold_value(
        "{SubSeq(\{seq},i,Len(\{seq})): i \\in DOMAIN \{seq}} \\cup {<<>>}",
      ),
    )
    assert_eq(
      fold_value("SubSeqs(\{seq})"),
      fold_value("{SubSeq(\{seq},i+1,j): i,j \\in 0..Len(\{seq})}"),
    )
  }
  assert_eq(fold_value("<<1,3>> \\in SubSeqs(<<1,2,3>>)"), Bool(false))
  for s in ["{}", "{5}", "{1,2}"] {
    for n in -2..<5 {
      assert_eq(
        fold_value("TupleOf(\{s},\{n})"),
        fold_value("[1..\{n} -> \{s}]"),
      )
    }
  }
  assert_eq(fold_value("Cardinality(TupleOf({7},50000))"), Int(1L))
  assert_eq(fold_value("TupleOf({},50001)"), Set([]))
}

///|
test "Inverse uses the first CHOOSE witness including outside-range values" {
  let f = "<<4,3,4>>"
  let t = "{3,4,9}"
  assert_eq(
    fold_value("Inverse(\{f},1..3,\{t})"),
    fold_value(
      "[v \\in \{t} |-> CHOOSE i \\in 1..3 : v \\in Range(\{f}) => \{f}[i]=v]",
    ),
  )
  assert_eq(
    fold_value("AntiFunction(\{f})"),
    fold_value("Inverse(\{f},1..3,{3,4})"),
  )
  assert_eq(
    fold_value("AntiFunction([s \\in {{1,2},{3}} |-> 1])"),
    fold_value("<<{3}>>"),
  )
  assert_eq(fold_value("Inverse(<<>>,{}, {})"), Tuple([]))
  assert_eq(fold_value("Inverse(\{f},{2,3},{4})[4]"), Int(3L))
  assert_eq(
    fold_value("Cardinality(Range(AntiFunction([i \\in 1..2000 |-> i])))"),
    Int(2000L),
  )
}

///|
test "Functions families and existence match explicit finite filtering including empty domains" {
  for n in 0..<5 {
    for m in 0..<4 {
      let s = "1..\{n}"
      let t = "1..\{m}"
      let inj = "\\A x,y \\in \{s}: f[x]=f[y] => x=y"
      let onto = "\\A y \\in \{t}: \\E x \\in \{s}: f[x]=y"
      for
        pair in [
          ("Injection", inj),
          ("Surjection", onto),
          ("Bijection", "(\{inj}) /\\ (\{onto})"),
        ] {
        let family = "\{pair.0}(\{s},\{t})"
        let reference = fold_value("{f \\in [\{s} -> \{t}]: \{pair.1}}")
        assert_eq(fold_value(family), reference, msg=family)
        assert_eq(
          fold_value("Exists\{family}"),
          Bool(reference != Set([])),
          msg=family,
        )
      }
    }
  }
  assert_eq(
    fold_value("Bijection({3,5,7},{3,5,7})"),
    fold_value("Permutations({3,5,7})"),
  )
  assert_eq(fold_value("Cardinality(Injection(1..6,1..7))"), Int(5040L))
  assert_eq(fold_value("Cardinality(Surjection(1..10000,{1}))"), Int(1L))
  assert_eq(fold_value("ExistsBijection(1..10000,1..10000)"), Bool(true))
  assert_eq(fold_value("ExistsInjection(1..10000,1..9999)"), Bool(false))
  assert_eq(fold_value("ExistsSurjection(1..10000,{})"), Bool(false))
}

///|
test "extensions reject ill-typed arguments, missing choices and oversized materializations" {
  for
    pair in [
      ("ReduceSet(Len,{},0)", "arity 2"),
      ("MapThenSumSet(LAMBDA i: TRUE,{1})", "integer"),
      ("FlattenSet({1})", "set"),
      ("RemoveAt(<<1>>,-1)", "out of range"),
      ("RemoveAt(<<1>>,3)", "out of range"),
      ("InsertAt(<<>>,0,1)", "out of range"),
      ("InsertAt(<<>>,2,1)", "out of range"),
      ("SelectLastInSubSeq(<<1>>,0,1,LAMBDA x:TRUE)", "outside sequence"),
      ("SelectLastInSeq(<<1,2>>,LAMBDA x:IF x=2 THEN TRUE ELSE 0)", "BOOLEAN"),
      ("Suffixes([i \\in 1..1414 |-> i])", "1000000"),
      ("SubSeqs([i \\in 1..181 |-> i])", "1000000"),
      ("TupleOf({1},50001)", "too large"),
      ("TupleOf({1,2},16)", "too large"),
      ("Inverse(<<1,2>>,{2},{1})", "no CHOOSE witness"),
      ("Inverse(<<1>>,{},{1})", "empty set"),
      ("Inverse(<<1>>,{2},{1})", "outside function domain"),
      ("AntiFunction({1})", "function"),
      ("Injection(1..3,1..40)", "50000"),
      ("Surjection(1..16,1..2)", "50000"),
      ("Surjection(1..10,1..3)", "50000"),
      ("Bijection(1..9,1..9)", "50000"),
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
