\* ©Hayabusa Cloud Co., Ltd. 2026. All rights reserved.
\* Use of this source code is governed by a MIT-style
\* license that can be found in the LICENSE file.

------------------------ MODULE BoundedPool ------------------------
EXTENDS Integers

\* Run TLC with BoundedPool.cfg. Two callers each perform two Get/Put
\* pairs. Four-bit words put both cursor and sequence wrap in reach.
\* Each step executes one atomic load or CAS. A miss retries the call.
VARIABLES capacity, queue, fifo, a, b
vars == <<capacity, queue, fifo, a, b>>

None == -1
Caller == [pc |-> "read", left |-> 4, index |-> None, pos |-> 0, old |-> 0]
Wrap(x) == IF x < 16 THEN x ELSE x - 16
Init == \E n \in {1, 2} :
    capacity = n /\ a = Caller /\ b = Caller
    /\ queue = [head |-> 14, tail |-> Wrap(14+n), x |-> 12+n, y |-> 15]
    /\ fifo = [first |-> 0, last |-> IF n = 2 THEN 1 ELSE None]

\* The low bits select a slot in a cursor or an index in a packed word.
Odd(x) == x \in {1,3,5,7,9,11,13,15}
Low(x) == IF capacity = 2 /\ Odd(x) THEN 1 ELSE 0
High(x) == x - Low(x)
Getting(w) == w.left \in {4, 2}
Cursor(w) == IF Getting(w) THEN queue.head ELSE queue.tail
Entry(w) == IF Low(w.pos) = 0 THEN queue.x ELSE queue.y
Expected(w) == Wrap(2 * High(w.pos)) + (IF Getting(w) THEN capacity ELSE 0)
Blocked(w) == Wrap(High(Entry(w)) + capacity) = Expected(w)
Transfer(w) == w.pc = "cas" /\ Entry(w) = w.old
Advance(w) == w.pc \in {"finish", "help"} /\ Cursor(w) = w.pos

Restart(w) == [w EXCEPT !.pc = "read", !.pos = 0, !.old = 0]
Local(w) ==
    CASE w.pc = "read" -> [w EXCEPT !.pc = "check", !.pos = Cursor(w)]
      [] w.pc = "check" ->
           IF High(Entry(w)) = Expected(w)
           THEN [w EXCEPT !.pc = "cas", !.old = Entry(w)]
           ELSE IF Blocked(w) THEN Restart(w) ELSE [w EXCEPT !.pc = "help"]
      [] w.pc = "cas" ->
           IF Transfer(w)
           THEN [w EXCEPT !.pc = "finish", !.old = 0,
                          !.index = IF Getting(w) THEN Low(w.old) ELSE None]
           ELSE Restart(w)
      [] w.pc = "finish" -> [Restart(w) EXCEPT !.left = @ - 1]
      [] OTHER -> Restart(w)

Store(w) ==
    LET word == Wrap(Expected(w) + capacity) + (IF Getting(w) THEN 0 ELSE w.index)
    IN IF Low(w.pos) = 0 THEN [queue EXCEPT !.x = word] ELSE [queue EXCEPT !.y = word]
Bump(w) == IF Getting(w) THEN [queue EXCEPT !.head = Wrap(@+1)]
                          ELSE [queue EXCEPT !.tail = Wrap(@+1)]

\* An independent FIFO changes only at a successful entry CAS.
Empty == fifo.first = None
Full == IF capacity = 1 THEN ~Empty ELSE fifo.last # None
Commit(w) == IF Getting(w) THEN [first |-> fifo.last, last |-> None]
             ELSE IF Empty THEN [fifo EXCEPT !.first = w.index]
             ELSE [fifo EXCEPT !.last = w.index]
Shared(w) == w.left > 0 /\ UNCHANGED capacity
             /\ queue' = (IF Transfer(w) THEN Store(w) ELSE IF Advance(w) THEN Bump(w) ELSE queue)
             /\ fifo' = (IF Transfer(w) THEN Commit(w) ELSE fifo)
A == Shared(a) /\ a' = Local(a) /\ UNCHANGED b
B == Shared(b) /\ b' = Local(b) /\ UNCHANGED a
Done == a.left = 0 /\ b.left = 0
Next == A \/ B \/ (Done /\ UNCHANGED vars)
Spec == Init /\ [][Next]_vars /\ WF_vars(A) /\ WF_vars(B)

\* Count physical entries independently of the reference FIFO.
Occupied(x) == IF capacity = 1 THEN Odd(x) ELSE x \in {2,3,6,7,10,11,14,15}
InSlot(i,x) == IF Occupied(x) /\ Low(x) = i THEN 1 ELSE 0
Count(i) == (IF a.index = i THEN 1 ELSE 0) + (IF b.index = i THEN 1 ELSE 0)
            + InSlot(i,queue.x) + (IF capacity = 2 THEN InSlot(i,queue.y) ELSE 0)
Exclusive == Count(0) = 1 /\ Count(1) = capacity - 1
Legal(w) ==
    ((w.pc = "check" /\ Blocked(w)) => (IF Getting(w) THEN Empty ELSE Full))
    /\ (Transfer(w) => (w.pos = Cursor(w)
        /\ (IF Getting(w) THEN Low(w.old) = fifo.first ELSE ~Full)))
Linearizable == Legal(a) /\ Legal(b)
Completion == <>Done

\* Induction for a ring of capacity C. Let H count successful takes and
\* T count publications, including C at initialization. Each cursor equals
\* its count or trails by one. Each residue has one q in [H,H+C).
\* With B(q) = 2*(q - q%C), its word is B(q)+C+index for q<T and B(q)
\* otherwise. Initially H=0, T=C and the indices form a permutation.
\*
\* A saved ticket p cannot exceed its count. In the same slot, B(q)-B(p)
\* equals 2*(q-p). For Get, q>=p. For Put, q<p forces q=H and p=T=H+C.
\* Thus a matching phase selects the exact frontier, its predecessor
\* witnesses empty or full, and a later phase permits helping. Reapply
\* this argument at CAS. A take installs B(p+C), and a return publishes
\* its held index. Each moves one index and leaves its cursor one behind.
\* Only the first successful cursor CAS closes that gap. This preserves
\* the invariant. In 64 bits the comparisons remain exact if fewer than
\* 2^62 positions separate a saved ticket from its count at its last use.
\*
\* In the finite workload, each transfer enables a finish and each gap
\* permits just one advance. With no more changes a fresh enabled call
\* succeeds. Weak fairness serves any remaining holder before an empty
\* queue can prevent further takes. Completion does not imply wait freedom.
====================================================================
