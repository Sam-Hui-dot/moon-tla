///|
/// Every cited edge must be the original edge, including the source values.
fn checked_diagnosis(
  r : @moon-tla.CheckResult,
) -> @moon-tla.CounterexampleDiagnosis raise {
  let d = @moon-tla.diagnose_counterexample(r).unwrap()
  assert_true(d.events.any(e => Some(e.step) == d.root_step))
  for e in d.events {
    let before = r.trace[e.step - 2]
    let after = r.trace[e.step - 1]
    assert_eq(e.from_step, before.step)
    assert_eq(e.step, after.step)
    assert_eq(e.action, after.action)
    assert_eq(e.diffs, after.diffs)
    for diff in e.diffs {
      assert_true(
        before.bindings.any(b => b.name == diff.name && b.value == diff.before),
      )
      assert_true(
        after.bindings.any(b => b.name == diff.name && b.value == diff.after),
      )
    }
  }
  d
}

///|
/// Single election round with an optional startup transition. The full demo
/// modules are checked separately by the web smoke suite.
fn election_round(
  servers : String,
  startup : Bool,
) -> @moon-tla.CheckResult raise {
  let src =
    #|---- MODULE Round ----
    #|EXTENDS Integers, FiniteSets
    #|CONSTANTS Servers, Nil, Started
    #|VARIABLES state, votedFor, currentTerm, votesGranted, ready
    #|Init == /\ state = [i \in Servers |-> "follower"]
    #|        /\ votedFor = [i \in Servers |-> Nil]
    #|        /\ currentTerm = [i \in Servers |-> 6]
    #|        /\ votesGranted = [i \in Servers |-> {}]
    #|        /\ ready = Started
    #|Start == ~ready /\ ready' = TRUE /\ UNCHANGED <<state, votedFor, currentTerm, votesGranted>>
    #|Timeout(i) ==
    #|    /\ ready /\ state[i] = "follower"
    #|    /\ state' = [state EXCEPT ![i] = "candidate"]
    #|    /\ currentTerm' = [currentTerm EXCEPT ![i] = @ + 1]
    #|    /\ votedFor' = [votedFor EXCEPT ![i] = i]
    #|    /\ votesGranted' = [votesGranted EXCEPT ![i] = {i}]
    #|    /\ UNCHANGED ready
    #|GrantVote(v,c) ==
    #|    /\ v # c /\ state[c] = "candidate" /\ currentTerm[v] = currentTerm[c]
    #|    /\ v \notin votesGranted[c]
    #|    /\ votedFor' = [votedFor EXCEPT ![v] = c]
    #|    /\ votesGranted' = [votesGranted EXCEPT ![c] = @ \cup {v}]
    #|    /\ UNCHANGED <<state, currentTerm, ready>>
    #|BecomeLeader(i) ==
    #|    /\ state[i] = "candidate" /\ Cardinality(votesGranted[i])*2 > Cardinality(Servers)
    #|    /\ state' = [state EXCEPT ![i] = "leader"]
    #|    /\ UNCHANGED <<votedFor, currentTerm, votesGranted, ready>>
    #|Next == Start \/ (\E i \in Servers : Timeout(i) \/ BecomeLeader(i) \/ (\E c \in Servers : GrantVote(i,c)))
    #|ElectionSafety == \A i,j \in Servers : (state[i] = "leader" /\ state[j] = "leader" /\ currentTerm[i] = currentTerm[j]) => i = j
    #|====
  let started = if startup { "FALSE" } else { "TRUE" }
  @moon-tla.check_spec_sources(
    src,
    "CONSTANTS Servers = \{servers} Nil = Nil Started = \{started}\nINVARIANT ElectionSafety",
  )
}

