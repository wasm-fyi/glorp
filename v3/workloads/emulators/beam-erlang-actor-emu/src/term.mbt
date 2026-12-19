/// BEAM Term representation natively allocated on WasmGC heap + structural pattern matching

pub enum Reg {
  X(Int)
  Y(Int)
}

pub enum BeamTerm {
  TAtom(String)
  TSmallInt(Int)
  TBigInt(Int64)
  TTuple(Array[BeamTerm])
  TNil
  TCons(BeamTerm, BeamTerm)
  TMap(Array[(BeamTerm, BeamTerm)])
  TPid(Int)
  TRef(Int64)
}

pub enum Pattern {
  PWildcard
  PBind(Reg)
  PLit(BeamTerm)
  PTuple(Array[Pattern])
  PNil
  PCons(Pattern, Pattern)
  PMapHas(Array[(BeamTerm, Pattern)])
  PIsInt(Reg)
}

pub fn make_int_term(v : Int64) -> BeamTerm {
  if v >= -134217728L && v <= 134217727L {
    TSmallInt(v.to_int())
  } else {
    TBigInt(v)
  }
}

pub fn term_to_i64(t : BeamTerm) -> Int64? {
  match t {
    TSmallInt(n) => Some(n.to_int64())
    TBigInt(n) => Some(n)
    _ => None
  }
}

pub fn str_hash64(s : String) -> Int64 {
  let mut h : Int64 = -3750763034362895579L // FNV offset basis 0xcbf29ce484222325
  for i = 0; i < s.length(); i = i + 1 {
    h = (h ^ s[i].to_int().to_int64()) * 1099511628211L
  }
  h
}

pub fn mix_hash64(h : Int64, v : Int64) -> Int64 {
  let x = (h ^ v) * 0x100000001B3L
  x ^ ((x.reinterpret_as_uint64() >> 29).reinterpret_as_int64())
}

pub fn term_eq(a : BeamTerm, b : BeamTerm) -> Bool {
  match (a, b) {
    (TAtom(x), TAtom(y)) => x == y
    (TSmallInt(x), TSmallInt(y)) => x == y
    (TBigInt(x), TBigInt(y)) => x == y
    (TSmallInt(x), TBigInt(y)) => x.to_int64() == y
    (TBigInt(x), TSmallInt(y)) => x == y.to_int64()
    (TPid(x), TPid(y)) => x == y
    (TRef(x), TRef(y)) => x == y
    (TNil, TNil) => true
    (TCons(ah, at), TCons(bh, bt)) => term_eq(ah, bh) && term_eq(at, bt)
    (TTuple(xs), TTuple(ys)) => {
      if xs.length() != ys.length() {
        return false
      }
      for i = 0; i < xs.length(); i = i + 1 {
        if !term_eq(xs[i], ys[i]) {
          return false
        }
      }
      true
    }
    (TMap(xs), TMap(ys)) => {
      if xs.length() != ys.length() {
        return false
      }
      for i = 0; i < xs.length(); i = i + 1 {
        let (k, v) = xs[i]
        match map_lookup(ys, k) {
          Some(v2) => if !term_eq(v, v2) { return false }
          None => return false
        }
      }
      true
    }
    _ => false
  }
}

pub fn term_hash(t : BeamTerm) -> Int64 {
  match t {
    TAtom(s) => mix_hash64(101L, str_hash64(s))
    TSmallInt(n) => mix_hash64(202L, n.to_int64())
    TBigInt(n) => mix_hash64(303L, n)
    TPid(p) => mix_hash64(404L, p.to_int64())
    TRef(r) => mix_hash64(505L, r)
    TNil => 606L
    TCons(h, tl) => mix_hash64(mix_hash64(707L, term_hash(h)), term_hash(tl))
    TTuple(xs) => {
      let mut h = mix_hash64(808L, xs.length().to_int64())
      for i = 0; i < xs.length(); i = i + 1 {
        h = mix_hash64(h, term_hash(xs[i]))
      }
      h
    }
    TMap(pairs) => {
      let mut acc = 909L
      for i = 0; i < pairs.length(); i = i + 1 {
        let (k, v) = pairs[i]
        // Order-independent xor mixing for map pairs
        acc = acc ^ mix_hash64(term_hash(k), term_hash(v))
      }
      mix_hash64(acc, pairs.length().to_int64())
    }
  }
}

pub fn map_lookup(pairs : Array[(BeamTerm, BeamTerm)], key : BeamTerm) -> BeamTerm? {
  for i = 0; i < pairs.length(); i = i + 1 {
    let (k, v) = pairs[i]
    if term_eq(k, key) {
      return Some(v)
    }
  }
  None
}

pub fn map_put_entry(
  pairs : Array[(BeamTerm, BeamTerm)],
  key : BeamTerm,
  val : BeamTerm,
) -> BeamTerm {
  let out : Array[(BeamTerm, BeamTerm)] = []
  let mut replaced = false
  for i = 0; i < pairs.length(); i = i + 1 {
    let (k, v) = pairs[i]
    if term_eq(k, key) {
      out.push((key, val))
      replaced = true
    } else {
      out.push((k, v))
    }
  }
  if !replaced {
    out.push((key, val))
  }
  TMap(out)
}

pub fn list_from_array(arr : Array[BeamTerm]) -> BeamTerm {
  let mut acc = TNil
  let mut i = arr.length() - 1
  while i >= 0 {
    acc = TCons(arr[i], acc)
    i = i - 1
  }
  acc
}

pub fn match_pattern(
  pat : Pattern,
  term : BeamTerm,
  binds : Array[(Reg, BeamTerm)],
) -> Bool {
  match pat {
    PWildcard => true
    PBind(r) => {
      binds.push((r, term))
      true
    }
    PLit(lit) => term_eq(lit, term)
    PNil =>
      match term {
        TNil => true
        _ => false
      }
    PCons(hp, tp) =>
      match term {
        TCons(h, t) =>
          match_pattern(hp, h, binds) && match_pattern(tp, t, binds)
        _ => false
      }
    PTuple(ps) =>
      match term {
        TTuple(ts) => {
          if ps.length() != ts.length() {
            return false
          }
          for i = 0; i < ps.length(); i = i + 1 {
            if !match_pattern(ps[i], ts[i], binds) {
              return false
            }
          }
          true
        }
        _ => false
      }
    PMapHas(req_pairs) =>
      match term {
        TMap(pairs) => {
          for i = 0; i < req_pairs.length(); i = i + 1 {
            let (k, vp) = req_pairs[i]
            match map_lookup(pairs, k) {
              Some(v) => if !match_pattern(vp, v, binds) { return false }
              None => return false
            }
          }
          true
        }
        _ => false
      }
    PIsInt(r) =>
      match term {
        TSmallInt(_) | TBigInt(_) => {
          binds.push((r, term))
          true
        }
        _ => false
      }
  }
}
