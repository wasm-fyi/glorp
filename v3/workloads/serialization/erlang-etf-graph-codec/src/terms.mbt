///|
pub suberror EtfError {
  InvalidMagic(Int)
  TruncatedTerm
  UnsupportedTag(Int)
  InvalidBitBinaryTail(Int)
  InvalidAtomCacheRef(Int)
  InvalidUtf8Atom
}

///|
pub enum ErlTerm {
  SmallInt(Int) // 0..255 (97)
  Int32(Int) // signed 32-bit (98)
  Float64(Double) // IEEE-754 big-endian (70)
  BigInt(@bigint.BigInt) // SMALL_BIG_EXT (110) / LARGE_BIG_EXT (111)
  Atom(String) // SMALL_ATOM_UTF8_EXT (119) / ATOM_UTF8_EXT (118) / ATOM_CACHE_REF (82)
  SmallTuple(Array[ErlTerm]) // 104
  LargeTuple(Array[ErlTerm]) // 105
  Nil // 106
  StringList(Bytes) // 107 (byte charlist)
  List(Array[ErlTerm], ErlTerm) // 108 (elements + tail)
  Binary(Bytes) // 109
  BitBinary(Bytes, Int) // 77 (bytes + valid bits in last byte 1..8)
  Map(Array[(ErlTerm, ErlTerm)]) // 116
  NewPid(String, UInt, UInt, UInt) // 88 (node, id, serial, creation)
  NewerReference(String, UInt, Array[UInt]) // 90 (node, creation, ids)
  Export(String, String, Int) // 113 (module, function, arity)
}

///|
pub fn fnv_u64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h ^ v
  x = x * 1099511628211UL
  x ^ (x >> 29)
}

///|
pub fn fnv_bytes(h : UInt64, b : Bytes) -> UInt64 {
  let mut x = h
  for i = 0; i < b.length(); i = i + 1 {
    x = (x ^ b[i].to_int().to_uint64()) * 1099511628211UL
  }
  x
}

///|
pub fn fnv_str(h : UInt64, s : String) -> UInt64 {
  let mut x = fnv_u64(h, s.length().to_uint64())
  for i = 0; i < s.length(); i = i + 1 {
    x = fnv_u64(x, s[i].to_int().to_uint64())
  }
  x
}

///|
pub fn term_eq(a : ErlTerm, b : ErlTerm) -> Bool {
  match (a, b) {
    (SmallInt(x), SmallInt(y)) => x == y
    (Int32(x), Int32(y)) => x == y
    (Float64(x), Float64(y)) => x.reinterpret_as_uint64() == y.reinterpret_as_uint64()
    (BigInt(x), BigInt(y)) => x == y
    (Atom(x), Atom(y)) => x == y
    (Nil, Nil) => true
    (StringList(x), StringList(y)) => x == y
    (Binary(x), Binary(y)) => x == y
    (BitBinary(bx, lx), BitBinary(by, ly)) => lx == ly && bx == by
    (SmallTuple(xs), SmallTuple(ys)) => {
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
    (LargeTuple(xs), LargeTuple(ys)) => {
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
    (List(xs, tx), List(ys, ty)) => {
      if xs.length() != ys.length() || !term_eq(tx, ty) {
        return false
      }
      for i = 0; i < xs.length(); i = i + 1 {
        if !term_eq(xs[i], ys[i]) {
          return false
        }
      }
      true
    }
    (Map(xs), Map(ys)) => {
      if xs.length() != ys.length() {
        return false
      }
      for i = 0; i < xs.length(); i = i + 1 {
        let (kx, vx) = xs[i]
        let (ky, vy) = ys[i]
        if !term_eq(kx, ky) || !term_eq(vx, vy) {
          return false
        }
      }
      true
    }
    (NewPid(nx, ix, sx, cx), NewPid(ny, iy, sy, cy)) =>
      nx == ny && ix == iy && sx == sy && cx == cy
    (NewerReference(nx, cx, ix), NewerReference(ny, cy, iy)) => {
      if nx != ny || cx != cy || ix.length() != iy.length() {
        return false
      }
      for i = 0; i < ix.length(); i = i + 1 {
        if ix[i] != iy[i] {
          return false
        }
      }
      true
    }
    (Export(mx, fx, ax), Export(my, fy, ay)) =>
      mx == my && fx == fy && ax == ay
    _ => false
  }
}

///|
pub fn term_hash(h : UInt64, t : ErlTerm) -> UInt64 {
  match t {
    SmallInt(v) => fnv_u64(fnv_u64(h, 0x01UL), v.to_uint64())
    Int32(v) => fnv_u64(fnv_u64(h, 0x02UL), v.to_uint64())
    Float64(v) => fnv_u64(fnv_u64(h, 0x03UL), v.reinterpret_as_uint64())
    BigInt(v) => {
      let mut x = fnv_u64(h, 0x04UL)
      let zero = @bigint.BigInt::from_int(0)
      let mask = @bigint.BigInt::from_int(0xFF)
      let mut cur = if v < zero {
        x = fnv_u64(x, 1UL)
        -v
      } else {
        zero - zero + v
      }
      while cur > zero {
        x = fnv_u64(x, (cur & mask).to_int().to_uint64())
        cur = cur >> 8
      }
      x
    }
    Atom(s) => fnv_str(fnv_u64(h, 0x05UL), s)
    SmallTuple(xs) => {
      let mut x = fnv_u64(h, 0x06UL ^ xs.length().to_uint64())
      for i = 0; i < xs.length(); i = i + 1 {
        x = term_hash(x, xs[i])
      }
      x
    }
    LargeTuple(xs) => {
      let mut x = fnv_u64(h, 0x07UL ^ xs.length().to_uint64())
      for i = 0; i < xs.length(); i = i + 1 {
        x = term_hash(x, xs[i])
      }
      x
    }
    Nil => fnv_u64(h, 0x08UL)
    StringList(b) => fnv_bytes(fnv_u64(h, 0x09UL), b)
    List(xs, tail) => {
      let mut x = fnv_u64(h, 0x0AUL ^ xs.length().to_uint64())
      for i = 0; i < xs.length(); i = i + 1 {
        x = term_hash(x, xs[i])
      }
      term_hash(x, tail)
    }
    Binary(b) => fnv_bytes(fnv_u64(h, 0x0BUL), b)
    BitBinary(b, bits) => fnv_bytes(fnv_u64(h, 0x0CUL ^ bits.to_uint64()), b)
    Map(pairs) => {
      let mut x = fnv_u64(h, 0x0DUL ^ pairs.length().to_uint64())
      for i = 0; i < pairs.length(); i = i + 1 {
        let (k, v) = pairs[i]
        x = term_hash(term_hash(x, k), v)
      }
      x
    }
    NewPid(n, id, ser, cre) =>
      fnv_u64(
        fnv_u64(fnv_u64(fnv_str(fnv_u64(h, 0x0EUL), n), id.to_uint64()), ser.to_uint64()),
        cre.to_uint64(),
      )
    NewerReference(n, cre, ids) => {
      let mut x = fnv_u64(fnv_str(fnv_u64(h, 0x0FUL), n), cre.to_uint64())
      for i = 0; i < ids.length(); i = i + 1 {
        x = fnv_u64(x, ids[i].to_uint64())
      }
      x
    }
    Export(m, f, a) =>
      fnv_u64(fnv_str(fnv_str(fnv_u64(h, 0x10UL), m), f), a.to_uint64())
  }
}
