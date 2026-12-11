///|
test "PlusCal P-syntax: dependent initial values, define, either, and termination" {
  let src =
    #|---- MODULE Choices ----
    #|EXTENDS Integers, TLC
    #|(* --fair algorithm Choices
    #|variables x \in {1, 2}, y = x, ok = \A i, j \in {1, 2} : i + j > 0;
    #|define
    #|  Inc(n) == n + 1
    #|end define;
    #|begin
    #|  start: either
    #|      with a = Inc(x); b = a do
    #|        y := b;
    #|      end with;
    #|    or
    #|      when x = 2;
    #|      y := 4;
    #|    end either;
    #|  done: assert y > x;
    #|end algorithm; *)
    #|Safe == ok /\ (pc = "Done" => y > x)
    #|====
  let result = @moon-tla.check_pluscal_spec(
    src, "SPECIFICATION Spec\nINVARIANT Safe\nPROPERTY Termination",
  )
  assert_eq(result.status, Ok)
  assert_eq(result.distinct_states, 8)
}

///|
test "PlusCal C-syntax: atomic sequence, parallel RHS, and EXCEPT paths" {
  let src =
    #|---- MODULE Parallel ----
    #|EXTENDS Integers
    #|(* --fair algorithm Parallel {
    #|  variables x = 1, y = 2, r = [a |-> <<3, 4>>, b |-> 0];
    #|  {
    #|    First: x := y || y := x;
    #|           r.a[1] := @ + x || r.a[2] := @ + y || r.b := r.a[1];
    #|    Last: skip;
    #|  }
    #|} *)
    #|Safe == pc = "First" \/ (x = 2 /\ y = 1 /\ r.a = <<5, 5>> /\ r.b = 3)
    #|====
  let result = @moon-tla.check_pluscal_spec(
    src, "SPECIFICATION Spec\nINVARIANT Safe",
  )
  assert_eq(result.status, Ok)
  assert_eq(result.distinct_states, 3)
}

///|
test "PlusCal C-syntax: fair and fair+ processes, process locals, and goto" {
  let src =
    #|---- MODULE Processes ----
    #|EXTENDS Integers
    #|(* --algorithm Processes {
    #|  variable sent = FALSE;
    #|  fair process (Sender = 0)
    #|    variable ready = TRUE;
    #|  {
    #|    send:+ await ready; sent := TRUE;
    #|    finish: goto Done;
    #|  }
    #|  fair+ process (Receiver \in 1..2)
    #|    variables pending \in {TRUE}, seen = ~pending;
    #|  {
    #|    recv: await sent; seen := TRUE;
    #|  }
    #|} *)
    #|Correct == \A i \in 1..2 : pc[i] = "Done" => seen[i]
    #|====
  let generated = @moon-tla.translate_pluscal(src)
  assert_true(generated.contains("WF_vars(Sender)"))
  assert_true(generated.contains("SF_vars(send)"))
  assert_true(generated.contains("SF_vars(Receiver(self))"))
  let result = @moon-tla.check_spec_sources(
    generated, "SPECIFICATION Spec\nINVARIANT Correct\nPROPERTY Termination",
  )
  assert_eq(result.status, Ok)
  assert_eq(result.distinct_states, 9)
}

///|
test "PlusCal macro arguments can read and update process-local variables" {
  let src =
    #|---- MODULE Macros ----
    #|EXTENDS Integers
    #|(* --algorithm Macros {
    #|  macro increase(target, amount) { target := target + amount; }
    #|  macro twice(target, delta) { increase(target, 2 * delta); }
    #|  process (Worker \in 1..2)
    #|    variable acc = [n |-> self];
    #|  {
    #|    update: twice(acc.n, self);
    #|  }
    #|} *)
    #|Safe == \A id \in ProcSet : pc[id] = "Done" => acc[id].n = 3 * id
    #|====
  let result = @moon-tla.check_pluscal_spec(
    src, "SPECIFICATION Spec\nINVARIANT Safe",
  )
  assert_eq(result.status, Ok)
  assert_eq(result.distinct_states, 4)
}

///|
test "PlusCal P-syntax: calls from a procedure, recursion, and restoration" {
  let src =
    #|---- MODULE Procedures ----
    #|EXTENDS Integers, Sequences
    #|(* --fair algorithm Procedures
    #|variables total = 0;
    #|procedure RecordValue(value = 0)
    #|begin
    #|  add: total := total + value; return;
    #|end procedure;
    #|procedure Count(n = 0)
    #|variables saved = n;
    #|begin
    #|  descend: if n > 0 then call Count(n - 1); end if;
    #|  record: call RecordValue(saved);
    #|  ret: return;
    #|end procedure;
    #|begin
    #|  start: call Count(3);
    #|end algorithm; *)
    #|Safe == pc = "Done" => total = 6 /\ n = 0 /\ saved = 0 /\ value = 0 /\ stack = <<>>
    #|====
  let result = @moon-tla.check_pluscal_spec(
    src, "SPECIFICATION Spec\nINVARIANT Safe\nPROPERTY Termination",
  )
  assert_eq(result.status, Ok)
  assert_true(result.distinct_states > 12)
}

