// ============================================================================
// OpenCypher-Subset Query AST
// ============================================================================

priv enum RelDir {
  Out
  In
  Undir
}

priv struct NodePat {
  var_name : String
  label : String
}

priv struct RelPat {
  var_name : String
  rel_type : String
  dir : RelDir
  min_hops : Int
  max_hops : Int
}

priv struct PatternChain {
  start : NodePat
  steps : Array[(RelPat, NodePat)]
}

priv enum Expr {
  EProp(String, String)
  EId(String)
  ELit(PropVal)
  ECmp(String, Expr, Expr) // "=", "<>", "<", "<=", ">", ">="
  EAnd(Expr, Expr)
  EOr(Expr, Expr)
  ENot(Expr)
}

priv enum ReturnItem {
  RProp(String, String, String) // var, prop, alias
  RCountStar(String)
  RCountVar(String, String)
  RSumProp(String, String, String)
}

priv struct OrderItem {
  alias_or_var : String
  prop : String
  desc : Bool
}

priv struct CypherQuery {
  patterns : Array[PatternChain]
  where_expr : Expr?
  returns : Array[ReturnItem]
  order_by : OrderItem?
  limit : Int
}
