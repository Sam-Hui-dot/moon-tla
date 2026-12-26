///|
fn expect_t18_rejection(
  src : String,
  cfg : String,
  reason : String,
) -> Unit raise {
  let result = Ok(@moon-tla.check_spec_sources(src, cfg)) catch { e => Err(e) }
  guard result is Err(@moon-tla.CheckError(msg)) else {
    fail("expected CheckError containing \{reason}")
  }
  assert_true(msg.contains(reason))
}

///|
test "P0-1: selected temporal quantifiers without PROPERTY" {
  for quant in ["\\AA", "\\EE"] {
    let src =
      $|---- MODULE Main ----
      $|VARIABLE x
      $|Hidden == \{quant} h : [](h = x)
      $|Spec == x = 0 \{"/\\"} [][UNCHANGED x]_x \{"/\\"} Hidden
      $|====
    expect_t18_rejection(src, "SPECIFICATION Spec", "temporal quantifier")
  }
}

///|
fn check_box(body : String) -> Unit raise {
  let src =
    $|---- MODULE Main ----
    $|VARIABLE x
    $|\{body}
    $|====
    $|---- MODULE Box ----
    $|CONSTANT V
    $|Get == V
    $|====
  let r = @moon-tla.check_spec_sources(
    src, "INIT Init\nNEXT Next\nINVARIANT Safe",
  )
  assert_eq(r.status, Ok)
  assert_eq(r.distinct_states, 1)
}

///|
test "P0-2: alias resolved at definition" {
  let body =
    #|Init == LET A == INSTANCE Box WITH V <- 1
    #|            Read == A!Get
    #|        IN LET A == INSTANCE Box WITH V <- 2 IN x = <<Read, A!Get>>
    #|Next == UNCHANGED x
    #|Safe == x = <<1, 2>>
  check_box(body)
}

///|
test "P0-2: WITH captures parameter outside quantifier" {
  let body =
    #|Read(p) == LET A == INSTANCE Box WITH V <- p IN \A p \in {2} : A!Get = 1
    #|Init == x = Read(1)
    #|Next == UNCHANGED x
    #|Safe == x
  check_box(body)
}

///|
test "P0-3: local instance shadows cached nullary constant under prime" {
  let src =
    #|---- MODULE Main ----
    #|VARIABLE x
    #|M == INSTANCE Box WITH V <- 0
    #|Changed(v) == v' /= v
    #|Init == x = 0
    #|Next == LET M == INSTANCE Box WITH V <- x IN UNCHANGED x \/ (x' = 1 /\ Changed(M!Get))
    #|Safe == x = 0
    #|====
    #|---- MODULE Box ----
    #|CONSTANT V
    #|Get == V
    #|====
  let r = @moon-tla.check_spec_sources(
    src, "INIT Init\nNEXT Next\nINVARIANT Safe",
  )
  assert_eq(r.status, InvariantViolation("Safe"))
}

///|
test "P0-4: higher order forwarding keeps primed state arguments in solver and evaluator" {
  for guard_expr in ["Forward(~, x)", "Forward(~, x) = TRUE"] {
    let src =
      $|---- MODULE Main ----
      $|VARIABLE x
      $|Apply(op(_), v) == op(v')
      $|Forward(op(_), v) == Apply(op, v)
      $|Init == x = TRUE
      $|Next == UNCHANGED x \{"\\/"} (x' = FALSE \{"/\\"} \{guard_expr})
      $|Safe == x
      $|====
    let r = @moon-tla.check_spec_sources(
      src, "INIT Init\nNEXT Next\nINVARIANT Safe",
    )
    assert_eq(r.status, InvariantViolation("Safe"))
  }
}

///|
fn with_source(mapping : String) -> String {
  let src =
    $|---- MODULE Main ----
    $|VARIABLE x
    $|Two(a,b) == a = b
    $|M == INSTANCE Box WITH \{mapping}
    $|Init == x = TRUE
    $|Next == UNCHANGED x
    $|Safe == M!Run(FALSE)
    $|====
    $|---- MODULE Box ----
    $|CONSTANT V, Op(_)
    $|Run(a) == Op(a)
    $|====
  src
}

///|
test "P0-5: reject unknown WITH target" {
  expect_t18_rejection(
    with_source("V <- 1, Op <- ~, Typo <- 1"),
    "INIT Init\nNEXT Next",
    "Typo",
  )
}

///|
test "P0-5: reject duplicate WITH target" {
  expect_t18_rejection(
    with_source("V <- 1, V <- 2, Op <- ~"),
    "INIT Init\nNEXT Next",
    "duplicate",
  )
}

///|
test "P0-5: reject unused operator arity mismatch" {
  for op in ["Two", "+", "LAMBDA a,b : a"] {
    expect_t18_rejection(
      with_source("V <- 1, Op <- \{op}"),
      "INIT Init\nNEXT Next",
      "arity",
    )
  }
}

///|
test "P0-5: bind WITH lambda as operator" {
  let r = @moon-tla.check_spec_sources(
    with_source("V <- 1, Op <- LAMBDA a : ~a"),
    "INIT Init\nNEXT Next\nINVARIANT Safe",
  )
  assert_eq(r.status, Ok)
}

///|
test "P0-6: sibling INSTANCE and EXTENDS take precedence over external module" {
  for import_decl in ["INSTANCE A", "EXTENDS A"] {
    let src =
      $|---- MODULE Main ----
      $|VARIABLE x
      $|---- MODULE A ----
      $|Value == 1
      $|====
      $|---- MODULE B ----
      $|\{import_decl}
      $|Read == Value
      $|====
      $|M == INSTANCE B
      $|Init == x = M!Read
      $|Next == UNCHANGED x
      $|Safe == x = 1
      $|====
      $|---- MODULE A ----
      $|Value == 2
      $|====
    let r = @moon-tla.check_spec_sources(
      src, "INIT Init\nNEXT Next\nINVARIANT Safe",
    )
    assert_eq(r.status, Ok)
  }
}

///|
test "P0-7: cfg overrides SPECIFICATION entry" {
  let src =
    #|---- MODULE Main ----
    #|VARIABLE x
    #|Spec == x = 0 /\ [][UNCHANGED x]_x
    #|Alternative == x = 1 /\ [][UNCHANGED x]_x
    #|Safe == x = 1
    #|====
  let r = @moon-tla.check_spec_sources(
    src, "SPECIFICATION Spec\nCONSTANT Spec <- Alternative\nINVARIANT Safe",
  )
  assert_eq(r.status, Ok)
}
