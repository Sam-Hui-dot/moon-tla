///|
let sample_walk =
  #|---- MODULE Walk ----
  #|EXTENDS Naturals
  #|VARIABLE x
  #|Init == x \in {0,1,2}
  #|Small == x' = x+1
  #|Large == x' = x+2
  #|Next == Small \/ Large
  #|Safe == x < 3
  #|Bound == x < 4
  #|OnlySmall == x' = x+1
  #|Display == [count |-> x+100]
  #|====

///|
test "one random stream covers successive traces and preserves the debugger seed" {
  let options = @moon-tla.simulation_options(
    traces=8,
    max_depth=6,
    seed=42,
    coverage=true,
  )
  let sample = @moon-tla.simulate_from_sources(sample_walk, "", options~)
  assert_eq(sample, @moon-tla.simulate_from_sources(sample_walk, "", options~))
  let result = sample.result
  assert_eq(result.status, Ok)
  assert_true(@moon-tla.diagnose_counterexample(result) is None)
  assert_eq(sample.traces_run, 8)
  assert_eq(result.states_generated, 56)
  assert_eq(result.transitions, 48)
  assert_eq(result.diameter, 7)
  assert_eq(result.trace.length(), 7)
  let coverage = result.coverage.unwrap()
  assert_false(coverage.complete)
  assert_eq(coverage.actions[0].hits, 8)
  assert_eq(coverage.actions[1].hits + coverage.actions[2].hits, 48)
  assert_true(coverage.actions[1].hits > 0 && coverage.actions[2].hits > 0)
  let mut sum = 0
  for row in coverage.actions {
    sum += row.distinct
    assert_false(row.dead)
  }
  assert_eq(sum, result.distinct_states)
  let plain = @moon-tla.simulate_from_sources(sample_walk, "", options={
    ..options,
    coverage: false,
  })
  assert_eq(plain.result, { ..result, coverage: None, })
  let first = @moon-tla.simulate_from_sources(sample_walk, "", options={
    ..options,
    traces: 1,
  })
  let cursor = @moon-tla.simulation_from_sources(sample_walk, "")
  cursor.simulate(42, 6)
  assert_eq(first.result.trace, cursor.trace())
  assert_true(first.result.trace != result.trace)
  let other = @moon-tla.simulate_from_sources(sample_walk, "", options={
    ..options,
    seed: 43,
  })
  assert_true(other.result.trace != result.trace)
}

///|
test "sampled cutoff respects both constraints, ALIAS and raw ITF" {
  let cfg = "CONSTRAINT Bound\nACTION_CONSTRAINT OnlySmall\nALIAS Display"
  let sample = @moon-tla.simulate_from_sources(
    sample_walk,
    cfg,
    options=@moon-tla.simulation_options(traces=4, max_depth=20, coverage=true),
  )
  let r = sample.result
  assert_eq(sample.traces_run, 4)
  assert_eq(r.status, Ok)
  assert_eq(r.coverage.unwrap().actions[2].hits, 0)
  assert_eq(r.trace.last().unwrap().bindings[0].value, "103")
  let itf = @moon-tla.export_trace_itf_json(r)
  assert_eq(@moon-tla.parse_trace_itf_json(itf).states.last().unwrap(), [
    Int(3L),
  ])
  assert_true(
    @moon-tla.validate_trace_sources(sample_walk, itf, cfg_source=cfg).valid,
  )
}

///|
test "sampled invariant checked at Init and at the exact depth limit" {
  let src = sample_walk.replace(old="x \\in {0,1,2}", new="x = 2")
  let options = @moon-tla.simulation_options(traces=10, max_depth=1)
  let r = @moon-tla.simulate_from_sources(src, "INVARIANT Safe", options~)
  assert_eq(r.traces_run, 1)
  assert_eq(r.result.status, InvariantViolation("Safe"))
  assert_eq(r.result.trace.length(), 2)
  let initial = @moon-tla.simulate_from_sources(
    src.replace(old="x = 2", new="x = 3"),
    "INVARIANT Safe",
    options={ ..options, max_depth: 0, },
  )
  assert_eq(initial.result.status, InvariantViolation("Safe"))
  assert_eq(initial.result.transitions, 0)
}

///|
test "deadlock returns a replayable path and respects config and overrides" {
  let src =
    #|---- MODULE Stop ----
    #|VARIABLE x
    #|Init == x=0
    #|Next == x=0 /\ x'=1
    #|====
  let options = @moon-tla.simulation_options(traces=5, max_depth=4)
  let fail = @moon-tla.simulate_from_sources(src, "", options~)
  assert_eq(fail.result.status, Deadlock)
  assert_eq(fail.traces_run, 1)
  assert_eq(fail.result.trace.length(), 2)
  assert_true(
    @moon-tla.validate_trace_sources(
      src,
      @moon-tla.export_trace_itf_json(fail.result),
    ).valid,
  )
  let cfg = "CHECK_DEADLOCK FALSE"
  let stop = @moon-tla.simulate_from_sources(src, cfg, options~)
  assert_eq(stop.result.status, Ok)
  assert_eq(stop.traces_run, 5)
  assert_eq(stop.result.transitions, 5)
  assert_eq(stop.result.distinct_states, 2)
  assert_eq(
    @moon-tla.simulate_from_sources(src, cfg, options={
      ..options,
      check_deadlock: Some(true),
    }).result.status,
    Deadlock,
  )
}

///|
test "sampling bounds and empty admissible Init fail before reporting a pass" {
  let options = @moon-tla.simulation_options()
  for
    opts in [
      { ..options, traces: 0, },
      { ..options, max_depth: -1, },
      { ..options, max_choices: 2, },
      { ..options, traces: 2147483647, },
    ] {
    let failed = try {
      ignore(@moon-tla.simulate_from_sources(sample_walk, "", options=opts))
      false
    } catch {
      _ => true
    }
    assert_true(failed)
  }
  let message = try {
    ignore(
      @moon-tla.simulate_from_sources(
        sample_walk.replace(old="x < 4", new="x < 0"),
        "CONSTRAINT Bound",
      ),
    )
    ""
  } catch {
    err => @moon-tla.error_message(err)
  }
  assert_true(message.contains("no admissible"))
}

///|
test "sampled PlusCal action coverage retains source labels" {
  let src =
    #|---- MODULE SamplePlus ----
    #|EXTENDS Naturals
    #|(* --algorithm SamplePlus { variable x = 0; { Start: x := 1; } } *)
    #|====
  let sample = @moon-tla.simulate_from_sources(
    src,
    "",
    pluscal=true,
    options=@moon-tla.simulation_options(max_depth=1, coverage=true),
  )
  assert_true(
    sample.result.coverage.unwrap().actions.any(row => {
      row.source is Some(loc) && loc.label == "Start" && row.hits == 1
    }),
  )
}
