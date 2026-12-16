///|
test "mutual exclusion: a stale check followed by two distinct acquisitions" {
  let src =
    #|---- MODULE Race ----
    #|CONSTANTS Procs
    #|VARIABLES pc, flag, ready
    #|Init == /\ pc = [i \in Procs |-> "idle"]
    #|        /\ flag = [i \in Procs |-> FALSE]
    #|        /\ ready = FALSE
    #|Start == ~ready /\ ready' = TRUE /\ UNCHANGED <<pc, flag>>
    #|Read(i) == /\ ready /\ pc[i] = "idle" /\ \A j \in Procs : ~flag[j]
    #|           /\ pc' = [pc EXCEPT ![i] = "checked"] /\ UNCHANGED <<flag, ready>>
    #|Write(i) == /\ pc[i] = "checked"
    #|            /\ pc' = [pc EXCEPT ![i] = "cs"]
    #|            /\ flag' = [flag EXCEPT ![i] = TRUE] /\ UNCHANGED ready
    #|Leave(i) == /\ pc[i] = "cs"
    #|            /\ pc' = [pc EXCEPT ![i] = "idle"]
    #|            /\ flag' = [flag EXCEPT ![i] = FALSE] /\ UNCHANGED ready
    #|Next == Start \/ (\E i \in Procs : Read(i) \/ Write(i) \/ Leave(i))
    #|MutualExclusion == \A i,j \in Procs : (pc[i] = "cs" /\ pc[j] = "cs") => i = j
    #|====
  let r = @moon-tla.check_spec_sources(
    src, "CONSTANT Procs = {east,west,north}\nINVARIANT MutualExclusion",
  )
  let d = checked_diagnosis(r)
  let m = d.mutex.unwrap()
  assert_eq(d.kind, "mutex_stale_check")
  assert_eq(d.root_step, Some(6))
  assert_eq(m.check_step, 4)
  assert_true(m.occupant != m.entrant)
  assert_eq(d.events.map(e => e.action), [
    "Read(\{m.entrant})",
    "Write(\{m.occupant})",
    "Write(\{m.entrant})",
  ])
  assert_eq(d.events.map(e => e.step), [4, 5, 6])
  assert_eq(d.events[2].diffs.map(v => v.name), ["pc", "flag"])
  // Preserve all action names, bindings and diffs, but lose the typed check.
  let trace = r.trace.copy()
  trace[3] = { ..trace[3], values: [], }
  let generic = @moon-tla.diagnose_counterexample({ ..r, trace, }).unwrap()
  assert_eq(generic.kind, "generic")
  assert_eq(generic.root_step, None)
  assert_eq(generic.guard_condition, None)
  assert_true(generic.events.is_empty())
}

///|
test "same invariant and two owners without observed checks is not a stale check" {
  let src =
    #|---- MODULE Simultaneous ----
    #|VARIABLES pc, flag
    #|Init == pc = <<"checked","checked">> /\ flag = <<FALSE,FALSE>>
    #|Acquire == pc' = <<"cs","cs">> /\ flag' = <<TRUE,TRUE>>
    #|Next == Acquire
    #|MutualExclusion == ~(pc[1] = "cs" /\ pc[2] = "cs")
    #|====
  let r = @moon-tla.check_spec_sources(src, "INVARIANT MutualExclusion")
  assert_eq(r.status, InvariantViolation("MutualExclusion"))
  let d = @moon-tla.diagnose_counterexample(r).unwrap()
  assert_eq(d.kind, "generic")
  assert_true(d.mutex is None)
  assert_eq(d.repair, None)
  assert_true(d.events.is_empty())
}
