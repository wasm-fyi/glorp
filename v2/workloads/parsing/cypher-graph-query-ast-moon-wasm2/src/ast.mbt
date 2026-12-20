// openCypher WasmGC AST Definitions

priv enum RelDir {
  Outgoing   // -[:R]->
  Incoming   // <-[:R]-
  Undirected // -[:R]-
}

priv struct HopRange {
  min_hops : Int?
  max_hops : Int?
}

priv struct NodePattern {
  var_name : String?
  labels : Array[String]
  props : Array[(String, CyExpr)]
}

priv struct RelPattern {
  var_name : String?
  rel_types : Array[String]
  dir : RelDir
  range : HopRange?
  props : Array[(String, CyExpr)]
}

priv struct PatternStep {
  rel : RelPattern
  node : NodePattern
}

priv struct PatternChain {
  start : NodePattern
  steps : Array[PatternStep]
}

priv enum PatternPart {
  PlainPattern(String?, PatternChain)
  ShortestPattern(String?, Bool, PatternChain) // (path_var, all_shortest, chain)
}

priv enum CyBinOp {
  OpOr
  OpXor
  OpAnd
  OpEq
  OpNeq
  OpRegex
  OpLt
  OpLte
  OpGt
  OpGte
  OpIn
  OpStartsWith
  OpEndsWith
  OpContains
  OpAdd
  OpSub
  OpMul
  OpDiv
  OpMod
  OpPow
}

priv enum CyUnOp {
  UnNot
  UnNeg
  UnIsNull
  UnIsNotNull
}

priv enum CyExpr {
  LitInt(Int64)
  LitFloat(Double)
  LitStr(String)
  LitBool(Bool)
  LitNull
  VarRef(String)
  ParamRef(String)
  PropAccess(CyExpr, String)
  Subscript(CyExpr, CyExpr)
  ListSlice(CyExpr, CyExpr?, CyExpr?)
  ListLit(Array[CyExpr])
  MapLit(Array[(String, CyExpr)])
  FuncCall(String, Bool, Array[CyExpr]) // (name, distinct, args)
  CountStar
  Unary(CyUnOp, CyExpr)
  Binary(CyBinOp, CyExpr, CyExpr)
  CaseExpr(CyExpr?, Array[(CyExpr, CyExpr)], CyExpr?)
  ListComp(String, CyExpr, CyExpr?, CyExpr?)
  PatternPred(PatternChain)
}

priv struct ReturnItem {
  expr : CyExpr
  alias_name : String?
}

priv struct OrderItem {
  expr : CyExpr
  desc : Bool
}

priv enum SetItem {
  SetProp(CyExpr, String, CyExpr)
  SetAddMap(String, CyExpr)
  SetLabel(String, Array[String])
}

priv enum MergeAction {
  OnCreate(Array[SetItem])
  OnMatch(Array[SetItem])
}

priv enum CyClause {
  MatchClause(Bool, Array[PatternPart], CyExpr?)
  UnwindClause(CyExpr, String)
  WithClause(Bool, Array[ReturnItem], Array[OrderItem], CyExpr?, CyExpr?, CyExpr?)
  ReturnClause(Bool, Array[ReturnItem], Array[OrderItem], CyExpr?, CyExpr?)
  CreateClause(Array[PatternPart])
  MergeClause(PatternPart, Array[MergeAction])
  SetClause(Array[SetItem])
  DeleteClause(Bool, Array[CyExpr])
  CallClause(String, Array[CyExpr], Array[String])
}

priv struct SingleQuery {
  clauses : Array[CyClause]
}

priv enum CyQuery {
  Single(SingleQuery)
  Union(SingleQuery, Bool, CyQuery) // (left, all, right)
}
