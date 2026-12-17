///|
/// A real transition, numbered like TraceStep (initial state = 1).
#derive(ToJson)
pub(all) struct DiagnosisEvent {
  label : String
  from_step : Int32
  step : Int32
  action : String
  diffs : Array[VarDiff]
}

///|
#derive(ToJson)
pub(all) struct RaftDoubleVote {
  term : Int64
  voter : String
  first_candidate : String
  second_candidate : String
  leaders : Array[String]
}

///|
#derive(ToJson)
pub(all) struct PrematureCommit {
  prepared : Array[String]
  missing : Array[String]
  committed : String
  aborted : String
}

///|
#derive(ToJson)
pub(all) struct StarvationLoop {
  waiting : String
  entering : String
  loop_start : Int32
  loop_end : Int32
}

///|
#derive(ToJson)
pub(all) struct MutexConflict {
  occupant : String
  entrant : String
  check_step : Int32
}

///|
/// The root is the destination of the first offending transition (the first
/// bypass on a starvation cycle). Generic summaries have no root or repair.
#derive(ToJson)
pub(all) struct CounterexampleDiagnosis {
  kind : String
  summary : String
  root_step : Int32?
  events : Array[DiagnosisEvent]
  guard_condition : String?
  repair : String?
  raft : RaftDoubleVote?
  two_phase : PrematureCommit?
  starvation : StarvationLoop?
  mutex : MutexConflict?
  deadlock : DeadlockDiagnosis?
}

///|
/// Look up typed values by declaration order, never by parsing display strings.
fn CheckResult::value_at(
  self : CheckResult,
  i : Int32,
  name : String,
) -> TlaVal? {
  for j, variable in self.variables {
    if variable == name {
      return self.trace[i].values.get(j)
    }
  }
  None
}

///|
fn CheckResult::field_at(
  self : CheckResult,
  i : Int32,
  name : String,
  key : TlaVal,
) -> TlaVal? {
  guard self.value_at(i, name) is Some(f) else { return None }
  func_lookup(f, key)
}

///|
fn CheckResult::entries_at(
  self : CheckResult,
  i : Int32,
  name : String,
) -> Array[(TlaVal, TlaVal)] {
  guard self.value_at(i, name) is Some(f) else { return [] }
  val_to_func_entries(f, name) catch {
    _ => []
  }
}

///|
fn CheckResult::event(
  self : CheckResult,
  i : Int32,
  label : String,
) -> DiagnosisEvent {
  let st = self.trace[i]
  {
    label,
    from_step: self.trace[i - 1].step,
    step: st.step,
    action: st.action,
    diffs: st.diffs,
  }
}

///|
/// Find when a field acquired the value it still has at the given state.
fn CheckResult::changed_at(
  self : CheckResult,
  i : Int32,
  name : String,
  key : TlaVal,
) -> Int32? {
  guard self.field_at(i, name, key) is Some(value) else { return None }
  for j = i; j > 0; j = j - 1 {
    guard self.field_at(j - 1, name, key) is Some(before) else { return None }
    if before != value {
      return Some(j)
    }
  }
  None
}

