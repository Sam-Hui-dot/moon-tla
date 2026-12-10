///|
let coverage_source : String =
  #|---- MODULE Coverage ----
  #|VARIABLE x
  #|Init == x = 0 \/ x = 1
  #|Advance == x = 0 /\ x' \in {1, 2}
  #|Stay == UNCHANGED x
  #|Never == FALSE /\ UNCHANGED x
  #|Next == Advance \/ Stay \/ Never
  #|Bound == x < 2
  #|Safe == x < 2
  #|====

///|
test "coverage counts raw, admitted, and zero-hit branches without altering BFS" {
  let cfg = "CONSTRAINT Bound"
  let plain = @moon-tla.check_spec_sources(coverage_source, cfg)
  let result = @moon-tla.check_spec_sources(
    coverage_source,
    cfg,
    options=@moon-tla.check_options(coverage=true),
  )
  assert_eq({ ..result, coverage: None, }, plain)
  let coverage = result.coverage.unwrap()
  assert_true(coverage.complete)
  assert_eq(
    coverage.actions.map(row => {
      (
        row.phase,
        row.branch,
        row.action,
        row.hits,
        row.generated,
        row.distinct,
        row.dead,
      )
    }),
    [
      ("Init", 1, "Init", 1, 1, 1, false),
      ("Init", 2, "Init", 1, 1, 1, false),
      ("Next", 1, "Advance", 1, 2, 0, false),
      ("Next", 2, "Stay", 2, 2, 0, false),
      ("Next", 3, "Never", 0, 0, 0, true),
    ],
  )
  assert_eq(coverage.actions[0].distinct_share, 0.5)
  assert_true(@moon-tla.render_result_text(result).contains("DEAD"))
  assert_true(
    @moon-tla.render_result_markdown(result).contains("| Next | 3 | Never"),
  )
}

///|
test "coverage distinguishes frontier cutoffs from dead actions" {
  let cfg = "INVARIANT Safe"
  let baseline = @moon-tla.check_spec_sources(coverage_source, cfg)
  let result = @moon-tla.check_spec_sources(
    coverage_source,
    cfg,
    options=@moon-tla.check_options(coverage=true),
  )
  assert_eq(result.status, InvariantViolation("Safe"))
  assert_eq({ ..result, coverage: None, }, baseline)
  let coverage = result.coverage.unwrap()
  assert_false(coverage.complete)
  assert_false(coverage.actions[4].dead)
  assert_eq(coverage.actions[2].generated, 2)
  assert_eq(coverage.actions[2].distinct, 1)
}

///|
test "coverage preserves witness counts and groups quantified direct actions" {
  let source =
    #|---- MODULE Witnesses ----
    #|VARIABLE x
    #|Init == x = 0
    #|SetTo(i) == x' = i
    #|Next == \/ \E i \in {0, 1} : SetTo(i)
    #|        \/ /\ x = 2
    #|           /\ UNCHANGED x
    #|====
  let result = @moon-tla.check_spec_sources(
    source,
    "",
    options=@moon-tla.check_options(coverage=true),
  )
  assert_eq(
    { ..result, coverage: None, },
    @moon-tla.check_spec_sources(source, ""),
  )
  let rows = result.coverage.unwrap().actions
  assert_eq(
    (rows[1].action, rows[1].hits, rows[1].generated, rows[1].distinct),
    ("SetTo", 2, 4, 1),
  )
  assert_true(rows[2].dead)
}
