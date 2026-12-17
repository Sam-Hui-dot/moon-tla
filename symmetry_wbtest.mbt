///|
fn compare_state_vals(a : Array[TlaVal], b : Array[TlaVal]) -> Int32 {
  for i, v in a {
    let c = compare_val(v, b[i])
    if c != 0 {
      return c
    }
  }
  0
}

///|
// Independently enumerate small reference orbits in tests only. Build each
// concrete value through the normal constructors, without the bound code.
fn reference_orbit(groups : Array[Array[String]]) -> Array[Array[TlaVal]] {
  let states = []
  let names : Array[TlaVal] = []
  fn visit(gi : Int32, free : Array[String]) -> Unit {
    if free.is_empty() {
      if gi + 1 < groups.length() {
        visit(gi + 1, groups[gi + 1])
      } else {
        let a = names[0]
        let b = names[1]
        let c = names[2]
        let d = names[names.length() - 2]
        let e = names[names.length() - 1]
        states.push([
          make_set([Tuple([a, d]), Tuple([b, e]), Tuple([b, d])]),
          make_func([(a, make_set([c, e])), (b, make_set([a, d]))]),
          make_func([(make_set([b, c]), e), (make_set([a, b]), d)]),
          Tuple([e, a, c, ModelVal("fixed"), Str("a")]),
        ])
      }
      return
    }
    for x in free {
      names.push(ModelVal(x))
      visit(gi, free.filter(y => y != x))
      ignore(names.pop())
    }
  }
  visit(0, groups[0])
  states
}

///|
test "T14: compare every relabelling with the exhaustive orbit minimum" {
  for
    (groups, size) in [
      ([["a", "b", "c", "d", "e"]], 120),
      ([["a", "b", "c"], ["d", "e"]], 12),
      ([["a", "b", "c", "d", "e", "f"]], 720),
      ([["a", "c", "e", "g"], ["b", "d", "f"]], 144),
    ] {
    let states = reference_orbit(groups)
    assert_eq(states.length(), size)
    states.sort_by(compare_state_vals)
    for vals in states {
      assert_eq(canonicalize_state(symmetry_spec(groups), vals), states[0])
    }
  }
}

///|
test "T14: a symmetric eight-key domain does not fix the order of its values" {
  let group = ["a", "b", "c", "d", "e", "f", "g", "h"]
  let sym : SymmetrySpec = symmetry_spec([group])
  let mut expected : Array[TlaVal]? = None
  for selected in group {
    let vals = [
      make_func(
        group.map(x => (TlaVal::ModelVal(x), TlaVal::Bool(x == selected))),
      ),
      make_set([ModelVal(selected), ModelVal("sentinel")]),
    ]
    let result = canonicalize_state(sym, vals)
    assert_eq(result[1], make_set([ModelVal("h"), ModelVal("sentinel")]))
    if expected is Some(prev) {
      assert_eq(result, prev)
    }
    expected = Some(result)
    assert_eq(canonicalize_state(sym, result), result)
  }
}

///|
test "T14: two eight-element groups preserve aliases and fixed atoms" {
  let sym = symmetry_spec([
    ["a", "b", "c", "d", "e", "f", "g", "h"],
    ["i", "j", "k", "l", "m", "n", "o", "p"],
  ])
  let state : Array[TlaVal] = [
    Tuple([
      ModelVal("p"),
      ModelVal("h"),
      ModelVal("p"),
      ModelVal("z"),
      ModelVal("d"),
    ]),
  ]
  assert_eq(canonicalize_state(sym, state), [
    Tuple([
      ModelVal("i"),
      ModelVal("a"),
      ModelVal("i"),
      ModelVal("z"),
      ModelVal("b"),
    ]),
  ])
}

///|
test "T14: symmetry folds six to eight clients only for safety" {
  let src =
    #|---- MODULE Client ----
    #|EXTENDS TLC
    #|CONSTANT Nodes
    #|VARIABLE done
    #|Sym == Permutations(Nodes)
    #|Init == done = [n \in Nodes |-> FALSE]
    #|Next == \E n \in Nodes : ~done[n] /\ done' = [done EXCEPT ![n] = TRUE]
    #|TypeOK == done \in [Nodes -> BOOLEAN]
    #|Live == <>(\A n \in Nodes : done[n])
    #|====
  for
    (n, clients, count) in [
      (6, "a,b,c,d,e,f", 64),
      (7, "a,b,c,d,e,f,g", 128),
      (8, "a,b,c,d,e,f,g,h", 256),
    ] {
    let cfg = "CONSTANT Nodes = {\{clients}}\nSYMMETRY Sym\nINVARIANT TypeOK\nCHECK_DEADLOCK FALSE\n"
    let quotient = check_spec_sources(src, cfg)
    assert_true(quotient.symmetry_applied)
    assert_eq(quotient.status, Ok)
    assert_eq(quotient.distinct_states, n + 1)
    assert_eq(quotient.diameter, n + 1)
    assert_eq(quotient.states_generated, 1 + n * (n + 1) / 2)
    let plain = check_spec_sources(
      src,
      cfg,
      options=check_options(use_symmetry=false),
    )
    assert_false(plain.symmetry_applied)
    assert_eq(plain.distinct_states, count)
    assert_eq(plain.diameter, quotient.diameter)
    let live = check_spec_sources(src, cfg + "PROPERTY Live")
    assert_false(live.symmetry_applied)
    assert_eq(live.distinct_states, count)
    assert_eq(live.status, LivenessViolation("Live"))
  }
}

