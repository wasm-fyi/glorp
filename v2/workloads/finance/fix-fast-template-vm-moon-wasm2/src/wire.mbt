pub suberror FastError {
  UnexpectedEof
  OverlongStopBit
  MissingRequiredField(Int)
  InvalidPresenceMap
  UnknownTemplate(Int)
  DictionaryTypeMismatch(Int)
}

pub struct WireReader {
  data : Bytes
  mut pos : Int
}

pub fn WireReader::new(data : Bytes) -> WireReader {
  { data, pos: 0 }
}

pub fn WireReader::has_more(self : WireReader) -> Bool {
  self.pos < self.data.length()
}

pub fn WireReader::read_byte(self : WireReader) -> Byte raise FastError {
  if self.pos >= self.data.length() {
    raise UnexpectedEof
  }
  let b = self.data[self.pos]
  self.pos = self.pos + 1
  b
}

/// Decodes a FAST stop-bit-encoded unsigned 64-bit integer (MSB=1 marks final byte).
pub fn WireReader::read_stop_bit_uint64(self : WireReader) -> UInt64 raise FastError {
  let mut acc = 0UL
  for i = 0; i < 10; i = i + 1 {
    let b = self.read_byte().to_uint()
    acc = (acc << 7) | (b & 0x7FU).to_uint64()
    if (b & 0x80U) != 0U {
      return acc
    }
  }
  raise OverlongStopBit
}

/// Decodes a FAST stop-bit-encoded signed 64-bit integer with sign bit (bit 6 of first byte).
pub fn WireReader::read_stop_bit_int64(self : WireReader) -> Int64 raise FastError {
  let first = self.read_byte().to_uint()
  let negative = (first & 0x40U) != 0U
  let mut acc : UInt64 = if negative { 0xFFFF_FFFF_FFFF_FFFFUL } else { 0UL }
  acc = (acc << 7) | (first & 0x7FU).to_uint64()
  if (first & 0x80U) != 0U {
    return acc.reinterpret_as_int64()
  }
  for i = 1; i < 10; i = i + 1 {
    let b = self.read_byte().to_uint()
    acc = (acc << 7) | (b & 0x7FU).to_uint64()
    if (b & 0x80U) != 0U {
      return acc.reinterpret_as_int64()
    }
  }
  raise OverlongStopBit
}

/// Decodes FAST nullable UInt64 (0 => None, v => Some(v - 1)).
pub fn WireReader::read_nullable_uint64(self : WireReader) -> UInt64? raise FastError {
  let raw = self.read_stop_bit_uint64()
  if raw == 0UL {
    None
  } else {
    Some(raw - 1UL)
  }
}

/// Decodes FAST nullable Int64 (0 => None, >0 => Some(v - 1), <0 => Some(v)).
pub fn WireReader::read_nullable_int64(self : WireReader) -> Int64? raise FastError {
  let raw = self.read_stop_bit_int64()
  if raw == 0L {
    None
  } else if raw > 0L {
    Some(raw - 1L)
  } else {
    Some(raw)
  }
}

/// Reads stop-bit-delimited presence map bytes.
pub fn WireReader::read_pmap(self : WireReader) -> Bytes raise FastError {
  let buf = Buffer()
  for i = 0; i < 8; i = i + 1 {
    let b = self.read_byte()
    buf.write_byte(b)
    if (b.to_uint() & 0x80U) != 0U {
      return buf.to_bytes()
    }
  }
  raise InvalidPresenceMap
}

/// Reads stop-bit-encoded ASCII bytes (7 data bits per byte; 0x80 alone denotes empty string).
pub fn WireReader::read_ascii(self : WireReader) -> Bytes raise FastError {
  let buf = Buffer()
  for i = 0; i < 64; i = i + 1 {
    let b = self.read_byte().to_uint()
    let ch = b & 0x7FU
    if ch != 0U {
      buf.write_byte(ch.to_byte())
    }
    if (b & 0x80U) != 0U {
      return buf.to_bytes()
    }
  }
  raise OverlongStopBit
}

/// Reads bits sequentially (7 payload bits per byte, MSB first) from a FAST pmap.
pub struct PmapCursor {
  pmap : Bytes
  mut byte_idx : Int
  mut bit_pos : Int // 6 down to 0
}

pub fn PmapCursor::new(pmap : Bytes) -> PmapCursor {
  { pmap, byte_idx: 0, bit_pos: 6 }
}

pub fn PmapCursor::next_bit(self : PmapCursor) -> Bool {
  if self.byte_idx >= self.pmap.length() {
    return false
  }
  let b = self.pmap[self.byte_idx].to_uint()
  let bit = ((b >> self.bit_pos) & 1U) != 0U
  if self.bit_pos == 0 {
    self.byte_idx = self.byte_idx + 1
    self.bit_pos = 6
  } else {
    self.bit_pos = self.bit_pos - 1
  }
  bit
}

/// FAST wire encoder helpers for constructing realistic encoded streams.
pub fn write_stop_uint64(buf : Buffer, v : UInt64) -> Unit {
  let parts : Array[UInt] = []
  let mut x = v
  parts.push((x & 0x7FUL).to_uint())
  x = x >> 7
  while x > 0UL {
    parts.push((x & 0x7FUL).to_uint())
    x = x >> 7
  }
  for i = parts.length() - 1; i >= 0; i = i - 1 {
    let byte_u = if i == 0 { parts[i] | 0x80U } else { parts[i] }
    buf.write_byte(byte_u.to_byte())
  }
}

pub fn write_stop_int64(buf : Buffer, v : Int64) -> Unit {
  let parts : Array[UInt] = []
  let mut x = v
  let neg = v < 0L
  while true {
    let low = (x & 0x7FL).to_int().reinterpret_as_uint()
    parts.push(low)
    let shifted = x >> 7
    let sign_bit = (low & 0x40U) != 0U
    if (not_cond(neg) && shifted == 0L && not_cond(sign_bit)) ||
      (neg && shifted == -1L && sign_bit) {
      break
    }
    x = shifted
  }
  for i = parts.length() - 1; i >= 0; i = i - 1 {
    let byte_u = if i == 0 { parts[i] | 0x80U } else { parts[i] }
    buf.write_byte(byte_u.to_byte())
  }
}

fn not_cond(b : Bool) -> Bool {
  !b
}

pub fn write_ascii(buf : Buffer, s : Bytes) -> Unit {
  if s.length() == 0 {
    buf.write_byte(0x80U.to_byte())
    return
  }
  for i = 0; i < s.length(); i = i + 1 {
    let b = s[i].to_uint() & 0x7FU
    let out = if i + 1 == s.length() { b | 0x80U } else { b }
    buf.write_byte(out.to_byte())
  }
}