///|
fn diagnose_raft(r : CheckResult) -> CounterexampleDiagnosis? {
  let end = r.trace.length() - 1
  let roles = r.entries_at(end, "state")
  let leaders = roles
    .filter(pair => pair.1 == Str("leader"))
    .map(pair => pair.0)
  for i in 1..<r.trace.length() {
    if !r.trace[i].action.has_prefix("GrantVote(") {
      continue
    }
    for (voter, second) in r.entries_at(i, "votedFor") {
      // A timeout self-vote counts. Nil, a re-grant and a new term do not.
      guard r.field_at(i - 1, "votedFor", voter) is Some(first) &&
        first != second &&
        r.field_at(i, "currentTerm", voter) is Some(Int(term)) &&
        r.field_at(i - 1, "currentTerm", voter) == Some(Int(term)) &&
        r.field_at(i - 1, "currentTerm", second) == Some(Int(term)) &&
        r.field_at(i - 1, "votesGranted", first) is Some(Set(earlier)) &&
        set_contains(earlier, voter) &&
        r.field_at(i - 1, "state", second) == Some(Str("candidate")) &&
        r.field_at(i - 1, "votesGranted", second) is Some(Set(old)) &&
        !set_contains(old, voter) &&
        r.field_at(i, "votesGranted", second) is Some(Set(granted)) &&
        set_contains(granted, voter) &&
        r.changed_at(i - 1, "votedFor", voter) is Some(voted) else {
        continue
      }
      // A new term can start with another vote for the very same server.
      let prior = voted.max(
        r.changed_at(i - 1, "currentTerm", voter).unwrap_or(0),
      )
      guard r.field_at(prior, "currentTerm", voter) == Some(Int(term)) &&
        r.field_at(prior, "votesGranted", first) is Some(Set(recorded)) &&
        set_contains(recorded, voter) else {
        continue
      }
      // Identify winners independently. A vote can also go to a losing candidate.
      let winners = leaders.filter(c => {
        r.field_at(end, "currentTerm", c) == Some(Int(term))
      })
      guard winners.length() == 2 &&
        winners.every(fn(c) {
          r.field_at(end, "votesGranted", c) is Some(Set(votes)) &&
          votes.length() * 2 > roles.length()
        }) else {
        continue
      }
      let events = [r.event(prior, "First vote"), r.event(i, "Repeat vote")]
      for c in winners {
        guard r.changed_at(end, "state", c) is Some(won) &&
          r.field_at(won - 1, "state", c) == Some(Str("candidate")) &&
          r.field_at(won, "currentTerm", c) == Some(Int(term)) else {
          return None
        }
        events.push(r.event(won, "Leader " + format_val(c)))
      }
      events.sort_by((a, b) => a.step.compare(b.step))
      let names = winners.map(format_val)
      let v = format_val(voter)
      let a = format_val(first)
      let b = format_val(second)
      return Some({
        kind: "raft_double_vote",
        summary: "In term \{term}, \{v} voted for \{a}, then \{b}. \{names[0]} and \{names[1]} both won majorities in that term.",
        root_step: Some(r.trace[i].step),
        events,
        guard_condition: Some(
          "currentTerm[cand] > currentTerm[voter] \\/ votedFor[voter] \\in {Nil, cand}",
        ),
        repair: Some(
          "RaftElection · GrantVote allows a different candidate only in a newer term.",
        ),
        deadlock: None,
        mutex: None,
        raft: Some({
          term,
          voter: v,
          first_candidate: a,
          second_candidate: b,
          leaders: names,
        }),
        two_phase: None,
        starvation: None,
      })
    }
  }
  None
}

