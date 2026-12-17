---- MODULE LockOrderBuggy ----
EXTENDS Integers
VARIABLES pc, owner

Procs == {1, 2}
First(p) == p
Second(p) == 3 - First(p)

Init == /\ pc = [p \in Procs |-> "idle"]
        /\ owner = [lock \in Procs |-> 0]

TakeFirst(p) ==
    /\ pc[p] = "idle"
    /\ owner[First(p)] = 0
    /\ owner' = [owner EXCEPT ![First(p)] = p]
    /\ pc' = [pc EXCEPT ![p] = "waiting"]

TakeSecond(p) ==
    /\ pc[p] = "waiting"
    /\ owner[Second(p)] = 0
    /\ owner' = [owner EXCEPT ![Second(p)] = p]
    /\ pc' = [pc EXCEPT ![p] = "holding"]

Release(p) ==
    /\ pc[p] = "holding"
    /\ owner' = [lock \in Procs |-> 0]
    /\ pc' = [pc EXCEPT ![p] = "idle"]

Next == \E p \in Procs : TakeFirst(p) \/ TakeSecond(p) \/ Release(p)
TypeOK == /\ pc \in [Procs -> {"idle", "waiting", "holding"}]
          /\ owner \in [Procs -> 0..2]
Ownership == \A p \in Procs :
    /\ (pc[p] # "idle" => owner[First(p)] = p)
    /\ (pc[p] = "holding" => owner[Second(p)] = p)
====
