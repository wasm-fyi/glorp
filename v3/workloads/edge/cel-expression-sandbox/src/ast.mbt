// WasmGC AST nodes for CEL expressions, comprehensions, and static types

priv enum BinOp {
  OpOr
  OpAnd
  OpEq
  OpNe
  OpLt
  OpLe
  OpGt
  OpGe
  OpIn
  OpAdd
  OpSub
  OpMul
  OpDiv
  OpMod
}

priv enum UnaryOp {
  OpNot
  OpNeg
}

priv enum CompKind {
  CompAll
  CompExists
  CompExistsOne
  CompFilter
  CompMap
}

priv enum CelExpr {
  ELitNull
  ELitBool(Bool)
  ELitInt(Int64)
  ELitUint(UInt64)
  ELitDouble(Double)
  ELitString(String)
  ELitBytes(Array[Byte])
  EIdent(String)
  EUnary(UnaryOp, CelExpr)
  EBinary(BinOp, CelExpr, CelExpr)
  ETernary(CelExpr, CelExpr, CelExpr)
  ESelect(CelExpr, String, Bool) // target, field, test_only (for has())
  EIndex(CelExpr, CelExpr)
  ECall(String, Array[CelExpr])
  EMethodCall(CelExpr, String, Array[CelExpr])
  EList(Array[CelExpr])
  EMap(Array[(CelExpr, CelExpr)])
  EMessage(String, Array[(String, CelExpr)])
  EComprehension(CompKind, CelExpr, String, CelExpr, CelExpr?) // kind, range, var_name, pred_or_transform, optional_transform
}

// Static CEL type system
priv enum CelType {
  TDyn
  TNull
  TBool
  TInt
  TUint
  TDouble
  TString
  TBytes
  TTimestamp
  TDuration
  TList(CelType)
  TMap(CelType, CelType)
  TMessage(String)
}

fn CelType::tag_id(self : CelType) -> UInt64 {
  match self {
    TDyn => 1UL
    TNull => 2UL
    TBool => 3UL
    TInt => 4UL
    TUint => 5UL
    TDouble => 6UL
    TString => 7UL
    TBytes => 8UL
    TTimestamp => 9UL
    TDuration => 10UL
    TList(inner) => 11UL * 31UL + inner.tag_id()
    TMap(k, v) => (12UL * 31UL + k.tag_id()) * 31UL + v.tag_id()
    TMessage(name) => {
      let mut h = 13UL
      for i = 0; i < name.length(); i = i + 1 {
        h = h * 31UL + name.code_unit_at(i).to_uint64()
      }
      h
    }
  }
}

fn CelType::is_assignable(self : CelType, target : CelType) -> Bool {
  match (self, target) {
    (TDyn, _) => true
    (_, TDyn) => true
    (TNull, TNull) => true
    (TNull, TMessage(_)) => true
    (TBool, TBool) => true
    (TInt, TInt) => true
    (TUint, TUint) => true
    (TDouble, TDouble) => true
    (TString, TString) => true
    (TBytes, TBytes) => true
    (TTimestamp, TTimestamp) => true
    (TDuration, TDuration) => true
    (TList(a), TList(b)) => a.is_assignable(b)
    (TMap(ak, av), TMap(bk, bv)) => ak.is_assignable(bk) && av.is_assignable(bv)
    (TMessage(a), TMessage(b)) => a == b
    _ => false
  }
}

priv struct CompiledRule {
  id : String
  domain : String // "envoy" or "k8s"
  ast : CelExpr
  inferred_type : CelType
  ast_nodes : Int
  // Closure-compiled evaluator entry using WasmGC typed-function-references
  eval_fn : (CelEnv) -> CelVal raise CelRuntimeError
}
