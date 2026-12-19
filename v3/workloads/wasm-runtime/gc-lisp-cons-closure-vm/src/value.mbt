// Runtime Value Representation, WasmGC Cons Cells, Lexical Environment Chains,
// Typed Closures, and Structured Scheme Exceptions (`SchemeError`).

pub suberror SchemeError {
  SyntaxError(String)
  UnboundVar(Int)
  TypeError(String)
  ArityError(String)
  DivByZero
  UserRaise(SVal)
}

// WasmGC mutable Cons pair cell
pub struct Cons {
  id : Int
  mut car : SVal
  mut cdr : SVal
}

// Linked lexical environment binding cell (WasmGC struct chain)
pub struct EnvCell {
  sym : Int
  mut val : SVal
  next : EnvCell?
}

// Lexical environment frame with mutable head for `define` & `letrec`
pub struct EnvFrame {
  mut head : EnvCell?
  parent : EnvFrame?
}

pub struct Closure {
  id : Int
  params : Array[Int]
  rest_param : Int // -1 if fixed arity, else symbol id for dotted rest arg
  body : Array[Expr]
  env : EnvFrame
  is_macro : Bool
}

// Dynamic tagged Scheme value
pub enum SVal {
  VNil
  VVoid
  VBool(Bool)
  VFixnum(Int) // 31-bit signed fixnum semantics
  VSym(Int)
  VStr(String)
  VPair(Cons)
  VVec(Array[SVal])
  VClosure(Closure)
  VPrim(Int, (Array[SVal]) -> SVal raise SchemeError)
}

// Compiled Scheme IR expression (with explicit lexical structure & exception nodes)
pub enum Expr {
  ELit(SVal)
  EVar(Int)
  EIf(Expr, Expr, Expr)
  EBegin(Array[Expr])
  ELambda(Array[Int], Int, Array[Expr])
  EDefine(Int, Expr)
  ESet(Int, Expr)
  ELet(Array[(Int, Expr)], Array[Expr])
  ELetRec(Array[(Int, Expr)], Array[Expr])
  ECall(Expr, Array[Expr])
  EGuard(Int, Array[(Expr, Array[Expr])], Array[Expr])
  ERaise(Expr)
}

pub struct VmMetrics {
  mut cons_allocs : Int
  mut closure_allocs : Int
  mut tail_calls : Int
  mut env_lookups : Int
  mut exceptions_caught : Int
  mut macro_expansions : Int
  mut next_obj_id : Int
}

pub fn VmMetrics::new() -> VmMetrics {
  {
    cons_allocs: 0,
    closure_allocs: 0,
    tail_calls: 0,
    env_lookups: 0,
    exceptions_caught: 0,
    macro_expansions: 0,
    next_obj_id: 1,
  }
}

pub fn make_cons(car : SVal, cdr : SVal, metrics : VmMetrics) -> SVal {
  let id = metrics.next_obj_id
  metrics.next_obj_id = id + 1
  metrics.cons_allocs = metrics.cons_allocs + 1
  VPair({ id, car, cdr })
}

// Normalize to 31-bit signed fixnum range (mirroring WasmGC i31 semantics)
pub fn fixnum(n : Int) -> SVal {
  let masked = (n << 1) >> 1
  VFixnum(masked)
}

pub fn EnvFrame::new(parent : EnvFrame?) -> EnvFrame {
  { head: None, parent }
}

pub fn EnvFrame::bind(self : EnvFrame, sym : Int, val : SVal) -> Unit {
  let mut cur = self.head
  while true {
    match cur {
      None => break
      Some(cell) =>
        if cell.sym == sym {
          cell.val = val
          return
        } else {
          cur = cell.next
        }
    }
  }
  self.head = Some({ sym, val, next: self.head })
}

pub fn EnvFrame::lookup(
  self : EnvFrame,
  sym : Int,
  metrics : VmMetrics,
) -> SVal raise SchemeError {
  metrics.env_lookups = metrics.env_lookups + 1
  let mut frame : EnvFrame? = Some(self)
  while true {
    match frame {
      None => raise UnboundVar(sym)
      Some(f) => {
        let mut cell = f.head
        while true {
          match cell {
            None => break
            Some(c) =>
              if c.sym == sym {
                return c.val
              } else {
                cell = c.next
              }
          }
        }
        frame = f.parent
      }
    }
  }
  raise UnboundVar(sym)
}

