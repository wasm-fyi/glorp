///|
/// ASN.1 BER TLV encoder and decoder for SNMPv3 PDUs and VarBinds.

pub suberror BerError {
  UnexpectedEof
  UnexpectedTag(Byte, Byte)
  InvalidLength
  IndefiniteLengthUnsupported
  OidOverflow
}

pub fn ber_wrap(tag : Byte, payload : Array[Byte]) -> Array[Byte] {
  let len = payload.length()
  let buf = @buffer.new(size_hint=len + 6)
  buf.write_byte(tag)
  if len < 128 {
    buf.write_byte(len.to_byte())
  } else if len <= 0xff {
    buf.write_byte(b'\x81')
    buf.write_byte(len.to_byte())
  } else if len <= 0xffff {
    buf.write_byte(b'\x82')
    buf.write_byte(((len >> 8) & 0xff).to_byte())
    buf.write_byte((len & 0xff).to_byte())
  } else {
    buf.write_byte(b'\x83')
    buf.write_byte(((len >> 16) & 0xff).to_byte())
    buf.write_byte(((len >> 8) & 0xff).to_byte())
    buf.write_byte((len & 0xff).to_byte())
  }
  for b in payload {
    buf.write_byte(b)
  }
  buf.to_bytes().to_array()
}

pub fn ber_encode_int(v : Int) -> Array[Byte] {
  let tmp : Array[Byte] = []
  let mut x = v
  while true {
    tmp.push((x & 0xff).to_byte())
    let sign_bit = (x & 0x80) != 0
    x = x >> 8
    if (x == 0 && !sign_bit) || (x == -1 && sign_bit) {
      break
    }
  }
  let out : Array[Byte] = Array::make(tmp.length(), b'\x00')
  for i = 0; i < tmp.length(); i = i + 1 {
    out[i] = tmp[tmp.length() - 1 - i]
  }
  ber_wrap(b'\x02', out)
}

pub fn ber_encode_uint32(tag : Byte, v : UInt) -> Array[Byte] {
  let val = v.to_uint64()
  let tmp : Array[Byte] = []
  let mut x = val
  while true {
    tmp.push((x & 0xffUL).to_byte())
    x = x >> 8
    if x == 0UL {
      break
    }
  }
  if (tmp[tmp.length() - 1].to_int() & 0x80) != 0 {
    tmp.push(b'\x00')
  }
  let out : Array[Byte] = Array::make(tmp.length(), b'\x00')
  for i = 0; i < tmp.length(); i = i + 1 {
    out[i] = tmp[tmp.length() - 1 - i]
  }
  ber_wrap(tag, out)
}

pub fn ber_encode_uint64(tag : Byte, v : UInt64) -> Array[Byte] {
  let tmp : Array[Byte] = []
  let mut x = v
  while true {
    tmp.push((x & 0xffUL).to_byte())
    x = x >> 8
    if x == 0UL {
      break
    }
  }
  if (tmp[tmp.length() - 1].to_int() & 0x80) != 0 {
    tmp.push(b'\x00')
  }
  let out : Array[Byte] = Array::make(tmp.length(), b'\x00')
  for i = 0; i < tmp.length(); i = i + 1 {
    out[i] = tmp[tmp.length() - 1 - i]
  }
  ber_wrap(tag, out)
}

pub fn ber_encode_oid(arcs : Array[UInt]) -> Array[Byte] {
  let buf : Array[Byte] = []
  if arcs.length() >= 2 {
    let first = (arcs[0] * 40U + arcs[1]).reinterpret_as_int()
    buf.push((first & 0xff).to_byte())
    for i = 2; i < arcs.length(); i = i + 1 {
      let mut sub = arcs[i]
      let enc : Array[Byte] = []
      enc.push((sub & 0x7fU).to_byte())
      sub = sub >> 7
      while sub > 0U {
        enc.push(((sub & 0x7fU) | 0x80U).to_byte())
        sub = sub >> 7
      }
      for j = enc.length() - 1; j >= 0; j = j - 1 {
        buf.push(enc[j])
      }
    }
  }
  ber_wrap(b'\x06', buf)
}

