///|
pub suberror SparqlError {
  SparqlLexError(String, Int, Int)
  SparqlParseError(String, Int, Int)
}

///|
pub enum Term {
  TVar(String)
  TIri(String)
  TPrefixed(String, String) // prefix, local
  TBlank(String)
  TLiteral(String, String?, String?) // lex, lang, datatype_iri
  TIntLit(Int64)
  TFloatLit(String)
  TBoolLit(Bool)
  TRdfTypeA
  TBlankPropList(Array[(PropertyPath, Term)])
  TCollection(Array[Term])
}

///|
pub enum PropertyPath {
  PPLink(Term)
  PPInverse(PropertyPath)
  PPSeq(PropertyPath, PropertyPath)
  PPAlt(PropertyPath, PropertyPath)
  PPZeroOrMore(PropertyPath)
  PPOneOrMore(PropertyPath)
  PPZeroOrOne(PropertyPath)
  PPNegatedSet(Array[Term])
}

///|
pub struct TriplePattern {
  subject : Term
  predicate : PropertyPath
  object : Term
}

///|
pub enum FilterExpr {
  FEVar(String)
  FETerm(Term)
  FEBinOp(String, FilterExpr, FilterExpr)
  FEUnOp(String, FilterExpr)
  FECall(String, Array[FilterExpr])
  FEExists(GraphGroup)
  FENotExists(GraphGroup)
  FEIn(Bool, FilterExpr, Array[FilterExpr]) // negated, lhs, list
}

///|
pub enum GraphGroup {
  GGBgp(Array[TriplePattern])
  GGJoin(Array[GraphGroup])
  GGOptional(GraphGroup)
  GGUnion(Array[GraphGroup])
  GGGraph(Term, GraphGroup)
  GGMinus(GraphGroup)
  GGFilter(FilterExpr)
  GGBind(FilterExpr, String)
  GGValues(Array[String], Array[Array[Term?]])
  GGSubSelect(SelectClause, GraphGroup, SolutionModifiers)
}

///|
pub enum SelectProjection {
  ProjStar
  ProjItems(Array[(String, FilterExpr?)])
}

///|
pub struct SelectClause {
  distinct : Bool
  reduced : Bool
  proj : SelectProjection
}

///|
pub struct OrderCond {
  desc : Bool
  expr : FilterExpr
}

///|
pub struct SolutionModifiers {
  group_by : Array[FilterExpr]
  having : Array[FilterExpr]
  order_by : Array[OrderCond]
  limit : Int64?
  offset : Int64?
}

///|
pub enum QueryKind {
  QSelect(SelectClause, GraphGroup, SolutionModifiers)
  QConstruct(Array[TriplePattern], GraphGroup, SolutionModifiers)
  QAsk(GraphGroup)
}

///|
pub struct SparqlQuery {
  base_uri : String?
  prefixes : @hashmap.HashMap[String, String]
  kind : QueryKind
}