///|
fn diagnose_commit(r : CheckResult) -> CounterexampleDiagnosis? {
  let end = r.trace.length() - 1
  let final_states = r.entries_at(end, "rmState")
  guard final_states.filter(p => p.1 == Str("committed")).get(0)
    is Some((yes, _)) &&
    final_states.filter(p => p.1 == Str("aborted")).get(0) is Some((no, _)) &&
    r.changed_at(end, "rmState", yes) is Some(commit) &&
    r.changed_at(end, "rmState", no) is Some(abort) &&
    r.trace[commit].action.has_prefix("RMRcvCommitMsg(") &&
    r.trace[abort].action.has_prefix("RMChooseToAbort(") else {
    return None
  }
  for i in 1..<commit {
    guard r.trace[i].action == "TMCommit" &&
      r.value_at(i - 1, "tmState") == Some(Str("init")) &&
      r.value_at(i, "tmState") == Some(Str("committed")) &&
      r.value_at(i - 1, "tmPrepared") is Some(Set(prepared)) &&
      !prepared.is_empty() else {
      continue
    }
    let missing = r
      .entries_at(i - 1, "rmState")
      .map(p => p.0)
      .filter(k => !set_contains(prepared, k))
    guard missing.contains(no) else { continue }
    let events = [
      r.event(i, "Premature commit"),
      r.event(commit, "Commit " + format_val(yes)),
      r.event(abort, "Abort " + format_val(no)),
    ]
    events.sort_by((a, b) => a.step.compare(b.step))
    let ready = prepared.map(format_val)
    let absent = missing.map(format_val)
    let accepted = format_val(yes)
    let rejected = format_val(no)
    return Some({
      kind: "two_phase_early_commit",
      summary: "TMCommit ran with acknowledgements from {\{ready.join(", ")}} and none from {\{absent.join(", ")}}. \{accepted} committed and \{rejected} aborted.",
      root_step: Some(r.trace[i].step),
      events,
      guard_condition: Some("tmPrepared = RM"),
      repair: Some("TwoPhase · TMCommit must wait for every resource manager."),
      raft: None,
      deadlock: None,
      mutex: None,
      starvation: None,
      two_phase: Some({
        prepared: ready,
        missing: absent,
        committed: accepted,
        aborted: rejected,
      }),
    })
  }
  None
}

///|
fn diagnose_starvation(r : CheckResult) -> CounterexampleDiagnosis? {
  let end = r.trace.length() - 1
  guard r.lasso_loop_start is Some(anchor) &&
    anchor > 0 &&
    anchor <= end &&
    r.trace[anchor - 1].values == r.trace[end].values else {
    return None
  }
  let start = anchor - 1
  for (waiter, pc) in r.entries_at(start, "pc") {
    if pc != Str("wait") {
      continue
    }
    let mut waiting = true
    for j in start..<=end {
      if r.field_at(j, "pc", waiter) != Some(Str("wait")) {
        waiting = false
        break
      }
    }
    if !waiting {
      continue
    }
    for i in anchor..<=end {
      guard r.value_at(i - 1, "lock") == Some(Int(0L)) &&
        r.value_at(i, "lock") == Some(Int(1L)) else {
        continue
      }
      for (other, state) in r.entries_at(i, "pc") {
        guard state == Str("cs") &&
          r.field_at(i - 1, "pc", other) == Some(Str("wait")) else {
          continue
        }
        let w = format_val(waiter)
        let c = format_val(other)
        let last = r.trace[end].step
        let events : Array[DiagnosisEvent] = []
        for j in anchor..<=end {
          events.push(r.event(j, if i == j { "Bypass" } else { "Cycle" }))
        }
        return Some({
          kind: "starvation_lasso",
          summary: "States \{anchor}–\{last} loop back to state \{anchor}. Process \{w} stays in wait while \{c} takes the lock and enters cs on every cycle.",
          root_step: Some(r.trace[i].step),
          events,
          guard_condition: Some("~flag[Other(i)] \\/ turn = i"),
          repair: Some(
            "Weak fairness only guarantees progress for continuously enabled actions. PetersonLiveness · SetTurn gives the peer priority and EnterCS checks flag and turn.",
          ),
          raft: None,
          deadlock: None,
          mutex: None,
          two_phase: None,
          starvation: Some({
            waiting: w,
            entering: c,
            loop_start: anchor,
            loop_end: last,
          }),
        })
      }
    }
  }
  None
}

