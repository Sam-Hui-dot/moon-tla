///|
let replay_counter =
  #|---- MODULE ReplayCounter ----
  #|EXTENDS Naturals
  #|CONSTANT Start
  #|VARIABLE x
  #|Init == x = Start
  #|Advance == x < 4 /\ x' = x + 1
  #|Next == Advance
  #|Safe == x < 2
  #|Inside == x <= 2
  #|NoTwo == x' # 2
  #|Display == [pretty |-> x + 10]
  #|====

///|
fn counter_itf(values : Array[Int32]) -> String {
  let states = values.map(x => "{\"x\":{\"#bigint\":\"\{x}\"}}").join(",")
  "{\"#meta\":{\"source\":\"external\"},\"vars\":[\"x\"],\"params\":[\"Start\"],\"states\":[" +
  states.replace(old="{\"x\"", new="{\"Start\":{\"#bigint\":\"0\"},\"x\"") +
  "]}"
}

///|
test "ITF nested records, sequences, tuples, sets, maps and integer precision round trip" {
  let source =
    #|{"#meta":{"producer":"Quint"},"vars":["v"],"params":["P"],"loop":0,"states":[
    #|{"#meta":{"index":0},"P":{"#bigint":"-9223372036854775808"},
    #|"v":{"record":{"#set":[true,{"#bigint":"9223372036854775807"}]},
    #|"map":{"#map":[[{"#tup":["k",false]},[{"#bigint":"9007199254740993"}]]]},
    #|"sequence":[true]}}
    #|]}
  let first = @moon-tla.parse_trace_itf_json(source)
  let second = @moon-tla.parse_trace_itf_json(
    @moon-tla.render_trace_itf_json(first),
  )
  assert_eq(first.states, second.states)
  assert_eq(first.params, [("P", Int(-9223372036854775808L))])
  assert_eq(first.params, second.params)
  assert_eq(first.loop_start, Some(0))
  assert_eq(first.meta, second.meta)
  assert_eq(first.state_meta, second.state_meta)
}

///|
test "ITF rejects missing fields, invalid tags, duplicate map keys, and out of range integers" {
  for
    malformed in [
      "{\"vars\":[\"x\"],\"states\":[{}]}", "{\"vars\":[\"x\"],\"states\":[{\"x\":1}]}",
      "{\"vars\":[\"x\"],\"states\":[{\"x\":{\"#bigint\":\"9223372036854775808\"}}]}",
      "{\"vars\":[\"x\"],\"states\":[{\"x\":{\"#bigint\":\"-9223372036854775809\"}}]}",
      "{\"vars\":[\"x\"],\"states\":[{\"x\":{\"#map\":[[true,1],[true,2]]}}]}", "{\"vars\":[\"x\"],\"states\":[{\"x\":{\"#map\":[[true,false],[true,true]]}}]}",
      "{\"vars\":[\"x\"],\"loop\":1,\"states\":[{\"x\":true}]}", "{\"vars\":[\"x\"],\"states\":[{\"x\":true,\"x\":false}]}",
    ] {
    ignore(@moon-tla.parse_trace_itf_json(malformed)) catch {
      _ => continue
    }
    fail("expected rejection of \{malformed}")
  }
}

///|
test "replay validates Init and Next, locates first mismatch and diagnoses candidates" {
  let good = @moon-tla.validate_trace_sources(
    replay_counter,
    counter_itf([0, 1, 2]),
  )
  assert_true(good.valid)
  assert_false(good.projected)
  assert_eq(good.steps.map(step => step.action), [
    "Initial predicate", "Advance", "Advance",
  ])
  let bad = @moon-tla.validate_trace_sources(
    replay_counter,
    counter_itf([0, 1, 4, 2]),
  )
  assert_false(bad.valid)
  guard bad.failure is Some(failure) else { fail("missing failure") }
  assert_eq(failure.step, 2)
  assert_eq(failure.candidates[0].action, "Advance")
  assert_eq(failure.candidates[0].differences[0].before, "2")
  assert_eq(failure.candidates[0].differences[0].after, "4")
  assert_true(
    @moon-tla.render_trace_validation_svg(bad).contains(
      "expected 2, observed 4",
    ),
  )
  let bad_init = @moon-tla.validate_trace_sources(
    replay_counter,
    counter_itf([1]),
  )
  assert_eq(bad_init.failure.map(failure => failure.step), Some(0))
}

