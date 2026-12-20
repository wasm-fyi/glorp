// ============================================================================
// XBRL US-GAAP Domain Types & Structured Validation Exceptions
// ============================================================================

#derive(Eq)
priv enum PeriodKind {
  Instant(String)
  Duration(String, String)
}

#derive(Eq)
priv enum BalanceSide {
  Debit
  Credit
}

#derive(Eq)
priv enum UnitKind {
  USD
  Shares
  UsdPerShare
}

priv struct DimensionMember {
  axis : String
  member : String
}

priv struct XbrlContext {
  id : String
  cik : String
  period : PeriodKind
  dims : Array[DimensionMember]
}

priv struct XbrlFact {
  concept : String
  context_ref : String
  unit : UnitKind
  value : Double
}

priv struct XbrlInstance {
  cik : String
  contexts : @hashmap.HashMap[String, XbrlContext]
  facts : Array[XbrlFact]
}

priv struct CalcArc {
  parent : String
  child : String
  weight : Double
}

priv struct TaxonomyConcept {
  name : String
  is_instant : Bool
  balance : BalanceSide
  expected_unit : UnitKind
}

priv suberror XbrlError {
  InvalidJson(String)
  MissingContext(String)
  PeriodTypeMismatch(String, String)
  UnitMismatch(String, String)
  CyclicLinkbase(String)
  RollupDiscrepancy(String, Int64, Int64)
}
