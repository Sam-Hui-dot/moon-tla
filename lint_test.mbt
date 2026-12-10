///|
test "lint identifies missing frame, unassigned prime, unused declarations, and a dead action" {
  let spec =
    #|introductory prose
    #|---- MODULE Defects ----
    #|VARIABLES x, y, z
    #|CONSTANT Idle
    #|LOCAL Private == TRUE
    #|Init == x = 0 /\ y = 0
    #|Incomplete == x' = y'
    #|Dead == FALSE /\ UNCHANGED <<x, y, z>>
    #|Next == Incomplete \/ Dead
    #|====
  let cfg = "INVARIANT Missing\nPROPERTY P\nCONSTRAINT C\nVIEW V\nALIAS A"
  let ds = @moon-tla.lint_spec_sources(spec, cfg_src=cfg)
  assert_eq(
    ds
    .filter(d => d.code == "undefined-config-operator")
    .map(d => (d.line, d.column)),
    [(1, 11), (2, 10), (3, 12), (4, 6), (5, 7)],
  )
  assert_eq(
    ds.filter(d => d.code == "unused-constant").map(d => (d.line, d.column)),
    [(4, 10)],
  )
  assert_eq(
    ds.filter(d => d.code == "unused-local").map(d => (d.line, d.column)),
    [(5, 7)],
  )
  assert_eq(ds.filter(d => d.code == "unassigned-prime").map(d => d.line), [7])
  assert_eq(ds.filter(d => d.code == "missing-unchanged").map(d => d.line), [7])
  assert_eq(ds.filter(d => d.code == "dead-action").map(d => d.line), [8])
}

///|
test "lint detects missing entries, duplicates, and unsupported syntax with source positions" {
  let spec =
    #|---- MODULE Missing ----
    #|VARIABLES x, x
    #|====
  let ds = @moon-tla.lint_spec_sources(spec)
  assert_eq(
    ds
    .filter(d => d.code == "duplicate-declaration")
    .map(d => (d.line, d.column)),
    [(2, 14)],
  )
  assert_eq(ds.filter(d => d.code.has_prefix("missing-")).map(d => d.code), [
    "missing-init", "missing-next",
  ])
  let unsupported =
    #|---- MODULE Unsupported ----
    #|VARIABLE x
    #|Init == x = 0
    #|Next == A \cdot B
    #|====
  let issue = @moon-tla.lint_spec_sources(unsupported)[0]
  assert_eq(
    (issue.code, issue.line, issue.column),
    ("unsupported-syntax", 4, 11),
  )
}

///|
test "lint accepts a parallel assignment with quantified calls and a tuple frame" {
  let spec =
    #|---- MODULE Clean ----
    #|VARIABLES x, y
    #|CONSTANT Values
    #|LOCAL Kept == <<y>>
    #|Init == x \in Values /\ y = 0
    #|A(x0) == x' = x0 /\ UNCHANGED Kept
    #|Next == \E x0 \in Values : A(x0)
    #|Spec == Init /\ [][Next]_<<x,y>>
    #|====
  assert_eq(
    @moon-tla.lint_spec_sources(
      spec,
      cfg_src="SPECIFICATION Spec\nCONSTANT Values = {0,1}",
    ).length(),
    0,
  )
}

///|
test "lint analyzes a fresh PlusCal translation" {
  let spec =
    #|---- MODULE LintPlusCal ----
    #|EXTENDS Naturals
    #|(* --algorithm LintPlusCal {
    #|   variable x = 0;
    #|   { SetX: x := 1; }
    #|} *)
    #|====
  assert_eq(@moon-tla.lint_spec_sources(spec, pluscal=true).length(), 0)
}

///|
test "lint distinguishes unused variables and constant IF guards" {
  let spec =
    #|---- MODULE ConstantGuard ----
    #|VARIABLES x, unused
    #|Init == x = 0
    #|Next == IF TRUE THEN x' = 1 ELSE FALSE
    #|====
  let ds = @moon-tla.lint_spec_sources(spec)
  assert_eq(ds.iter().map(d => (d.code, d.line, d.column)).collect(), [
    ("unused-variable", 2, 14),
    ("unreachable-branch", 4, 1),
    ("missing-unchanged", 4, 1),
  ])
}

///|
test "lint detects undefined model predicates in SPECIFICATION" {
  let spec =
    #|---- MODULE MissingInSpec ----
    #|VARIABLE x
    #|Spec == Init /\ [][Transition]_x
    #|====
  let diagnostics = @moon-tla.lint_spec_sources(
    spec,
    cfg_src="SPECIFICATION Spec",
  )
  assert_eq(diagnostics.map(d => (d.code, d.line)), [
    ("missing-next", 3),
    ("missing-init", 3),
  ])
}

///|
test "a self-equality is not an assignment to a primed slot" {
  let spec =
    #|---- MODULE SelfPrime ----
    #|VARIABLE x
    #|Init == x = 0
    #|Next == x' = x'
    #|====
  let diagnostics = @moon-tla.lint_spec_sources(spec)
  assert_eq(diagnostics.map(d => (d.code, d.line)), [("unassigned-prime", 4)])
}
