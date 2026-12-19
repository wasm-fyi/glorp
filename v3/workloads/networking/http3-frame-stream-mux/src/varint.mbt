///|
/// RFC 9000 Section 16 Variable-Length Integer (62-bit) codec and deterministic hashing utilities.

pub const VARINT_MAX_1 : UInt64 = 63UL
pub const VARINT_MAX_2 : UInt64 = 16383UL
pub const VARINT_MAX_4 : UInt64 = 1073741823UL
pub const VARINT_MAX_8 : UInt64 = 4611686018427387903UL

///|
pub enum VarIntDecode {
  Decoded(UInt64, Int) // (value, bytes_consumed)
  Incomplete
  Overflow
}

///|
pub fn varint_encoded_len(v : UInt64) -> Int {
  if v <= VARINT_MAX_1 {
    1
  } else if v <= VARINT_MAX_2 {
    2
  } else if v <= VARINT_MAX_4 {
    4
  } else {
    8
  }
}

///|
pub fn write_varint(buf : @buffer.Buffer, v : UInt64) -> Unit {
  if v <= VARINT_MAX_1 {
    buf.write_byte((v & 0x3fUL).to_byte())
  } else if v <= VARINT_MAX_2 {
    buf.write_byte((((v >> 8) & 0x3fUL) | 0x40UL).to_byte())
    buf.write_byte((v & 0xffUL).to_byte())
  } else if v <= VARINT_MAX_4 {
    buf.write_byte((((v >> 24) & 0x3fUL) | 0x80UL).to_byte())
    buf.write_byte(((v >> 16) & 0xffUL).to_byte())
    buf.write_byte(((v >> 8) & 0xffUL).to_byte())
    buf.write_byte((v & 0xffUL).to_byte())
  } else {
    let clamped = v & VARINT_MAX_8
    buf.write_byte((((clamped >> 56) & 0x3fUL) | 0xc0UL).to_byte())
    buf.write_byte(((clamped >> 48) & 0xffUL).to_byte())
    buf.write_byte(((clamped >> 40) & 0xffUL).to_byte())
    buf.write_byte(((clamped >> 32) & 0xffUL).to_byte())
    buf.write_byte(((clamped >> 24) & 0xffUL).to_byte())
    buf.write_byte(((clamped >> 16) & 0xffUL).to_byte())
    buf.write_byte(((clamped >> 8) & 0xffUL).to_byte())
    buf.write_byte((clamped & 0xffUL).to_byte())
  }
}

///|
pub fn write_varint_arr(out : Array[Byte], v : UInt64) -> Unit {
  if v <= VARINT_MAX_1 {
    out.push((v & 0x3fUL).to_byte())
  } else if v <= VARINT_MAX_2 {
    out.push((((v >> 8) & 0x3fUL) | 0x40UL).to_byte())
    out.push((v & 0xffUL).to_byte())
  } else if v <= VARINT_MAX_4 {
    out.push((((v >> 24) & 0x3fUL) | 0x80UL).to_byte())
    out.push(((v >> 16) & 0xffUL).to_byte())
    out.push(((v >> 8) & 0xffUL).to_byte())
    out.push((v & 0xffUL).to_byte())
  } else {
    let clamped = v & VARINT_MAX_8
    out.push((((clamped >> 56) & 0x3fUL) | 0xc0UL).to_byte())
    out.push(((clamped >> 48) & 0xffUL).to_byte())
    out.push(((clamped >> 40) & 0xffUL).to_byte())
    out.push(((clamped >> 32) & 0xffUL).to_byte())
    out.push(((clamped >> 24) & 0xffUL).to_byte())
    out.push(((clamped >> 16) & 0xffUL).to_byte())
    out.push(((clamped >> 8) & 0xffUL).to_byte())
    out.push((clamped & 0xffUL).to_byte())
  }
}

///|
pub fn decode_varint(data : Array[Byte], offset : Int) -> VarIntDecode {
  let n = data.length()
  if offset >= n {
    return Incomplete
  }
  let first = data[offset].to_int()
  let prefix = first >> 6
  let len = 1 << prefix
  if offset + len > n {
    return Incomplete
  }
  let mut val : UInt64 = (first & 0x3f).to_uint64()
  for i = 1; i < len; i = i + 1 {
    val = (val << 8) | data[offset + i].to_int().to_uint64()
  }
  Decoded(val, len)
}

///|
pub fn is_grease_id(id : UInt64) -> Bool {
  if id < 0x21UL {
    return false
  }
  (id - 0x21UL) % 0x1fUL == 0UL
}

///|
pub fn fnv1a_init() -> UInt64 {
  14695981039346656037UL
}

///|
pub fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
pub fn fnv1a_int(h : UInt64, v : Int) -> UInt64 {
  (h ^ v.to_uint64()) * 1099511628211UL
}

///|
pub fn fnv1a_bytes(h : UInt64, data : Array[Byte]) -> UInt64 {
  let mut acc = h
  for i = 0; i < data.length(); i = i + 1 {
    acc = (acc ^ data[i].to_int().to_uint64()) * 1099511628211UL
  }
  acc
}

///|
pub fn fnv1a_string(h : UInt64, s : String) -> UInt64 {
  let mut acc = h
  for i = 0; i < s.length(); i = i + 1 {
    acc = (acc ^ s[i].to_int().to_uint64()) * 1099511628211UL
  }
  acc
}

///|
pub fn ascii_to_bytes(s : String) -> Array[Byte] {
  let out : Array[Byte] = []
  for i = 0; i < s.length(); i = i + 1 {
    out.push((s[i].to_int() & 0xff).to_byte())
  }
  out
}

///|
pub fn bytes_to_ascii(data : Array[Byte], start : Int, len : Int) -> String {
  let buf = StringBuilder::new(size_hint=len)
  for i = 0; i < len; i = i + 1 {
    let b = data[start + i].to_int() & 0x7f
    buf.write_char(Int::unsafe_to_char(b))
  }
  buf.to_string()
}

///|
pub fn slice_bytes(data : Array[Byte], start : Int, len : Int) -> Array[Byte] {
  let out : Array[Byte] = Array::make(len, b'\x00')
  for i = 0; i < len; i = i + 1 {
    out[i] = data[start + i]
  }
  out
}

///|
pub struct SplitMix64 {
  mut state : UInt64
}

///|
pub fn SplitMix64::new(seed : UInt64) -> SplitMix64 {
  { state: seed }
}

///|
pub fn SplitMix64::next(self : SplitMix64) -> UInt64 {
  self.state = self.state + 0x9e3779b97f4a7c15UL
  let mut z = self.state
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}
