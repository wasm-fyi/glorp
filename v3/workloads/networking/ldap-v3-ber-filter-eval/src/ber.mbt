///|
/// ASN.1 BER (Basic Encoding Rules) cursor, exception model, and wire encoder
/// for RFC 4511 LDAPv3 PDUs.

pub suberror BerError {
  Truncated
  InvalidTag
  IndefiniteLength
  Overflow
  MalformedFilter
  UnexpectedClass
}

///|
pub fn ber_error_code(e : BerError) -> UInt64 {
  match e {
    Truncated => 0xE101UL
    InvalidTag => 0xE102UL
    IndefiniteLength => 0xE103UL
    Overflow => 0xE104UL
    MalformedFilter => 0xE105UL
    UnexpectedClass => 0xE106UL
  }
}

///|
pub const TAG_CLASS_UNIVERSAL : Int = 0
pub const TAG_CLASS_APPLICATION : Int = 1
pub const TAG_CLASS_CONTEXT : Int = 2
pub const TAG_CLASS_PRIVATE : Int = 3

///|
pub const UNI_BOOLEAN : Int = 1
pub const UNI_INTEGER : Int = 2
pub const UNI_OCTET_STRING : Int = 4
pub const UNI_ENUMERATED : Int = 10
pub const UNI_SEQUENCE : Int = 16
pub const UNI_SET : Int = 17

///|
pub struct BerTag {
  tag_class : Int
  constructed : Bool
  tag_num : Int
}

///|
pub struct BerCursor {
  data : Array[Byte]
  mut pos : Int
  end : Int
}

///|
pub fn BerCursor::new(data : Array[Byte]) -> BerCursor {
  { data, pos: 0, end: data.length() }
}

///|
pub fn BerCursor::sub(data : Array[Byte], start : Int, end : Int) -> BerCursor {
  { data, pos: start, end }
}

///|
pub fn BerCursor::remaining(self : BerCursor) -> Int {
  self.end - self.pos
}

///|
pub fn BerCursor::has_more(self : BerCursor) -> Bool {
  self.pos < self.end
}

///|
pub fn BerCursor::read_byte(self : BerCursor) -> Byte raise BerError {
  if self.pos >= self.end {
    raise Truncated
  }
  let b = self.data[self.pos]
  self.pos = self.pos + 1
  b
}

///|
pub fn BerCursor::read_tag(self : BerCursor) -> BerTag raise BerError {
  let first = self.read_byte().to_int()
  let tag_class = (first >> 6) & 0x03
  let constructed = (first & 0x20) != 0
  let low = first & 0x1f
  if low < 31 {
    return { tag_class, constructed, tag_num: low }
  }
  // High-tag-number form (X.690 8.1.2.4)
  let mut tag_num = 0
  let mut count = 0
  while true {
    if count >= 4 {
      raise InvalidTag
    }
    let oct = self.read_byte().to_int()
    if count == 0 && oct == 0 {
      raise InvalidTag
    }
    tag_num = (tag_num << 7) | (oct & 0x7f)
    count = count + 1
    if (oct & 0x80) == 0 {
      break
    }
  }
  { tag_class, constructed, tag_num }
}

///|
pub fn BerCursor::read_len(self : BerCursor) -> Int raise BerError {
  let first = self.read_byte().to_int()
  if first == 0x80 {
    raise IndefiniteLength
  }
  if (first & 0x80) == 0 {
    if self.pos + first > self.end {
      raise Truncated
    }
    return first
  }
  let nbytes = first & 0x7f
  if nbytes == 0 || nbytes > 4 || nbytes == 0x7f {
    raise Overflow
  }
  let mut len = 0
  for i = 0; i < nbytes; i = i + 1 {
    let oct = self.read_byte().to_int()
    if len > 0x00ffffff {
      raise Overflow
    }
    len = (len << 8) | oct
  }
  if len < 0 || self.pos + len > self.end {
    raise Truncated
  }
  len
}

///|
pub fn BerCursor::read_tlv(self : BerCursor) -> (BerTag, BerCursor) raise BerError {
  let tag = self.read_tag()
  let len = self.read_len()
  let start = self.pos
  let sub = BerCursor::sub(self.data, start, start + len)
  self.pos = start + len
  (tag, sub)
}

///|
pub fn BerCursor::read_int_body(self : BerCursor) -> Int raise BerError {
  let len = self.remaining()
  if len <= 0 || len > 4 {
    raise Overflow
  }
  let first = self.read_byte().to_int()
  let mut val = if (first & 0x80) != 0 { -1 } else { 0 }
  val = (val << 8) | first
  while self.has_more() {
    let b = self.read_byte().to_int()
    val = (val << 8) | b
  }
  val
}

///|
pub fn BerCursor::read_integer(self : BerCursor) -> Int raise BerError {
  let (tag, body) = self.read_tlv()
  if tag.tag_class != TAG_CLASS_UNIVERSAL ||
    tag.constructed ||
    (tag.tag_num != UNI_INTEGER && tag.tag_num != UNI_ENUMERATED) {
    raise UnexpectedClass
  }
  body.read_int_body()
}

