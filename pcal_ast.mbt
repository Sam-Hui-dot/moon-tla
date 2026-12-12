///|
priv struct PcalToken {
  text : String
  start : Int32
  end : Int32
  line : Int32
  column : Int32
  substitution : Array[PcalToken]?
}

///|
fn pcal_error(token : PcalToken, message : String) -> TlaError {
  ParseError("PlusCal \{token.line}:\{token.column}: \{message}")
}

///|
type PcalExpr = Array[PcalToken]

///|
priv struct PcalDecl {
  name : PcalToken
  domain : Bool
  value : PcalExpr
}

///|
priv struct PcalTarget {
  name : PcalToken
  fields : Array[PcalExpr]
}

///|
priv struct PcalAssignment {
  target : PcalTarget
  value : PcalExpr
}

///|
priv enum PcalStmt {
  Assign(Array[PcalAssignment])
  Skip
  Await(PcalExpr)
  Assert(PcalExpr)
  Print(PcalExpr)
  Branch(PcalExpr, Array[PcalLine], Array[PcalLine])
  Either(Array[Array[PcalLine]])
  Bind(Array[PcalDecl], Array[PcalLine])
  Loop(PcalExpr, Array[PcalLine])
  Block(Array[PcalLine])
  Expansion(Array[PcalLine])
  Jump(PcalToken)
  Call(PcalToken, Array[PcalExpr])
  Return
  MacroCall(PcalToken, Array[PcalExpr])
}

///|
priv struct PcalLine {
  end_line : Int32
  at : PcalToken
  label : PcalToken?
  fairness : String
  statement : PcalStmt
}

///|
priv struct PcalRoutine {
  name : PcalToken
  params : Array[PcalDecl]
  locals : Array[PcalDecl]
  body : Array[PcalLine]
}

///|
priv struct PcalProcess {
  name : PcalToken
  domain : Bool
  ids : PcalExpr
  fairness : String
  locals : Array[PcalDecl]
  body : Array[PcalLine]
}

///|
priv struct PcalAlgorithm {
  name : PcalToken
  fair : Bool
  globals : Array[PcalDecl]
  definitions : Array[String]
  macros : Array[PcalRoutine]
  procedures : Array[PcalRoutine]
  processes : Array[PcalProcess]
  body : Array[PcalLine]
}

///|
priv struct PcalSource {
  chars : Array[Char]
  tokens : Array[PcalToken]
  comment_end : Int32
  regions : Array[(Int32, Int32)]
  names : Map[String, Bool]
}
