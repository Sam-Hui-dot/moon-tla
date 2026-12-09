---- MODULE BoundedView ----
EXTENDS Naturals
VARIABLES x, y

Init == x = 0 /\ y \in 0..1

Next == \/ /\ x' = x + 1
           /\ y' \in 0..1
        \/ /\ x' = x
           /\ y' = 1 - y

Small == x <= 3
Natural == x \in Nat
Forward == x' >= x /\ y' = y
Project == x
TypeOK == x \in Nat /\ y \in 0..1
====
