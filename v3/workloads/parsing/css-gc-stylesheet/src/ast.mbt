// WasmGC CSS3 Stylesheet, @media/@supports AtRule, Selector, Declaration, var(), and calc() AST

priv suberror CssSyntaxError {
  InvalidDecl(Int, Int, String)
  InvalidRule(Int, Int, String)
  InvalidMediaQuery(Int, Int, String)
}

priv enum CalcNode {
  CalcLit(Double, String)
  CalcAdd(CalcNode, CalcNode)
  CalcSub(CalcNode, CalcNode)
  CalcMul(CalcNode, CalcNode)
  CalcDiv(CalcNode, CalcNode)
  CalcVar(String, CalcNode?)
}

priv enum CssValue {
  Keyword(String)
  Num(Double)
  Dim(Double, String)
  Pct(Double)
  ColorHex(String)
  StrVal(String)
  VarRef(String, CssValue?)
  CalcExpr(CalcNode)
  FuncCall(String, Array[CssValue])
}

priv struct Declaration {
  prop : String
  values : Array[CssValue]
  important : Bool
}

priv enum SelectorSeg {
  SelType(String)
  SelClass(String)
  SelId(String)
  SelUniversal
  SelAttr(String, String)
  SelPseudo(String)
  SelCombinator(Int) // 32=' ', 62='>', 43='+', 126='~'
}

priv struct Selector {
  parts : Array[SelectorSeg]
  specificity : Int // packed (id*10000 + class*100 + type)
}

priv enum MediaExpr {
  MediaType(String)
  MediaFeature(String, CssValue?)
  MediaAnd(MediaExpr, MediaExpr)
  MediaOr(MediaExpr, MediaExpr)
  MediaNot(MediaExpr)
}

priv enum CssRule {
  QualifiedRule(Array[Selector], Array[Declaration])
  AtRule(String, MediaExpr?, String, Array[CssRule], Array[Declaration])
}

priv struct Stylesheet {
  rules : Array[CssRule]
  errors : Array[String]
}