pub fn EnvFrame::set_var(
  self : EnvFrame,
  sym : Int,
  val : SVal,
) -> Unit raise SchemeError {
  let mut frame : EnvFrame? = Some(self)
  while true {
    match frame {
      None => raise UnboundVar(sym)
      Some(f) => {
        let mut cell = f.head
        while true {
          match cell {
            None => break
            Some(c) =>
              if c.sym == sym {
                c.val = val
                return
              } else {
                cell = c.next
              }
          }
        }
        frame = f.parent
      }
    }
  }
  raise UnboundVar(sym)
}

pub fn is_truthy(v : SVal) -> Bool {
  match v {
    VBool(false) => false
    _ => true
  }
}

pub fn sval_eq(a : SVal, b : SVal) -> Bool {
  match (a, b) {
    (VNil, VNil) => true
    (VVoid, VVoid) => true
    (VBool(x), VBool(y)) => x == y
    (VFixnum(x), VFixnum(y)) => x == y
    (VSym(x), VSym(y)) => x == y
    (VPair(x), VPair(y)) => x.id == y.id
    (VClosure(x), VClosure(y)) => x.id == y.id
    (VPrim(x, _), VPrim(y, _)) => x == y
    _ => false
  }
}

pub fn sval_equal(a : SVal, b : SVal, depth : Int) -> Bool {
  if depth > 64 {
    return false
  }
  match (a, b) {
    (VNil, VNil) => true
    (VVoid, VVoid) => true
    (VBool(x), VBool(y)) => x == y
    (VFixnum(x), VFixnum(y)) => x == y
    (VSym(x), VSym(y)) => x == y
    (VStr(x), VStr(y)) => x == y
    (VPair(x), VPair(y)) =>
      x.id == y.id ||
      (sval_equal(x.car, y.car, depth + 1) && sval_equal(x.cdr, y.cdr, depth + 1))
    (VVec(x), VVec(y)) => {
      if x.length() != y.length() {
        return false
      }
      for i = 0; i < x.length(); i = i + 1 {
        if !sval_equal(x[i], y[i], depth + 1) {
          return false
        }
      }
      true
    }
    (VClosure(x), VClosure(y)) => x.id == y.id
    (VPrim(x, _), VPrim(y, _)) => x == y
    _ => false
  }
}

pub fn list_from_array(arr : Array[SVal], metrics : VmMetrics) -> SVal {
  let mut acc : SVal = VNil
  let mut i = arr.length() - 1
  while i >= 0 {
    acc = make_cons(arr[i], acc, metrics)
    i = i - 1
  }
  acc
}

pub fn list_to_array(v : SVal) -> Array[SVal] raise SchemeError {
  let out : Array[SVal] = []
  let mut cur = v
  while true {
    match cur {
      VNil => break
      VPair(c) => {
        out.push(c.car)
        cur = c.cdr
      }
      _ => raise TypeError("expected proper list")
    }
  }
  out
}

pub fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 31)
}

pub fn hash_sval(v : SVal, depth : Int) -> UInt64 {
  if depth > 48 {
    return 0x9e3779b97f4a7c15UL
  }
  match v {
    VNil => 0x1001UL
    VVoid => 0x1002UL
    VBool(b) => if b { 0x1003UL } else { 0x1004UL }
    VFixnum(n) => mix64(0x2001UL, n.to_uint64())
    VSym(id) => mix64(0x3001UL, id.to_uint64())
    VStr(s) => {
      let mut h : UInt64 = 0x4001UL
      for ch in s {
        h = mix64(h, ch.to_int().to_uint64())
      }
      h
    }
    VPair(c) => {
      let hc = hash_sval(c.car, depth + 1)
      let hd = hash_sval(c.cdr, depth + 1)
      mix64(mix64(0x5001UL, hc), hd)
    }
    VVec(arr) => {
      let mut h = mix64(0x6001UL, arr.length().to_uint64())
      for i = 0; i < arr.length(); i = i + 1 {
        h = mix64(h, hash_sval(arr[i], depth + 1))
      }
      h
    }
    VClosure(cl) => mix64(0x7001UL, cl.params.length().to_uint64())
    VPrim(pid, _) => mix64(0x8001UL, pid.to_uint64())
  }
}