///|
test "replay enforces stutter permission, invariants, state constraints and action constraints" {
  let same = counter_itf([0, 0, 1])
  let rejected = @moon-tla.validate_trace_sources(replay_counter, same)
  assert_eq(rejected.failure.map(failure => failure.step), Some(1))
  let accepted = @moon-tla.validate_trace_sources(
    replay_counter,
    same,
    allow_stutter=true,
  )
  assert_true(accepted.valid)
  assert_eq(accepted.steps[1].action, "Stuttering")
  for
    (cfg, states, expected, step) in [
      ("INVARIANT Safe", [0, 1, 2], "INVARIANT Safe is false", 2),
      ("INVARIANT Safe", [2], "INVARIANT Safe is false", 0),
      ("CONSTRAINT Inside", [0, 1, 2, 3], "CONSTRAINT Inside is false", 3),
      (
        "ACTION_CONSTRAINT NoTwo",
        [0, 1, 2],
        "ACTION_CONSTRAINT NoTwo is false",
        2,
      ),
    ] {
    let input = counter_itf(states)
    let input = if step == 0 {
      input.replace(
        old="\"Start\":{\"#bigint\":\"0\"}",
        new="\"Start\":{\"#bigint\":\"2\"}",
      )
    } else {
      input
    }
    let report = @moon-tla.validate_trace_sources(
      replay_counter,
      input,
      cfg_source=cfg,
    )
    guard report.failure is Some(failure) else { fail("expected \{expected}") }
    assert_eq(failure.step, step)
    assert_eq(failure.reason, expected)
  }
}

///|
test "projection retains a coherent path and preserves the concrete hidden loop anchor" {
  let spec =
    #|---- MODULE Projected ----
    #|VARIABLES x, h
    #|Init == x = 0 /\ h \in {0, 1}
    #|First == x = 0 /\ x' = 1 /\ UNCHANGED h
    #|After == x = 1 /\ h = 1 /\ x' = 2 /\ h' = 0
    #|Reset == x = 2 /\ x' = 0 /\ UNCHANGED h
    #|Next == First \/ After \/ Reset
    #|====
  let prefix = "{\"vars\":[\"x\"],\"states\":[{\"x\":{\"#bigint\":\"0\"}},{\"x\":{\"#bigint\":\"1\"}},{\"x\":{\"#bigint\":\"2\"}}]"
  let good = @moon-tla.validate_trace_sources(spec, prefix + "}")
  assert_true(good.valid && good.projected)
  assert_eq(good.steps[0].values, [Int(0L), Int(1L)])
  let looped = @moon-tla.validate_trace_sources(spec, prefix + ",\"loop\":0}")
  guard looped.failure is Some(failure) else {
    fail("hidden anchor must match")
  }
  assert_eq(failure.step, 3)
  assert_eq(failure.loop_target, Some(0))
  assert_eq(failure.candidates[0].differences[0].name, "h")
}

///|
test "PlusCal debugger exports raw values and replay matches its translated label" {
  let source =
    #|---- MODULE Small ----
    #|EXTENDS Naturals
    #|(* --algorithm Small { variable x = 0; { Start: x := 1; } } *)
    #|====
  let session = @moon-tla.simulation_from_sources(source, "", pluscal=true)
  session.select_initial(0)
  session.advance(0)
  let replay = @moon-tla.validate_trace_sources(
    source,
    session.trace_itf_json(),
    pluscal=true,
  )
  assert_true(replay.valid)
  assert_eq(replay.steps[1].action, "Start")
}

