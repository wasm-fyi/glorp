///|
/// Interned symbol object stored on the WasmGC heap.
pub struct SymbolObj {
  id : Int
  name : String
  hash : UInt64
}

///|
/// True WasmGC mutable `(car, cdr)` cons cell.
pub struct ConsCell {
  mut car : SExpr
  mut cdr : SExpr
}

///|
/// Garbage-collected S-expression value domain.
pub enum SExpr {
  Nil
  Cons(ConsCell)
  Symbol(SymbolObj)
  Fixnum(Int64)
  FloatNum(Double)
  Str(String)
  CharLit(Int)
  BoolLit(Bool)
  Vector(Array[SExpr])
  ByteVector(Array[Int])
}

///|
/// Symbol interning table mapping symbol strings to canonical WasmGC `SymbolObj` instances.
pub struct SymbolTable {
  map : @hashmap.HashMap[String, SymbolObj]
  mut next_id : Int
  sym_quote : SymbolObj
  sym_quasiquote : SymbolObj
  sym_unquote : SymbolObj
  sym_unquote_splicing : SymbolObj
}

///|
fn fnv1a_str(s : String) -> UInt64 {
  let mut h = 14695981039346656037UL
  let n = s.length()
  for i = 0; i < n; i = i + 1 {
    h = (h ^ s[i].to_uint64()) * 1099511628211UL
  }
  h
}

///|
pub fn SymbolTable::new() -> SymbolTable {
  let map : @hashmap.HashMap[String, SymbolObj] = @hashmap.HashMap([], capacity=64)
  let mut id = 1
  let mk = fn(name : String) -> SymbolObj {
    let sym : SymbolObj = { id, name, hash: fnv1a_str(name) }
    id += 1
    map.set(name, sym)
    sym
  }
  let sq = mk("quote")
  let sqq = mk("quasiquote")
  let suq = mk("unquote")
  let suqs = mk("unquote-splicing")
  {
    map,
    next_id: id,
    sym_quote: sq,
    sym_quasiquote: sqq,
    sym_unquote: suq,
    sym_unquote_splicing: suqs,
  }
}

///|
pub fn SymbolTable::intern(self : SymbolTable, name : String) -> SymbolObj {
  match self.map.get(name) {
    Some(sym) => sym
    None => {
      let sym : SymbolObj = {
        id: self.next_id,
        name,
        hash: fnv1a_str(name),
      }
      self.next_id += 1
      self.map.set(name, sym)
      sym
    }
  }
}

///|
pub fn cons(car : SExpr, cdr : SExpr) -> SExpr {
  Cons({ car, cdr })
}

///|
pub fn list2(a : SExpr, b : SExpr) -> SExpr {
  cons(a, cons(b, Nil))
}

///|
pub struct GraphStats {
  mut cons_count : Int
  mut proper_lists : Int
  mut improper_lists : Int
  mut max_depth : Int
  mut sym_refs : Int
  mut vec_count : Int
  mut hash : UInt64
}

///|
fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = (h ^ v) * 0x9e3779b97f4a7c15UL
  x = x ^ (x >> 30)
  x * 0xbf58476d1ce4e5b9UL
}

///|
pub fn measure_sexpr(expr : SExpr, depth : Int, st : GraphStats) -> Unit {
  if depth > st.max_depth {
    st.max_depth = depth
  }
  match expr {
    Nil => st.hash = mix64(st.hash, 0x1111UL)
    Cons(cell) => {
      let mut cur : SExpr = Cons(cell)
      let mut len = 0
      while true {
        match cur {
          Cons(c) => {
            st.cons_count += 1
            len += 1
            st.hash = mix64(st.hash, 0xC005UL + len.to_uint64())
            measure_sexpr(c.car, depth + 1, st)
            cur = c.cdr
          }
          Nil => {
            st.proper_lists += 1
            break
          }
          tail => {
            st.improper_lists += 1
            st.hash = mix64(st.hash, 0xD077UL)
            measure_sexpr(tail, depth + 1, st)
            break
          }
        }
      }
    }
    Symbol(sym) => {
      st.sym_refs += 1
      st.hash = mix64(st.hash, sym.hash ^ sym.id.to_uint64())
    }
    Fixnum(n) => st.hash = mix64(st.hash, 0xF100UL ^ n.reinterpret_as_uint64())
    FloatNum(f) => st.hash = mix64(st.hash, 0xF200UL ^ f.reinterpret_as_uint64())
    Str(s) => st.hash = mix64(st.hash, 0x5700UL ^ fnv1a_str(s))
    CharLit(c) => st.hash = mix64(st.hash, 0xC400UL ^ c.to_uint64())
    BoolLit(b) => st.hash = mix64(st.hash, if b { 0xB001UL } else { 0xB000UL })
    Vector(elems) => {
      st.vec_count += 1
      st.hash = mix64(st.hash, 0xABCDUL + elems.length().to_uint64())
      for i = 0; i < elems.length(); i = i + 1 {
        measure_sexpr(elems[i], depth + 1, st)
      }
    }
    ByteVector(bytes) => {
      st.vec_count += 1
      let mut bh = 0xBEEFUL
      for i = 0; i < bytes.length(); i = i + 1 {
        bh = mix64(bh, bytes[i].to_uint64())
      }
      st.hash = mix64(st.hash, bh)
    }
  }
}

///|
/// Reverses a proper WasmGC cons-cell list in place by mutating `cdr` pointers.
pub fn nreverse_list(xs : SExpr) -> SExpr {
  let mut prev : SExpr = Nil
  let mut cur = xs
  while true {
    match cur {
      Cons(cell) => {
        let next = cell.cdr
        cell.cdr = prev
        prev = Cons(cell)
        cur = next
      }
      _ => break
    }
  }
  prev
}

///|
/// Mutates `car` in place (`rplaca`) when rewriting quoted/assoc bindings.
pub fn set_car(cell : ConsCell, val : SExpr) -> Unit {
  cell.car = val
}