pub fn ber_concat(parts : Array[Array[Byte]]) -> Array[Byte] {
  let buf = @buffer.new(size_hint=256)
  for part in parts {
    for b in part {
      buf.write_byte(b)
    }
  }
  buf.to_bytes().to_array()
}

pub struct BerReader {
  data : Array[Byte]
  mut pos : Int
  end : Int
}

pub fn BerReader::new(data : Array[Byte]) -> BerReader {
  { data, pos: 0, end: data.length() }
}

pub fn BerReader::slice(data : Array[Byte], start : Int, end : Int) -> BerReader {
  { data, pos: start, end }
}

pub fn BerReader::remaining(self : BerReader) -> Int {
  self.end - self.pos
}

pub fn BerReader::read_tlv(self : BerReader) -> (Byte, Array[Byte]) raise BerError {
  if self.pos >= self.end {
    raise UnexpectedEof
  }
  let tag = self.data[self.pos]
  self.pos += 1
  if self.pos >= self.end {
    raise UnexpectedEof
  }
  let l0 = self.data[self.pos].to_int()
  self.pos += 1
  let len = if (l0 & 0x80) == 0 {
    l0
  } else {
    let nbytes = l0 & 0x7f
    if nbytes == 0 {
      raise IndefiniteLengthUnsupported
    }
    if nbytes > 3 || self.pos + nbytes > self.end {
      raise InvalidLength
    }
    let mut acc = 0
    for _i = 0; _i < nbytes; _i = _i + 1 {
      acc = (acc << 8) | self.data[self.pos].to_int()
      self.pos += 1
    }
    acc
  }
  if len < 0 || self.pos + len > self.end {
    raise InvalidLength
  }
  let out : Array[Byte] = Array::make(len, b'\x00')
  for i = 0; i < len; i = i + 1 {
    out[i] = self.data[self.pos + i]
  }
  self.pos += len
  (tag, out)
}

pub fn BerReader::expect_tlv(self : BerReader, expected : Byte) -> Array[Byte] raise BerError {
  let (tag, body) = self.read_tlv()
  if tag != expected {
    raise UnexpectedTag(expected, tag)
  }
  body
}

pub fn ber_decode_int(body : Array[Byte]) -> Int raise BerError {
  if body.length() == 0 || body.length() > 4 {
    raise InvalidLength
  }
  let mut acc = if (body[0].to_int() & 0x80) != 0 { -1 } else { 0 }
  for b in body {
    acc = (acc << 8) | b.to_int()
  }
  acc
}

pub fn ber_decode_uint64(body : Array[Byte]) -> UInt64 raise BerError {
  if body.length() == 0 || body.length() > 9 {
    raise InvalidLength
  }
  let mut acc = 0UL
  for b in body {
    acc = (acc << 8) | b.to_uint64()
  }
  acc
}

pub fn ber_decode_oid(body : Array[Byte]) -> Array[UInt] raise BerError {
  if body.length() == 0 {
    raise InvalidLength
  }
  let arcs : Array[UInt] = []
  let b0 = body[0].to_uint()
  arcs.push(b0 / 40U)
  arcs.push(b0 % 40U)
  let mut cur = 0U
  let mut steps = 0
  for i = 1; i < body.length(); i = i + 1 {
    let byte = body[i].to_uint()
    steps += 1
    if steps > 5 {
      raise OidOverflow
    }
    cur = (cur << 7) | (byte & 0x7fU)
    if (byte & 0x80U) == 0U {
      arcs.push(cur)
      cur = 0U
      steps = 0
    }
  }
  if steps != 0 {
    raise InvalidLength
  }
  arcs
}