///|
test "checker invariant counterexample round trips through ITF with raw ALIAS values" {
  let config = "CONSTANT Start = 0\nINVARIANT Safe\nALIAS Display"
  let result = @moon-tla.check_spec_sources(replay_counter, config)
  assert_eq(result.trace[0].bindings[0].name, "pretty")
  let itf = @moon-tla.export_trace_itf_json(result)
  assert_eq(@moon-tla.parse_trace_itf_json(itf).vars, ["x"])
  let replay = @moon-tla.validate_trace_sources(
    replay_counter,
    itf,
    cfg_source=config,
  )
  guard replay.failure is Some(failure) else { fail("expected Safe violation") }
  assert_eq(failure.step, 2)
  assert_eq(failure.reason, "INVARIANT Safe is false")
  assert_eq(replay.steps[2].action, "Advance")
}

///|
test "checker lasso exports an implicit closing edge and replays via stutter" {
  let spec =
    #|---- MODULE Lasso ----
    #|VARIABLE x
    #|Init == x = 0
    #|Raise == x = 0 /\ x' = 1
    #|Lower == x = 1 /\ x' = 0
    #|Next == Raise \/ Lower
    #|Spec == Init /\ [][Next]_x
    #|Eventually == <>(x = 2)
    #|====
  let config = "SPECIFICATION Spec\nPROPERTY Eventually"
  let result = @moon-tla.check_spec_sources(spec, config)
  let itf = @moon-tla.export_trace_itf_json(result)
  let parsed = @moon-tla.parse_trace_itf_json(itf)
  assert_eq(parsed.states.length(), result.trace.length() - 1)
  assert_eq(parsed.loop_start, result.lasso_loop_start.map(i => i - 1))
  let replay = @moon-tla.validate_trace_sources(
    spec,
    itf,
    cfg_source=config,
    allow_stutter=true,
  )
  assert_true(replay.valid)
  assert_eq(replay.steps.length(), result.trace.length())
}

///|
test "ITF preserves nested model values even when ordinary strings have the same spelling" {
  let spec =
    #|---- MODULE Distinct ----
    #|CONSTANT atom
    #|VARIABLE x
    #|Init == x = <<atom, "same", {atom, "same"}>>
    #|Next == UNCHANGED x
    #|====
  let session = @moon-tla.simulation_from_sources(spec, "CONSTANT atom = same")
  session.select_initial(0)
  let itf = session.trace_itf_json()
  let parsed = @moon-tla.parse_trace_itf_json(itf)
  assert_eq(parsed.states, [session.current_state()])
  assert_true(
    @moon-tla.validate_trace_sources(
      spec,
      itf,
      cfg_source="CONSTANT atom = same",
    ).valid,
  )
}

///|
test "extension operators preserve finite functions, integer sets and relation closure" {
  let spec =
    #|---- MODULE Extensions ----
    #|EXTENDS Integers, SequencesExt, FiniteSetsExt, Functions, Relation
    #|R == [a,b \in 0..2 |-> b = a + 1]
    #|VARIABLE x
    #|Init == x = 0
    #|Next == UNCHANGED x
    #|Expected ==
    #|  /\ BoundedSeq({1,2}, 1) = {<<>>, <<1>>, <<2>>}
    #|  /\ TupleOf({1}, 2) = {<<1,1>>}
    #|  /\ IsStrictPrefix(<<1>>, LongestCommonPrefix({<<1,2>>, <<1,2,3>>}))
    #|  /\ Min({-2,1,5}) = -2 /\ Max({-2,1,5}) = 5
    #|  /\ Range(Restrict([i \in 2..4 |-> i * 2], {2,4})) = {4,8}
    #|  /\ TransitiveClosure(R, 0..2)[0,2]
    #|  /\ ~TransitiveClosure(R, 0..2)[0,0]
    #|  /\ ReflexiveTransitiveClosure(R, 0..2)[0,0]
    #|  /\ ~IsConnected(R, 0..2)
    #|====
  assert_eq(@moon-tla.check_spec_sources(spec, "INVARIANT Expected").status, Ok)
}
