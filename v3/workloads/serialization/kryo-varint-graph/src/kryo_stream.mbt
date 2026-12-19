///|
/// Kryo binary stream encoder/decoder: ZigZag varints, unsigned varints, and high-bit-terminated ASCII strings.
pub struct KryoOutput {
  buf : @buffer.Buffer
}

///|
pub fn KryoOutput::new(cap : Int) -> KryoOutput {
  { buf: @buffer.Buffer(capacity=cap) }
}

///|
pub fn KryoOutput::write_byte(self : KryoOutput, b : Int) -> Unit {
  self.buf.write_byte((b & 0xff).to_byte())
}

///|
pub fn KryoOutput::write_varuint32(self : KryoOutput, v : UInt) -> Unit {
  let mut x = v
  while x >= 0x80U {
    self.buf.write_byte(((x & 0x7fU) | 0x80U).to_byte())
    x = x >> 7
  }
  self.buf.write_byte((x & 0x7fU).to_byte())
}

///|
pub fn KryoOutput::write_varint32(self : KryoOutput, v : Int) -> Unit {
  let uv = ((v << 1) ^ (v >> 31)).reinterpret_as_uint()
  self.write_varuint32(uv)
}

///|
pub fn KryoOutput::write_varuint64(self : KryoOutput, v : UInt64) -> Unit {
  let mut x = v
  while x >= 0x80UL {
    self.buf.write_byte(((x & 0x7fUL) | 0x80UL).to_byte())
    x = x >> 7
  }
  self.buf.write_byte((x & 0x7fUL).to_byte())
}

///|
pub fn KryoOutput::write_varint64(self : KryoOutput, v : Int64) -> Unit {
  let uv = ((v << 1) ^ (v >> 63)).reinterpret_as_uint64()
  self.write_varuint64(uv)
}

///|
/// Kryo ASCII string format: 0x00 = null, 0x01 = empty, else ASCII bytes with bit 7 set on final byte.
pub fn KryoOutput::write_string(self : KryoOutput, s : String?) -> Unit {
  match s {
    None => self.write_byte(0x80)
    Some(str) => {
      if str.length() == 0 {
        self.write_byte(0x81)
        return
      }
      let n = str.length()
      for i = 0; i < n; i = i + 1 {
        let ch = str[i].to_int() & 0x7f
        if i + 1 == n {
          self.write_byte(ch | 0x80)
        } else {
          self.write_byte(ch)
        }
      }
    }
  }
}

///|
pub fn KryoOutput::to_bytes(self : KryoOutput) -> Bytes {
  self.buf.to_bytes()
}

///|
pub struct KryoInput {
  data : Bytes
  mut pos : Int
}

///|
pub fn KryoInput::new(data : Bytes) -> KryoInput {
  { data, pos: 0 }
}

///|
pub fn KryoInput::read_byte(self : KryoInput) -> Int {
  if self.pos >= self.data.length() {
    return -1
  }
  let b = self.data[self.pos].to_int()
  self.pos = self.pos + 1
  b
}

///|
pub fn KryoInput::read_varuint32(self : KryoInput) -> UInt {
  let mut result = 0U
  let mut shift = 0
  while self.pos < self.data.length() && shift < 35 {
    let b = self.data[self.pos].to_int().reinterpret_as_uint()
    self.pos = self.pos + 1
    result = result | ((b & 0x7fU) << shift)
    if (b & 0x80U) == 0U {
      return result
    }
    shift = shift + 7
  }
  result
}

///|
pub fn KryoInput::read_varint32(self : KryoInput) -> Int {
  let u = self.read_varuint32()
  ((u >> 1) ^ (0U - (u & 1U))).reinterpret_as_int()
}

///|
pub fn KryoInput::read_varuint64(self : KryoInput) -> UInt64 {
  let mut result = 0UL
  let mut shift = 0
  while self.pos < self.data.length() && shift < 70 {
    let b = self.data[self.pos].to_int().to_uint64()
    self.pos = self.pos + 1
    result = result | ((b & 0x7fUL) << shift)
    if (b & 0x80UL) == 0UL {
      return result
    }
    shift = shift + 7
  }
  result
}

///|
pub fn KryoInput::read_varint64(self : KryoInput) -> Int64 {
  let u = self.read_varuint64()
  ((u >> 1) ^ (0UL - (u & 1UL))).reinterpret_as_int64()
}

///|
pub fn KryoInput::read_string(self : KryoInput) -> String? {
  let first = self.read_byte()
  if first < 0 || first == 0x80 {
    return None
  }
  if first == 0x81 {
    return Some("")
  }
  let buf = @buffer.Buffer(capacity=16)
  let mut b = first
  while true {
    let ch = b & 0x7f
    buf.write_byte(ch.to_byte())
    buf.write_byte(b'\x00')
    if (b & 0x80) != 0 {
      break
    }
    b = self.read_byte()
    if b < 0 {
      break
    }
  }
  Some(buf.to_bytes().to_unchecked_string())
}