///|
/// A split check/enter race. Require an observed idle -> checked edge, a
/// competing entry during the gap, then a second entry without releasing.
/// Neither action names nor pretty-printed bindings are evidence.
fn diagnose_mutex(r : CheckResult) -> CounterexampleDiagnosis? {
  let end = r.trace.length() - 1
  let pcs = r.entries_at(end, "pc")
  let inside = pcs.filter(p => p.1 == Str("cs")).map(p => p.0)
  guard inside.length() == 2 else { return None }
  for entrant in inside {
    let occupant = if entrant == inside[0] { inside[1] } else { inside[0] }
    guard r.changed_at(end, "pc", entrant) == Some(end) &&
      end >= 3 &&
      r.field_at(end - 1, "pc", entrant) == Some(Str("checked")) &&
      r.changed_at(end - 1, "pc", entrant) is Some(check) &&
      r.field_at(check - 1, "pc", entrant) == Some(Str("idle")) &&
      r.changed_at(end, "pc", occupant) is Some(enter) &&
      check < enter &&
      enter < end &&
      r.field_at(enter - 1, "pc", occupant) == Some(Str("checked")) else {
      continue
    }
    // Stable domains, Boolean flags, no hidden third owner or intervening release.
    for i in (check - 1)..<=end {
      guard r.entries_at(i, "flag").length() == pcs.length() &&
        r.entries_at(i, "pc").length() == pcs.length() else {
        return None
      }
      for (id, _) in pcs {
        let active = (id == occupant && i >= enter) ||
          (id == entrant && i == end)
        guard r.field_at(i, "flag", id) == Some(Bool(active)) &&
          r.field_at(i, "pc", id) is Some(Str(label)) &&
          (if active {
            label == "cs"
          } else {
            label == "idle" || label == "checked"
          }) else {
          return None
        }
      }
    }
    let a = format_val(occupant)
    let b = format_val(entrant)
    let checked = r.trace[check].step
    return Some({
      kind: "mutex_stale_check",
      summary: "Process \{b} checked at state \{checked} while all flags were clear. Process \{a} then entered and still held its flag when \{b} entered the critical section.",
      root_step: Some(r.trace[end].step),
      events: [
        r.event(check, "Clear flags"),
        r.event(enter, "First entry"),
        r.event(end, "Conflicting entry"),
      ],
      guard_condition: Some(
        if pcs.length() == 2 {
          "~flag[Other(i)]"
        } else {
          "\\A j \\in Procs : ~flag[j]"
        },
      ),
      repair: Some(
        "Recheck for a competing owner atomically with entry, or use Peterson's flag and turn protocol for two processes.",
      ),
      deadlock: None,
      mutex: Some({ occupant: a, entrant: b, check_step: checked, }),
      raft: None,
      two_phase: None,
      starvation: None,
    })
  }
  None
}

///|
/// Explain a checked witness without re-running search. No trace means no
/// diagnosis. Unknown or incomplete patterns retain the original trace.
pub fn diagnose_counterexample(
  result : CheckResult,
) -> CounterexampleDiagnosis? {
  let trace = result.trace
  if result.status == Ok || trace.is_empty() {
    return None
  }
  if result.blocked_endpoint() is Some(d) {
    let n = d.blocked_actions.length()
    return Some({
      kind: "deadlock_guard",
      summary: "Deadlock at state \{d.step}. All \{n} action instances have a false guard.",
      root_step: Some(d.step),
      events: if trace.length() > 1 {
        [result.event(trace.length() - 1, "Reached deadlock")]
      } else {
        []
      },
      guard_condition: None,
      repair: None,
      raft: None,
      mutex: None,
      two_phase: None,
      starvation: None,
      deadlock: Some(d),
    })
  }
  let diagnosis = match result.status {
    InvariantViolation("MutualExclusion") => diagnose_mutex(result)
    InvariantViolation("ElectionSafety") => diagnose_raft(result)
    InvariantViolation("TCConsistent") => diagnose_commit(result)
    LivenessViolation("StarvationFree") => diagnose_starvation(result)
    _ => None
  }
  if diagnosis is Some(_) {
    return diagnosis
  }
  Some({
    kind: "generic",
    summary: "\{result.status_text} · \{trace.length()} states, \{trace.length()-1} transitions.",
    root_step: None,
    events: [],
    guard_condition: None,
    repair: None,
    raft: None,
    deadlock: None,
    mutex: None,
    two_phase: None,
    starvation: None,
  })
}
