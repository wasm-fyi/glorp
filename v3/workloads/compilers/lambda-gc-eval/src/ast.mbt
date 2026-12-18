pub enum BinOp {
  Add
  Sub
  Mul
  Div
  Mod
  Eq
  Lt
  Gt
  BitXor
  BitAnd
}

pub enum Expr {
  IntLit(Int)
  BoolLit(Bool)
  Var(Int)
  Bin(BinOp, Expr, Expr)
  If(Expr, Expr, Expr)
  Let(Int, Expr, Expr)
  LetRec(Int, Int, Expr, Expr)
  Lam(Int, Expr)
  App(Expr, Expr)
  Pair(Expr, Expr)
  Fst(Expr)
  Snd(Expr)
  Nil
  Cons(Expr, Expr)
  MatchList(Expr, Expr, Int, Int, Expr)
}

pub enum Env {
  Empty
  Bind(Int, Value, Env)
}

pub enum Value {
  VInt(Int)
  VBool(Bool)
  VPair(Value, Value)
  VNil
  VCons(Value, Value)
  VClosure(Int, Expr, Env)
  VRecClosure(Int, Int, Expr, Env)
  VErr(Int)
}

pub fn app2(f : Expr, a : Expr, b : Expr) -> Expr {
  App(App(f, a), b)
}

pub fn app3(f : Expr, a : Expr, b : Expr, c : Expr) -> Expr {
  App(App(App(f, a), b), c)
}

pub fn lam2(p1 : Int, p2 : Int, body : Expr) -> Expr {
  Lam(p1, Lam(p2, body))
}

pub fn lam3(p1 : Int, p2 : Int, p3 : Int, body : Expr) -> Expr {
  Lam(p1, Lam(p2, Lam(p3, body)))
}
