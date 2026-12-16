---- MODULE SharedGate ----
CONSTANT Procs
VARIABLES pc, flag

TypeOK == /\ pc \in [Procs -> {"idle", "checked", "cs"}]
          /\ flag \in [Procs -> BOOLEAN]

Init == /\ pc = [i \in Procs |-> "idle"]
        /\ flag = [i \in Procs |-> FALSE]

Observe(i) ==
    /\ pc[i] = "idle"
    /\ \A j \in Procs : ~flag[j]
    /\ pc' = [pc EXCEPT ![i] = "checked"]
    /\ UNCHANGED flag

Acquire(i) ==
    /\ pc[i] = "checked"
    \* Recheck ownership atomically with entry.
    /\ \A j \in Procs : ~flag[j]
    /\ pc' = [pc EXCEPT ![i] = "cs"]
    /\ flag' = [flag EXCEPT ![i] = TRUE]

Release(i) ==
    /\ pc[i] = "cs"
    /\ pc' = [pc EXCEPT ![i] = "idle"]
    /\ flag' = [flag EXCEPT ![i] = FALSE]

Next == \E i \in Procs : Observe(i) \/ Acquire(i) \/ Release(i)
MutualExclusion == \A i,j \in Procs : (pc[i] = "cs" /\ pc[j] = "cs") => i = j
====