///|
fn assert_round(
  r : @moon-tla.CheckResult,
  servers : Array[String],
) -> Unit raise {
  assert_eq(r.status, InvariantViolation("ElectionSafety"))
  let d = checked_diagnosis(r)
  let vote = d.raft.unwrap()
  assert_eq(d.kind, "raft_double_vote")
  assert_eq(vote.term, 7L)
  let a = vote.first_candidate
  let b = vote.second_candidate
  assert_true(servers.contains(a) && servers.contains(b) && a != b)
  assert_eq(vote.voter, a)
  assert_eq(vote.leaders.length(), 2)
  assert_true(vote.leaders.contains(a) && vote.leaders.contains(b))
  let grants = r.trace.filter(s => s.action.has_prefix("GrantVote("))
  assert_eq(d.root_step, Some(grants[0].step))
  assert_eq(grants[0].action, "GrantVote(\{a}, \{b})")
  let actions = d.events.map(e => e.action)
  assert_eq(actions.length(), 4)
  assert_eq(actions[0], "Timeout(\{a})")
  assert_eq(actions[1], grants[0].action)
  for leader in vote.leaders {
    assert_true(actions.contains("BecomeLeader(\{leader})"))
  }
  assert_eq(
    d.guard_condition,
    Some(
      "currentTerm[cand] > currentTerm[voter] \\/ votedFor[voter] \\in {Nil, cand}",
    ),
  )
}

///|
test "Raft finds first same-term vote change including a self-vote" {
  assert_round(election_round("{n1,n2,n3}", false), ["n1", "n2", "n3"])
}

///|
test "Raft rechecks renamed servers and shifts with the startup prefix" {
  let plain = election_round("{alpha,beta,gamma}", false)
  let shifted = election_round("{alpha,beta,gamma}", true)
  assert_round(plain, ["alpha", "beta", "gamma"])
  assert_round(shifted, ["alpha", "beta", "gamma"])
  assert_eq(
    checked_diagnosis(shifted).root_step.unwrap(),
    checked_diagnosis(plain).root_step.unwrap() + 1,
  )
}

///|
test "Raft rejects missing typed vote evidence even if actions and displays match" {
  let r = election_round("{a,b,c}", false)
  let trace = r.trace.map(s => { ..s, values: [], })
  let d = @moon-tla.diagnose_counterexample({ ..r, trace, }).unwrap()
  assert_eq(d.kind, "generic")
  assert_eq(d.guard_condition, None)
}

///|
test "2PC reports missing acknowledgements and both conflicting decisions" {
  let src =
    #|---- MODULE Decisions ----
    #|CONSTANTS RM, A, B
    #|VARIABLES tmState, rmState, tmPrepared
    #|Init == /\ tmState = "init" /\ tmPrepared = {A}
    #|        /\ rmState = [r \in RM |-> IF r = A THEN "prepared" ELSE "working"]
    #|RMChooseToAbort(r) == r = B /\ rmState[r] = "working" /\ rmState' = [rmState EXCEPT ![r] = "aborted"] /\ UNCHANGED <<tmState, tmPrepared>>
    #|TMCommit == rmState[B] = "aborted" /\ tmPrepared # {} /\ tmState' = "committed" /\ UNCHANGED <<rmState, tmPrepared>>
    #|RMRcvCommitMsg(r) == tmState = "committed" /\ r = A /\ rmState' = [rmState EXCEPT ![r] = "committed"] /\ UNCHANGED <<tmState, tmPrepared>>
    #|Next == TMCommit \/ (\E r \in RM : RMChooseToAbort(r) \/ RMRcvCommitMsg(r))
    #|TCConsistent == \A x,y \in RM : ~(rmState[x] = "committed" /\ rmState[y] = "aborted")
    #|====
  let r = @moon-tla.check_spec_sources(
    src, "CONSTANTS RM = {east, west, south} A = east B = west\nINVARIANT TCConsistent",
  )
  let d = checked_diagnosis(r)
  let facts = d.two_phase.unwrap()
  assert_eq(d.kind, "two_phase_early_commit")
  assert_eq(facts.prepared, ["east"])
  assert_eq(facts.missing.length(), 2)
  assert_true(facts.missing.contains("south") && facts.missing.contains("west"))
  assert_eq((facts.committed, facts.aborted), ("east", "west"))
  assert_eq(d.events.map(e => e.action), [
    "RMChooseToAbort(west)", "TMCommit", "RMRcvCommitMsg(east)",
  ])
  assert_eq(r.trace[d.root_step.unwrap() - 1].action, "TMCommit")
  assert_eq(d.guard_condition, Some("tmPrepared = RM"))
}

