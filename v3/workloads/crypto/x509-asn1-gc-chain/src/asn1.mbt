///|
/// Strict ASN.1 DER TLV parser & encoder producing WasmGC tree nodes.
pub suberror Asn1Error {
  Truncated
  IndefiniteLength
  NonMinimalLength
  TrailingGarbage
  UnexpectedTag(Int)
  InvalidOid
  InvalidTime
}

///|
pub struct DerNode {
  tag : Int
  constructed : Bool
  tlv_start : Int
  tlv_end : Int
  val_start : Int
  val_end : Int
  children : Array[DerNode]
}

///|
pub fn parse_der_node(data : Array[Byte], start : Int, limit : Int) -> DerNode raise Asn1Error {
  if start >= limit {
    raise Truncated
  }
  let tag_byte = data[start].to_int()
  let constructed = (tag_byte & 0x20) != 0
  let mut pos = start + 1
  if (tag_byte & 0x1f) == 0x1f {
    // Multi-byte tag form
    while pos < limit {
      let b = data[pos].to_int()
      pos += 1
      if (b & 0x80) == 0 {
        break
      }
    }
  }
  if pos >= limit {
    raise Truncated
  }
  let len_b0 = data[pos].to_int()
  pos += 1
  let mut len = 0
  if len_b0 == 0x80 {
    raise IndefiniteLength
  } else if (len_b0 & 0x80) == 0 {
    len = len_b0
  } else {
    let nbytes = len_b0 & 0x7f
    if nbytes == 0 || nbytes > 4 || pos + nbytes > limit {
      raise Truncated
    }
    // Reject non-minimal DER length encoding (leading zero byte)
    if data[pos].to_int() == 0 {
      raise NonMinimalLength
    }
    for i = 0; i < nbytes; i = i + 1 {
      len = (len << 8) | data[pos + i].to_int()
    }
    if len < 128 {
      raise NonMinimalLength
    }
    pos += nbytes
  }
  if pos + len > limit {
    raise Truncated
  }
  let val_start = pos
  let val_end = pos + len
  let children : Array[DerNode] = []
  if constructed {
    let mut cur = val_start
    while cur < val_end {
      let ch = parse_der_node(data, cur, val_end)
      children.push(ch)
      cur = ch.tlv_end
    }
  }
  { tag: tag_byte, constructed, tlv_start: start, tlv_end: val_end, val_start, val_end, children }
}

///|
pub fn parse_der_root(data : Array[Byte]) -> DerNode raise Asn1Error {
  let node = parse_der_node(data, 0, data.length())
  if node.tlv_end != data.length() {
    raise TrailingGarbage
  }
  node
}

///|
pub fn slice_bytes(data : Array[Byte], start : Int, end : Int) -> Array[Byte] {
  let out : Array[Byte] = Array::make(end - start, b'\x00')
  for i = 0; i < end - start; i = i + 1 {
    out[i] = data[start + i]
  }
  out
}

///|
pub fn decode_oid(data : Array[Byte], node : DerNode) -> String raise Asn1Error {
  if node.tag != 0x06 || node.val_start >= node.val_end {
    raise InvalidOid
  }
  let first = data[node.val_start].to_int()
  let c0 = first / 40
  let c1 = first % 40
  let sb = StringBuilder()
  sb.write_string(c0.to_string())
  sb.write_char('.')
  sb.write_string(c1.to_string())
  let mut pos = node.val_start + 1
  while pos < node.val_end {
    let mut val = 0U
    let mut first_sub = true
    while true {
      if pos >= node.val_end {
        raise InvalidOid
      }
      let b = data[pos].to_int()
      pos += 1
      if first_sub && b == 0x80 {
        raise InvalidOid
      }
      first_sub = false
      val = (val << 7) | (b & 0x7f).reinterpret_as_uint()
      if (b & 0x80) == 0 {
        break
      }
    }
    sb.write_char('.')
    sb.write_string(val.to_string())
  }
  sb.to_string()
}

///|
pub fn decode_ascii_str(data : Array[Byte], node : DerNode) -> String {
  let sb = StringBuilder()
  for i = node.val_start; i < node.val_end; i = i + 1 {
    sb.write_char(data[i].to_int().unsafe_to_char())
  }
  sb.to_string()
}

///|
fn parse_2digits(data : Array[Byte], pos : Int) -> Int raise Asn1Error {
  let d0 = data[pos].to_int() - '0'.to_int()
  let d1 = data[pos + 1].to_int() - '0'.to_int()
  if d0 < 0 || d0 > 9 || d1 < 0 || d1 > 9 {
    raise InvalidTime
  }
  d0 * 10 + d1
}

