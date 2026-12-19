///|
pub enum Expr {
  LitInt(Int)
  LitBool(Bool)
  Var(String)
  HasFact(Int)
  Visits(String)
  Add(Expr, Expr)
  Sub(Expr, Expr)
  Eq(Expr, Expr)
  Ne(Expr, Expr)
  Gt(Expr, Expr)
  Ge(Expr, Expr)
  Lt(Expr, Expr)
  Le(Expr, Expr)
  And(Expr, Expr)
  Or(Expr, Expr)
  Not(Expr)
}

///|
pub enum Effect {
  SetVar(String, Expr)
  AddVar(String, Int)
  SetFact(Int)
  ClearFact(Int)
}

///|
pub fn eval_int(e : Expr, ws : WorldState) -> Int {
  match e {
    LitInt(v) => v
    LitBool(b) => if b { 1 } else { 0 }
    Var(k) => ws.get_var(k)
    HasFact(fid) => if ws.has_fact(fid) { 1 } else { 0 }
    Visits(knot) => ws.get_visits(knot)
    Add(a, b) => eval_int(a, ws) + eval_int(b, ws)
    Sub(a, b) => eval_int(a, ws) - eval_int(b, ws)
    _ => if eval_bool(e, ws) { 1 } else { 0 }
  }
}

///|
pub fn eval_bool(e : Expr, ws : WorldState) -> Bool {
  match e {
    LitBool(b) => b
    LitInt(v) => v != 0
    Var(k) => ws.get_var(k) != 0
    HasFact(fid) => ws.has_fact(fid)
    Visits(knot) => ws.get_visits(knot) > 0
    Eq(a, b) => eval_int(a, ws) == eval_int(b, ws)
    Ne(a, b) => eval_int(a, ws) != eval_int(b, ws)
    Gt(a, b) => eval_int(a, ws) > eval_int(b, ws)
    Ge(a, b) => eval_int(a, ws) >= eval_int(b, ws)
    Lt(a, b) => eval_int(a, ws) < eval_int(b, ws)
    Le(a, b) => eval_int(a, ws) <= eval_int(b, ws)
    And(a, b) => eval_bool(a, ws) && eval_bool(b, ws)
    Or(a, b) => eval_bool(a, ws) || eval_bool(b, ws)
    Not(x) => !eval_bool(x, ws)
    Add(_, _) | Sub(_, _) => eval_int(e, ws) != 0
  }
}

///|
pub fn apply_effect(eff : Effect, ws : WorldState) -> Unit {
  match eff {
    SetVar(k, expr) => ws.set_var(k, eval_int(expr, ws))
    AddVar(k, delta) => ws.set_var(k, ws.get_var(k) + delta)
    SetFact(fid) => ws.set_fact(fid)
    ClearFact(fid) => ws.clear_fact(fid)
  }
}
