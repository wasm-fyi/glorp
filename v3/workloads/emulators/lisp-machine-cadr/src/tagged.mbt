/// MIT CADR Tagged-Pointer & CDR-Coded Cell Model on WasmGC

pub enum CdrCode {
  CdrNormal // Explicit CDR pointer stored in next word / cdr_ref
  CdrError  // Trap if accessed as CDR (e.g., header / forwarding sentinel)
  CdrNil    // Implicit NIL CDR (saves 1 word per list tail)
  CdrNext   // Implicit CDR points to cell at index + 1 (contiguous linear list)
}

pub enum BakerColor {
  FromSpace
  Gray
  ToSpace
}

pub suberror CadrTrap {
  TypeMismatch(String)
  UnboundSymbol(String)
  CdrErrorTrap(Int)
  StackUnderflow
}

pub struct CdrCell {
  id : Int
  mut car : LispVal
  mut cdr_code : CdrCode
  mut cdr_ref : LispVal
  mut next_id : Int // Linear neighbor id when cdr_code == CdrNext
  mut color : BakerColor
  mut forwarded_to : Int // >= 0 when evacuated to to-space
}

pub enum LispVal {
  Nil
  Truth
  Fixnum(Int)
  Symbol(String, Int) // (name, obarray_id)
  Cons(CdrCell)
  Closure(Int, Array[LispVal]) // (fn_id, captured_env)
  Evacuated(Int) // Baker forwarding stub -> cell_id
}

pub fn LispVal::type_tag(self : LispVal) -> Int {
  match self {
    Nil => 0
    Truth => 1
    Fixnum(_) => 2
    Symbol(_, _) => 3
    Cons(_) => 4
    Closure(_, _) => 5
    Evacuated(_) => 6
  }
}

pub fn LispVal::as_fixnum(self : LispVal) -> Int raise CadrTrap {
  match self {
    Fixnum(n) => n
    _ => raise TypeMismatch("expected DTP-FIX")
  }
}

pub fn LispVal::as_cons(self : LispVal) -> CdrCell raise CadrTrap {
  match self {
    Cons(c) => c
    _ => raise TypeMismatch("expected DTP-LIST")
  }
}
