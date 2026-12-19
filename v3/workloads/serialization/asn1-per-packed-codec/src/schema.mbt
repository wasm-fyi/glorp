///|
pub enum SizeConstraint {
  Unconstrained
  Fixed(Int)
  Range(Int, Int, Bool) // lb, ub, extensible
}

///|
pub enum IntConstraint {
  Constrained(Int64, Int64, Bool) // lb, ub, extensible
  SemiConstrained(Int64, Bool) // lb, extensible
  Unconstrained
}

///|
pub struct SeqField {
  name : String
  schema : SchemaNode
  optional : Bool
  is_ext : Bool
}

///|
pub struct ChoiceAlt {
  tag_name : String
  schema : SchemaNode
  is_ext : Bool
}

///|
pub enum SchemaNode {
  SBool
  SNull
  SInt(IntConstraint)
  SEnum(Int, Int, Bool) // root_count, ext_count, extensible
  SIA5String(SizeConstraint)
  SNumericString(SizeConstraint)
  SBitString(SizeConstraint)
  SOctetString(SizeConstraint)
  SSequence(Array[SeqField], Bool) // fields, extensible
  SSequenceOf(SchemaNode, SizeConstraint)
  SChoice(Array[ChoiceAlt], Bool) // alts, extensible
}

///|
pub enum AsnValue {
  VBool(Bool)
  VNull
  VInt(Int64)
  VEnum(Int)
  VStr(String)
  VBits(Bytes, Int) // bytes, bit_len
  VOctets(Bytes)
  VSeq(Array[AsnValue?])
  VSeqOf(Array[AsnValue])
  VChoice(Int, AsnValue) // alt_index, value
}

///|
pub fn asn_eq(a : AsnValue, b : AsnValue) -> Bool {
  match (a, b) {
    (VBool(x), VBool(y)) => x == y
    (VNull, VNull) => true
    (VInt(x), VInt(y)) => x == y
    (VEnum(x), VEnum(y)) => x == y
    (VStr(x), VStr(y)) => x == y
    (VBits(bx, lx), VBits(by, ly)) => {
      if lx != ly {
        return false
      }
      let full = lx / 8
      for i = 0; i < full; i = i + 1 {
        if bx[i] != by[i] {
          return false
        }
      }
      let rem = lx % 8
      if rem > 0 {
        let mask = 0xFF << (8 - rem)
        if (bx[full].to_int() & mask) != (by[full].to_int() & mask) {
          return false
        }
      }
      true
    }
    (VOctets(x), VOctets(y)) => x == y
    (VSeq(xs), VSeq(ys)) => {
      if xs.length() != ys.length() {
        return false
      }
      for i = 0; i < xs.length(); i = i + 1 {
        match (xs[i], ys[i]) {
          (None, None) => ()
          (Some(vx), Some(vy)) => if not(asn_eq(vx, vy)) { return false }
          _ => return false
        }
      }
      true
    }
    (VSeqOf(xs), VSeqOf(ys)) => {
      if xs.length() != ys.length() {
        return false
      }
      for i = 0; i < xs.length(); i = i + 1 {
        if not(asn_eq(xs[i], ys[i])) {
          return false
        }
      }
      true
    }
    (VChoice(ix, vx), VChoice(iy, vy)) => ix == iy && asn_eq(vx, vy)
    _ => false
  }
}

///|
pub fn fnv_mix_u64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h ^ v
  x = x * 1099511628211UL
  x ^ (x >> 29)
}

///|
pub fn fnv_mix_bytes(h : UInt64, b : Bytes) -> UInt64 {
  let mut x = h
  for i = 0; i < b.length(); i = i + 1 {
    x = (x ^ b[i].to_int().to_uint64()) * 1099511628211UL
  }
  x
}

///|
pub fn asn_hash(h : UInt64, v : AsnValue) -> UInt64 {
  match v {
    VBool(b) => fnv_mix_u64(h, if b { 0x101UL } else { 0x100UL })
    VNull => fnv_mix_u64(h, 0x200UL)
    VInt(i) => fnv_mix_u64(fnv_mix_u64(h, 0x300UL), i.reinterpret_as_uint64())
    VEnum(e) => fnv_mix_u64(fnv_mix_u64(h, 0x400UL), e.to_uint64())
    VStr(s) => {
      let mut x = fnv_mix_u64(h, 0x500UL)
      for i = 0; i < s.length(); i = i + 1 {
        x = fnv_mix_u64(x, s[i].to_int().to_uint64())
      }
      x
    }
    VBits(b, l) => fnv_mix_bytes(fnv_mix_u64(h, 0x600UL ^ l.to_uint64()), b)
    VOctets(b) => fnv_mix_bytes(fnv_mix_u64(h, 0x700UL), b)
    VSeq(fs) => {
      let mut x = fnv_mix_u64(h, 0x800UL ^ fs.length().to_uint64())
      for i = 0; i < fs.length(); i = i + 1 {
        match fs[i] {
          None => x = fnv_mix_u64(x, 0x8FFUL)
          Some(fv) => x = asn_hash(fnv_mix_u64(x, i.to_uint64()), fv)
        }
      }
      x
    }
    VSeqOf(items) => {
      let mut x = fnv_mix_u64(h, 0x900UL ^ items.length().to_uint64())
      for i = 0; i < items.length(); i = i + 1 {
        x = asn_hash(x, items[i])
      }
      x
    }
    VChoice(idx, inner) =>
      asn_hash(fnv_mix_u64(fnv_mix_u64(h, 0xA00UL), idx.to_uint64()), inner)
  }
}