///|
test "PlusCal tail recursion reuses the caller's continuation" {
  let src =
    #|---- MODULE TailRecursion ----
    #|EXTENDS Integers, Sequences
    #|(* --fair algorithm TailRecursion {
    #|  variable count = 0;
    #|  procedure Count(n = 0) {
    #|    loop: if (n > 0) { count := count + 1; call Count(n - 1); return; }
    #|          else { return; }
    #|  }
    #|  { start: call Count(3); }
    #|} *)
    #|Safe == Len(stack) <= 1 /\ (pc = "Done" => count = 3)
    #|====
  let result = @moon-tla.check_pluscal_spec(
    src, "SPECIFICATION Spec\nINVARIANT Safe\nPROPERTY Termination",
  )
  assert_eq(result.status, Ok)
  assert_eq(result.distinct_states, 6)
}

///|
test "PlusCal replaces a stale translation and preserves the rest of the module" {
  let src =
    #|---- MODULE Replace ----
    #|EXTENDS Integers
    #|(* --algorithm Replace variables x = 0;
    #|begin L: x := 1; end algorithm; *)
    #|\** BEGIN TRANSLATION old checksum
    #|deliberately invalid old translation (*
    #|\** END TRANSLATION
    #|Safe == x \in {0, 1}
    #|====
  let translated = @moon-tla.translate_pluscal(src)
  assert_false(translated.contains("deliberately invalid"))
  assert_true(translated.contains("Safe == x"))
  assert_eq(@moon-tla.translate_pluscal(translated), translated)
}

///|
test "PlusCal adds labels to an unlabeled sequential program and checks Spec by default" {
  let src =
    #|---- MODULE AutoLabels ----
    #|EXTENDS Integers
    #|(* --fair algorithm AutoLabels {
    #|  variable x = 0;
    #|  { x := 1; x := 2; }
    #|} *)
    #|Safe == x \in 0..2
    #|====
  let result = @moon-tla.check_pluscal_spec(
    src, "INVARIANT Safe\nPROPERTY Termination",
  )
  assert_eq(result.status, Ok)
  assert_eq(result.distinct_states, 3)
}

///|
test "PlusCal resolves repeated process labels locally and renames TLA+ collisions" {
  let src =
    #|---- MODULE RepeatedLabels ----
    #|EXTENDS Naturals
    #|(* --algorithm RepeatedLabels {
    #|  variable t = 0;
    #|  process (Left = 1) { Left: goto Step; Step: t := 1; }
    #|  process (Right = 2) { Right: goto Step; Step: t := 2; }
    #|} *)
    #|Safe == pc[1] \in {"Left_", "Step_", "Done"} /\ pc[2] \in {"Right_", "Step", "Done"}
    #|====
  let result = @moon-tla.check_pluscal_spec(src, "INVARIANT Safe")
  assert_eq(result.status, Ok)
  assert_eq(result.distinct_states, 10)
}

///|
test "PlusCal process-local nondeterministic init uses each process's domain" {
  let src =
    #|---- MODULE LocalDomains ----
    #|EXTENDS Integers
    #|(* --algorithm LocalDomains {
    #|  process (Worker \in 1..2)
    #|    variables a \in {self}, b \in {a, a + 2};
    #|  { step: skip; }
    #|} *)
    #|Safe == \A id \in ProcSet : a[id] = id /\ b[id] \in {id, id + 2}
    #|====
  let result = @moon-tla.check_pluscal_spec(src, "INVARIANT Safe")
  assert_eq(result.status, Ok)
  assert_eq(result.distinct_states, 16)
}

///|
test "PlusCal print and assert compile into TLC effects with source positions" {
  let src =
    #|---- MODULE Effects ----
    #|EXTENDS TLC
    #|(* --algorithm Effects { { Show: print "message"; assert FALSE; } } *)
    #|====
  let translated = @moon-tla.translate_pluscal(src)
  assert_true(translated.contains("PrintT((\"message\"))"))
  assert_true(translated.contains("PlusCal assertion at 3:"))
  let message = try @moon-tla.check_pluscal_spec(src, "") catch {
    err => @moon-tla.error_message(err)
  } noraise {
    _ => "assertion was missed"
  }
  assert_true(message.contains("TLC Assert failed"))
}

///|
fn pcal_reject(body : String, diagnostic : String) -> Unit raise {
  let src = "---- MODULE Invalid ----\n(* --algorithm Invalid { variable x = 0; { \{body} } } *)\n===="
  let message = try @moon-tla.translate_pluscal(src) catch {
    err => @moon-tla.error_message(err)
  } noraise {
    _ => "translation succeeded"
  }
  assert_true(message.has_prefix("PlusCal 2:"))
  assert_true(message.contains(diagnostic))
}

///|
test "PlusCal diagnostics name invalid labels, procedures, and unsupported statements" {
  pcal_reject("L: goto Missing;", "undefined label 'Missing'")
  pcal_reject("L: call Missing();", "undefined procedure 'Missing'")
  pcal_reject("L: skip; L: skip;", "duplicate label 'L'")
  pcal_reject("L: x := 1; x := 2;", "label is required before assigning 'x'")
  pcal_reject(
    "L: with (x = 0) { M: skip; }", "with body cannot contain a label",
  )
  pcal_reject("L: skip; while (TRUE) { skip; }", "requires a label")
  pcal_reject("L: return 1;", "expected ';'")
}

///|
test "PlusCal rejects a process-local variable that redeclares a global" {
  let source =
    #|---- MODULE LocalShadow ----
    #|(* --algorithm A {
    #|  variable x = 1;
    #|  process (Worker = 1)
    #|    variable x = 2;
    #|  { Start: skip; }
    #|} *)
    #|====
  let result = try {
    ignore(@moon-tla.translate_pluscal(source))
    ""
  } catch {
    err => @moon-tla.error_message(err)
  }
  assert_true(result.contains("process variable 'x' redeclares a global"))
}