///|
pub fn BerCursor::read_bool(self : BerCursor) -> Bool raise BerError {
  let (tag, body) = self.read_tlv()
  if tag.tag_class != TAG_CLASS_UNIVERSAL ||
    tag.constructed ||
    tag.tag_num != UNI_BOOLEAN {
    raise UnexpectedClass
  }
  if body.remaining() != 1 {
    raise Overflow
  }
  body.read_byte().to_int() != 0
}

///|
pub fn BerCursor::read_bytes_body(self : BerCursor) -> Array[Byte] {
  let len = self.remaining()
  let out : Array[Byte] = Array::make(len, b'\x00')
  for i = 0; i < len; i = i + 1 {
    out[i] = self.data[self.pos + i]
  }
  self.pos = self.end
  out
}

///|
pub fn BerCursor::read_octet_string(self : BerCursor) -> Array[Byte] raise BerError {
  let (tag, body) = self.read_tlv()
  if tag.tag_class != TAG_CLASS_UNIVERSAL ||
    tag.constructed ||
    tag.tag_num != UNI_OCTET_STRING {
    raise UnexpectedClass
  }
  body.read_bytes_body()
}

///|
pub fn bytes_to_ascii(data : Array[Byte]) -> String {
  let sb = StringBuilder(capacity=data.length())
  for i = 0; i < data.length(); i = i + 1 {
    sb.write_char(Int::unsafe_to_char(data[i].to_int() & 0x7f))
  }
  sb.to_string()
}

///|
pub fn ascii_to_bytes(s : String) -> Array[Byte] {
  let out : Array[Byte] = Array::make(s.length(), b'\x00')
  for i = 0; i < s.length(); i = i + 1 {
    out[i] = (s[i].to_int() & 0xff).to_byte()
  }
  out
}

///|
pub fn ascii_lower(s : String) -> String {
  let sb = StringBuilder(capacity=s.length())
  for i = 0; i < s.length(); i = i + 1 {
    let c = s[i].to_int()
    if c >= 65 && c <= 90 {
      sb.write_char(Int::unsafe_to_char(c + 32))
    } else {
      sb.write_char(Int::unsafe_to_char(c))
    }
  }
  sb.to_string()
}

///|
/// BER encoder helper for constructing test SearchRequest PDUs.
pub fn encode_ber_tlv(
  tag_class : Int,
  constructed : Bool,
  tag_num : Int,
  payload : Array[Byte],
) -> Array[Byte] {
  let buf = @buffer.Buffer(capacity=payload.length() + 8)
  let cbit = if constructed { 0x20 } else { 0x00 }
  let first = ((tag_class & 0x03) << 6) | cbit
  if tag_num < 31 {
    buf.write_byte((first | tag_num).to_byte())
  } else {
    buf.write_byte((first | 0x1f).to_byte())
    if tag_num >= 128 {
      buf.write_byte((((tag_num >> 7) & 0x7f) | 0x80).to_byte())
    }
    buf.write_byte((tag_num & 0x7f).to_byte())
  }
  let len = payload.length()
  if len < 128 {
    buf.write_byte(len.to_byte())
  } else if len <= 255 {
    buf.write_byte(b'\x81')
    buf.write_byte(len.to_byte())
  } else {
    buf.write_byte(b'\x82')
    buf.write_byte(((len >> 8) & 0xff).to_byte())
    buf.write_byte((len & 0xff).to_byte())
  }
  for i = 0; i < len; i = i + 1 {
    buf.write_byte(payload[i])
  }
  buf.to_bytes().to_array()
}

///|
pub fn encode_ber_int_tagged(tag_num : Int, v : Int) -> Array[Byte] {
  let body : Array[Byte] = []
  if v >= -128 && v <= 127 {
    body.push((v & 0xff).to_byte())
  } else if v >= -32768 && v <= 32767 {
    body.push(((v >> 8) & 0xff).to_byte())
    body.push((v & 0xff).to_byte())
  } else {
    body.push(((v >> 24) & 0xff).to_byte())
    body.push(((v >> 16) & 0xff).to_byte())
    body.push(((v >> 8) & 0xff).to_byte())
    body.push((v & 0xff).to_byte())
  }
  encode_ber_tlv(TAG_CLASS_UNIVERSAL, false, tag_num, body)
}

///|
pub fn encode_ber_octet(s : String) -> Array[Byte] {
  encode_ber_tlv(TAG_CLASS_UNIVERSAL, false, UNI_OCTET_STRING, ascii_to_bytes(s))
}

///|
pub fn encode_ber_bool(v : Bool) -> Array[Byte] {
  let b = if v { b'\xff' } else { b'\x00' }
  encode_ber_tlv(TAG_CLASS_UNIVERSAL, false, UNI_BOOLEAN, [b])
}

///|
pub fn concat_chunks(chunks : Array[Array[Byte]]) -> Array[Byte] {
  let out : Array[Byte] = []
  for i = 0; i < chunks.length(); i = i + 1 {
    let c = chunks[i]
    for j = 0; j < c.length(); j = j + 1 {
      out.push(c[j])
    }
  }
  out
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
pub fn fnv1a_string(h : UInt64, s : String) -> UInt64 {
  let mut acc = h
  for i = 0; i < s.length(); i = i + 1 {
    acc = (acc ^ s[i].to_int().to_uint64()) * 1099511628211UL
  }
  acc
}