///|
test "starvation requires continuous waiting and a closed loop with a competing entry" {
  let src =
    #|---- MODULE Loop ----
    #|VARIABLES lock, pc
    #|vars == <<lock, pc>>
    #|Init == lock = 0 /\ pc = [i \in {7,9} |-> "wait"]
    #|Enter == lock = 0 /\ lock' = 1 /\ pc' = [pc EXCEPT ![9] = "cs"]
    #|Leave == lock = 1 /\ lock' = 0 /\ pc' = [pc EXCEPT ![9] = "wait"]
    #|Next == Enter \/ Leave
    #|Spec == Init /\ [][Next]_vars /\ WF_vars(Next)
    #|StarvationFree == (pc[7] = "wait") ~> (pc[7] = "cs")
    #|====
  let r = @moon-tla.check_spec_sources(
    src, "SPECIFICATION Spec\nPROPERTY StarvationFree",
  )
  let d = checked_diagnosis(r)
  let cycle = d.starvation.unwrap()
  assert_eq((cycle.waiting, cycle.entering), ("7", "9"))
  assert_eq(Some(cycle.loop_start), r.lasso_loop_start)
  assert_eq(cycle.loop_end, r.trace.length())
  assert_eq(d.events.length(), cycle.loop_end - cycle.loop_start)
  assert_eq(r.trace[d.root_step.unwrap() - 1].action, "Enter")
  assert_eq(
    r.trace[cycle.loop_start - 1].values,
    r.trace[cycle.loop_end - 1].values,
  )
  for
    anchor in [None, Some(0), Some(cycle.loop_end), Some(cycle.loop_start + 1)] {
    let incomplete = { ..r, lasso_loop_start: anchor, }
    assert_eq(
      @moon-tla.diagnose_counterexample(incomplete).unwrap().kind,
      "generic",
    )
  }
}

///|
test "ordinary violation retains raw trace without guessing a repair, pass has no diagnosis" {
  let src =
    #|---- MODULE Plain ----
    #|VARIABLE x
    #|Init == x = 0
    #|Next == x' = 1
    #|Safe == x = 0
    #|====
  let r = @moon-tla.check_spec_sources(src, "INVARIANT Safe")
  let d = @moon-tla.diagnose_counterexample(r).unwrap()
  assert_eq(d.kind, "generic")
  assert_true(d.summary.contains(r.status_text))
  assert_true(d.events.is_empty())
  assert_eq(d.root_step, None)
  assert_eq(d.repair, None)
  assert_eq(r.trace.length(), 2)
  let pass = @moon-tla.check_spec_sources(src, "")
  assert_true(@moon-tla.diagnose_counterexample(pass) is None)
}

///|
test "a liveness failure without a continuously waiting process stays generic" {
  let src =
    #|---- MODULE Alternating ----
    #|VARIABLES lock, pc
    #|vars == <<lock, pc>>
    #|Init == lock = 0 /\ pc = [i \in {7,9} |-> "wait"]
    #|Enter == lock = 0 /\ lock' = 1 /\ pc' = [i \in {7,9} |-> IF i = 7 THEN "idle" ELSE "cs"]
    #|Leave == lock = 1 /\ lock' = 0 /\ pc' = [i \in {7,9} |-> "wait"]
    #|Next == Enter \/ Leave
    #|Spec == Init /\ [][Next]_vars /\ WF_vars(Next)
    #|StarvationFree == (pc[7] = "wait") ~> (pc[7] = "cs")
    #|====
  let r = @moon-tla.check_spec_sources(
    src, "SPECIFICATION Spec\nPROPERTY StarvationFree",
  )
  assert_eq(r.status, LivenessViolation("StarvationFree"))
  assert_true(r.lasso_loop_start is Some(_))
  assert_eq(@moon-tla.diagnose_counterexample(r).unwrap().kind, "generic")
}