///|
fn is_leap(y : Int) -> Bool {
  (y % 4 == 0 && y % 100 != 0) || (y % 400 == 0)
}

///|
fn days_before_year(y : Int) -> Int64 {
  let mut days = 0L
  if y >= 1970 {
    for yr = 1970; yr < y; yr = yr + 1 {
      days += if is_leap(yr) { 366L } else { 365L }
    }
  } else {
    for yr = y; yr < 1970; yr = yr + 1 {
      days -= if is_leap(yr) { 366L } else { 365L }
    }
  }
  days
}

///|
let month_days : FixedArray[Int] = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]

///|
pub fn decode_asn1_time(data : Array[Byte], node : DerNode) -> Int64 raise Asn1Error {
  let len = node.val_end - node.val_start
  let mut p = node.val_start
  let year = if node.tag == 0x17 {
    if len != 13 || data[node.val_end - 1].to_int() != 'Z'.to_int() {
      raise InvalidTime
    }
    let yy = parse_2digits(data, p)
    p += 2
    if yy >= 50 { 1900 + yy } else { 2000 + yy }
  } else if node.tag == 0x18 {
    if len != 15 || data[node.val_end - 1].to_int() != 'Z'.to_int() {
      raise InvalidTime
    }
    let hi = parse_2digits(data, p)
    let lo = parse_2digits(data, p + 2)
    p += 4
    hi * 100 + lo
  } else {
    raise UnexpectedTag(node.tag)
  }
  let mon = parse_2digits(data, p); p += 2
  let day = parse_2digits(data, p); p += 2
  let hour = parse_2digits(data, p); p += 2
  let min = parse_2digits(data, p); p += 2
  let sec = parse_2digits(data, p)
  if mon < 1 || mon > 12 || day < 1 || day > 31 || hour > 23 || min > 59 || sec > 59 {
    raise InvalidTime
  }
  let mut days = days_before_year(year)
  for m = 1; m < mon; m = m + 1 {
    days += month_days[m - 1].to_int64()
    if m == 2 && is_leap(year) {
      days += 1L
    }
  }
  days += (day - 1).to_int64()
  ((days * 24L + hour.to_int64()) * 60L + min.to_int64()) * 60L + sec.to_int64()
}

///|
/// DER encoding helpers for building valid & adversarial X.509 v3 test chains.
pub fn der_wrap(tag : Int, content : Array[Byte]) -> Array[Byte] {
  let buf = @buffer.Buffer()
  buf.write_byte(tag.to_byte())
  let len = content.length()
  if len < 128 {
    buf.write_byte(len.to_byte())
  } else if len < 256 {
    buf.write_byte(b'\x81')
    buf.write_byte(len.to_byte())
  } else {
    buf.write_byte(b'\x82')
    buf.write_byte(((len >> 8) & 0xff).to_byte())
    buf.write_byte((len & 0xff).to_byte())
  }
  for i = 0; i < len; i = i + 1 {
    buf.write_byte(content[i])
  }
  buf.to_bytes().to_array()
}

///|
pub fn der_concat(parts : Array[Array[Byte]]) -> Array[Byte] {
  let buf = @buffer.Buffer()
  for i = 0; i < parts.length(); i = i + 1 {
    let p = parts[i]
    for j = 0; j < p.length(); j = j + 1 {
      buf.write_byte(p[j])
    }
  }
  buf.to_bytes().to_array()
}

///|
pub fn der_seq(parts : Array[Array[Byte]]) -> Array[Byte] {
  der_wrap(0x30, der_concat(parts))
}

///|
pub fn der_set(parts : Array[Array[Byte]]) -> Array[Byte] {
  der_wrap(0x31, der_concat(parts))
}

///|
pub fn der_int_small(v : Int) -> Array[Byte] {
  der_wrap(0x02, [v.to_byte()])
}

///|
pub fn der_bool(v : Bool) -> Array[Byte] {
  der_wrap(0x01, [if v { b'\xff' } else { b'\x00' }])
}

///|
pub fn der_bit_string(bytes : Array[Byte], unused_bits : Int) -> Array[Byte] {
  let out : Array[Byte] = [unused_bits.to_byte()]
  for i = 0; i < bytes.length(); i = i + 1 {
    out.push(bytes[i])
  }
  der_wrap(0x03, out)
}

///|
pub fn der_str(tag : Int, s : String) -> Array[Byte] {
  let out : Array[Byte] = []
  for ch in s {
    out.push((ch.to_int() & 0xff).to_byte())
  }
  der_wrap(tag, out)
}
