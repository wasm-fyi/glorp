// WasmGC Filter AST and compiled streaming bytecode/closure representations

priv enum JqBinOp {
  BAdd
  BSub
  BMul
  BDiv
  BMod
  BEq
  BNe
  BLt
  BLe
  BGt
  BGe
  BAnd
  BOr
}

priv enum ObjKey {
  StaticKey(String)
  ExprKey(JqFilter)
}

priv enum InterpNode {
  INLit(String)
  INExpr(JqFilter)
}

priv enum JqFilter {
  FIdentity
  FRecurse
  FLit(JVal)
  FVar(String)
  FField(JqFilter, String, Bool) // target, field, optional
  FIndex(JqFilter, JqFilter, Bool) // target, idx_expr, optional
  FSlice(JqFilter, JqFilter?, JqFilter?, Bool) // target, start?, end?, optional
  FIter(JqFilter, Bool) // target, optional (.[] / .[]?)
  FPipe(JqFilter, JqFilter)
  FComma(JqFilter, JqFilter)
  FAlt(JqFilter, JqFilter) // a // b
  FTryCatch(JqFilter, JqFilter?) // try a catch b (None => suppress errors)
  FArrayCons(JqFilter?) // [expr] or []
  FObjCons(Array[(ObjKey, JqFilter)]) // {k: v, ...}
  FIf(JqFilter, JqFilter, JqFilter) // if c then t else f end
  FNeg(JqFilter)
  FNot
  FBinary(JqBinOp, JqFilter, JqFilter)
  FAsBind(JqFilter, String, JqFilter) // expr as $v | body
  FDef(String, Array[String], JqFilter, JqFilter) // def name(args): body; next
  FCall(String, Array[JqFilter])
  FReduce(JqFilter, String, JqFilter, JqFilter) // reduce gen as $v (init; update)
  FForeach(JqFilter, String, JqFilter, JqFilter, JqFilter?) // foreach gen as $v (init; update; extract?)
  FInterp(Array[InterpNode])
}

// Tail-call-friendly compiled push-stream closure (WasmGC typed-function-references)
priv type StreamOp = (JVal, JqEnv, (JVal) -> Unit raise JqError) -> Unit raise JqError

priv struct FuncDef {
  name : String
  params : Array[String]
  body : JqFilter
  closure_env : JqEnv
}

priv struct JqEnv {
  vars : @hashmap.HashMap[String, JVal]
  funcs : Array[FuncDef]
  parent : JqEnv?
}

fn JqEnv::empty() -> JqEnv {
  { vars: HashMap([], capacity=4), funcs: [], parent: None }
}

fn JqEnv::bind_var(self : JqEnv, name : String, val : JVal) -> JqEnv {
  let m : @hashmap.HashMap[String, JVal] = HashMap([], capacity=2)
  m.set(name, val)
  { vars: m, funcs: [], parent: Some(self) }
}

fn JqEnv::bind_func(self : JqEnv, fdef : FuncDef) -> JqEnv {
  { vars: HashMap([], capacity=2), funcs: [fdef], parent: Some(self) }
}

fn JqEnv::lookup_var(self : JqEnv, name : String) -> JVal raise JqError {
  match self.vars.get(name) {
    Some(v) => v
    None =>
      match self.parent {
        Some(p) => p.lookup_var(name)
        None => raise UnknownFunc("$" + name)
      }
  }
}

fn JqEnv::lookup_func(self : JqEnv, name : String, arity : Int) -> FuncDef? {
  for i = self.funcs.length() - 1; i >= 0; i = i - 1 {
    let f = self.funcs[i]
    if f.name == name && f.params.length() == arity {
      return Some(f)
    }
  }
  match self.parent {
    Some(p) => p.lookup_func(name, arity)
    None => None
  }
}