///|
test "T14: overlapping groups and the size guard fail explicitly" {
  let src =
    #|---- MODULE Groups ----
    #|EXTENDS TLC
    #|CONSTANTS A, B
    #|VARIABLE x
    #|Sym == Permutations(A) \cup Permutations(B)
    #|Init == x \in A
    #|Next == UNCHANGED x
    #|====
  for b in ["b,c", "c,d,e,f,g,h,i,j,k,l,m,n,o,p,q"] {
    let cfg = "CONSTANTS A = {a,b} B = {\{b}}\nSYMMETRY Sym"
    let result = Result::Ok(check_spec_sources(src, cfg)) catch { e => Err(e) }
    assert_true(result is Err(CfgError(_)))
  }
  let same = check_spec_sources(
    src, "CONSTANTS A = {a,b} B = {a,b}\nSYMMETRY Sym",
  )
  assert_eq(same.distinct_states, 1)
}

///|
test "T14: singleton permutation domains leave only the nontrivial factor active" {
  let src =
    #|---- MODULE Domains ----
    #|EXTENDS TLC
    #|CONSTANTS Nodes, Data
    #|VARIABLE pair
    #|Sym == Permutations(Nodes) \cup Permutations(Data)
    #|Init == pair \in Nodes \X Data
    #|Next == UNCHANGED pair
    #|Initial == pair \in Nodes \X Data
    #|====
  let cfg = "SYMMETRY Sym\nCONSTANTS Nodes = {n1} Data = "
  let singleton = check_spec_sources(src, cfg + "{d1}")
  assert_eq(singleton.status, Ok)
  assert_false(singleton.symmetry_applied)
  assert_eq(singleton.distinct_states, 1)
  let mixed = check_spec_sources(src, cfg + "{d1,d2}")
  assert_eq(mixed.status, Ok)
  assert_true(mixed.symmetry_applied)
  assert_eq(mixed.distinct_states, 1)
  let initial = check_spec_sources(src, cfg + "{d1,d2}\nPROPERTY Initial")
  assert_eq(initial.status, Ok)
  assert_false(initial.symmetry_applied)
  assert_eq(initial.distinct_states, 2)
}

///|
test "T14: symbolic UNION membership agrees with finite expansion and RingBuffer slots" {
  for
    (src, expected) in [
      ("3 \\in UNION {{1,2},{2,3}}", true),
      ("0 \\in UNION {}", false),
      ("[i \\in 0..1 |-> -1] \\in UNION {[0..1 -> Int]}", true),
      ("[i \\in 0..1 |-> FALSE] \\in UNION {[0..1 -> Int]}", false),
      ("[i \\in 0..1 |-> -1] \\in UNION {[1..2 -> Int]}", false),
      ("<<1,2>> \\in UNION {Nat, Seq(Nat)}", true),
    ] {
    assert_eq(eval_expr_standalone(parse_expr_str(src)), Bool(expected))
  }
}

///|
test "T16: every row order and resource swap matches the exhaustive minimum" {
  let names = ["a", "c", "e", "g"]
  let sym = symmetry_spec([names, ["b", "d"]])
  let orbit = []
  let nested = []
  fn enumerate(prefix : Array[String], free : Array[String]) -> Unit {
    if !free.is_empty() {
      for x in free {
        prefix.push(x)
        enumerate(prefix, free.filter(y => y != x))
        ignore(prefix.pop())
      }
      return
    }
    for (u, v) in [("b", "d"), ("d", "b")] {
      let a = TlaVal::ModelVal(u)
      let b = TlaVal::ModelVal(v)
      let keys = prefix.map(x => TlaVal::ModelVal(x))
      let first = make_func([
        (keys[0], a),
        (keys[1], b),
        (keys[2], a),
        (keys[3], b),
      ])
      let second = make_func([
        (keys[0], Bool(true)),
        (keys[1], Bool(false)),
        (keys[2], Bool(false)),
        (keys[3], Bool(true)),
      ])
      orbit.push([make_func([(Str("field"), first)]), Tuple([second, a])])
      // The outer keys also move. Sorting the columns before relabelling
      // those keys would pick a wrong representative for some inputs.
      nested.push([
        make_func([(a, first), (b, second)]),
        make_set([keys[3], keys[0]]),
      ])
    }
  }
  enumerate([], names)
  for cases in [orbit, nested] {
    assert_eq(cases.length(), 48)
    cases.sort_by(compare_state_vals)
    for state in cases {
      assert_eq(canonicalize_state(sym, state), cases[0])
    }
  }
}

///|
test "T16: unused atoms, sparse groups and repeated references" {
  let g = ["a", "b", "c", "d", "e"]
  let sym = symmetry_spec([g])
  let fixed = [TlaVal::Str("e"), ModelVal("fixed"), Tuple([])]
  assert_true(physical_equal(canonicalize_state(sym, fixed), fixed))
  for x in g {
    let one = TlaVal::ModelVal(x)
    assert_eq(canonicalize_state(sym, [Tuple([one, one])]), [
      Tuple([ModelVal("a"), ModelVal("a")]),
    ])
    for y in g {
      if x != y {
        let two = TlaVal::ModelVal(y)
        let state = [make_set([one, two]), make_func([(one, two)]), one]
        assert_eq(canonicalize_state(sym, state), [
          make_set([ModelVal("a"), ModelVal("b")]),
          make_func([(ModelVal("a"), ModelVal("b"))]),
          ModelVal("a"),
        ])
      }
    }
  }
}
