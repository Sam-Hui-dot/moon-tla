///|
test "standalone C block keeps nested label spans" {
  let src =
    #|---- MODULE Nested ----
    #|(* --algorithm Nested {
    #|variables x = 0;
    #|{
    #|  {
    #|    A: x := 1;
    #|    B: x := 2;
    #|  }
    #|}
    #|} *)
    #|====
  let rows = mapped_rows(src)
  rows.sort_by((a, b) => a.action.compare(b.action))
  assert_eq(rows.map(r => r.action), ["A", "B"])
  assert_eq(rows.map(r => r.source.unwrap().start_line), [6, 7])
  assert_eq(rows.map(r => r.source.unwrap().end_line), [6, 7])
}

///|
test "explicit block and macro labels own the enclosing source span" {
  let src =
    #|---- MODULE Spans ----
    #|(* --algorithm Spans {
    #|variables x = 0;
    #|macro setX() { x := 2; }
    #|{
    #|  A: {
    #|    x := 1;
    #|  }
    #|  B: setX();
    #|}
    #|} *)
    #|====
  let rows = mapped_rows(src)
  rows.sort_by((a, b) => a.action.compare(b.action))
  assert_eq(rows.map(r => r.action), ["A", "B"])
  assert_eq(rows.map(r => r.source.unwrap().start_line), [6, 9])
  assert_eq(rows.map(r => r.source.unwrap().end_line), [8, 9])
}

///|
test "explicit block keeps the first child before a nested label" {
  let src =
    #|---- MODULE Split ----
    #|(* --algorithm Split {
    #|variable x = 0;
    #|{
    #| A: {
    #|   x :=
    #|     1;
    #|   B: x := 2;
    #| }
    #|}
    #|} *)
    #|====
  let rows = mapped_rows(src)
  assert_eq(rows.map(r => r.action), ["A", "B"])
  assert_eq(rows.map(r => r.source.unwrap().start_line), [5, 8])
  assert_eq(rows.map(r => r.source.unwrap().end_line), [7, 8])
}

///|
test "explicit block keeps goto source" {
  let src =
    #|---- MODULE Jump ----
    #|(* --algorithm Jump {
    #|{
    #| A: {
    #|   goto Done;
    #| }
    #|}
    #|} *)
    #|====
  let loc = mapped_rows(src)[0].source.unwrap()
  assert_eq((loc.start_line, loc.end_line), (4, 5))
}

///|
test "explicit blocks keep call and return sources" {
  let src =
    #|---- MODULE Caller ----
    #|EXTENDS Sequences
    #|(* --algorithm Caller {
    #| procedure Write() {
    #|   R: {
    #|     return;
    #|   }
    #| }
    #| {
    #|   A: {
    #|     call Write();
    #|   }
    #| }
    #|} *)
    #|====
  let rows = mapped_rows(src)
  assert_eq(rows.map(r => r.action), ["R", "A"])
  assert_eq(rows.map(r => r.source.unwrap().end_line), [6, 11])
}

///|
test "empty macro does not capture the successor label" {
  let src =
    #|---- MODULE Noop ----
    #|(* --algorithm Noop {
    #|variable x = 0;
    #|macro noop() {}
    #|{
    #| A: x := 1;
    #| noop();
    #| B: x := 2;
    #|}
    #|} *)
    #|====
  let rows = mapped_rows(src)
  assert_eq(rows.map(r => r.action), ["A", "B"])
  assert_eq(rows.map(r => r.source.unwrap().start_line), [6, 8])
  assert_eq(rows.map(r => r.source.unwrap().end_line), [6, 8])
}

///|
test "label on empty block keeps the successor assignment" {
  let src =
    #|---- MODULE Empty ----
    #|(* --algorithm Empty {
    #|variable x = 0;
    #|{
    #| A: {}
    #| x := 1;
    #|}
    #|} *)
    #|====
  let rows = mapped_rows(src)
  assert_eq(rows.map(r => r.action), ["A"])
  let loc = rows[0].source.unwrap()
  assert_eq((loc.start_line, loc.end_line), (5, 6))
}

///|
test "automatic splits in a macro keep the invocation lines" {
  let src =
    #|---- MODULE MacroSplit ----
    #|(* --algorithm MacroSplit {
    #|variable x = 0;
    #|macro twice(v) {
    #| x := 1;
    #| x := v;
    #|}
    #|{
    #| twice(
    #|   2);
    #|}
    #|} *)
    #|====
  let rows = mapped_rows(src)
  assert_eq(rows.map(r => r.action), ["Lbl_1", "Lbl_2"])
  assert_eq(rows.map(r => r.source.unwrap().start_line), [9, 9])
  assert_eq(rows.map(r => r.source.unwrap().end_line), [10, 10])
}

///|
test "empty nested block requires an executable body" {
  pcal_reject("{}", "empty process or procedure body")
}

///|
test "empty macro expansion requires an executable procedure body" {
  let src =
    #|---- MODULE Empty ----
    #|(* --algorithm Empty {
    #|macro noop() {}
    #|procedure Write() { noop(); }
    #|{ A: call Write(); }
    #|} *)
    #|====
  let message = try @moon-tla.translate_pluscal(src) catch {
    err => @moon-tla.error_message(err)
  } noraise {
    _ => "translation succeeded"
  }
  assert_true(message.contains("empty process or procedure body"))
}

///|
test "empty labeled block cannot turn the exit into an action" {
  pcal_reject("A: {}", "label on empty block has no following statement")
}

///|
test "automatic label order follows statements around a macro call" {
  let src =
    #|---- MODULE Order ----
    #|(* --algorithm Order {
    #|variable x = 0;
    #|macro update() { x := 2; }
    #|{
    #| x := 1;
    #| update();
    #| x := 3;
    #|}
    #|} *)
    #|====
  let rows = mapped_rows(src)
  assert_eq(rows.map(r => r.action), ["Lbl_1", "Lbl_2", "Lbl_3"])
  assert_eq(rows.map(r => r.source.unwrap().start_line), [6, 7, 8])
}
