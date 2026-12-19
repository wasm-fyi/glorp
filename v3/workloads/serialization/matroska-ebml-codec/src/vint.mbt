///|
/// RFC 8794 EBML VINT (Element ID + Data Size + Unknown-Size) and scalar encoders/decoders.
pub const EBML_UNKNOWN_SIZE : UInt64 = 0xffffffffffffffffUL

///|
extern "wasm" fn ebml_crc32_step_tail(crc : Int, byte_val : Int) -> Int = "env" "ebml_crc32_step_tail"
extern "wasm" fn ebml_tail_mix(acc : Int64, id : Int, depth : Int) -> Int64 = "env" "ebml_tail_mix"

///|
pub fn ebml_crc32(data : Bytes, start : Int, len : Int) -> UInt {
  let mut crc = -1 // 0xFFFFFFFF
  for i = 0; i < len; i = i + 1 {
    crc = ebml_crc32_step_tail(crc, data[start + i].to_int())
  }
  (crc ^ -1).reinterpret_as_uint()
}

///|
pub fn write_ebml_id(buf : @buffer.Buffer, id : UInt) -> Unit {
  if id <= 0xffU {
    buf.write_byte(id.to_byte())
  } else if id <= 0xffffU {
    buf.write_byte(((id >> 8) & 0xffU).to_byte())
    buf.write_byte((id & 0xffU).to_byte())
  } else if id <= 0xffffffU {
    buf.write_byte(((id >> 16) & 0xffU).to_byte())
    buf.write_byte(((id >> 8) & 0xffU).to_byte())
    buf.write_byte((id & 0xffU).to_byte())
  } else {
    buf.write_byte(((id >> 24) & 0xffU).to_byte())
    buf.write_byte(((id >> 16) & 0xffU).to_byte())
    buf.write_byte(((id >> 8) & 0xffU).to_byte())
    buf.write_byte((id & 0xffU).to_byte())
  }
}

///|
pub fn write_vint_size(buf : @buffer.Buffer, size : UInt64) -> Unit {
  if size == EBML_UNKNOWN_SIZE {
    // 8-octet unknown-size VINT: 0x01 0xFF 0xFF 0xFF 0xFF 0xFF 0xFF 0xFF
    buf.write_byte(b'\x01')
    for _i = 0; _i < 7; _i = _i + 1 {
      buf.write_byte(b'\xff')
    }
    return
  }
  let mut width = 1
  let mut limit = 0x7eUL // 2^7 - 2 (all-ones reserved for unknown size)
  while size > limit && width < 8 {
    width = width + 1
    limit = (1UL << (width * 7)) - 2UL
  }
  let marker = 1UL << (8 - width)
  let encoded = size | (marker << ((width - 1) * 8))
  for i = width - 1; i >= 0; i = i - 1 {
    buf.write_byte(((encoded >> (i * 8)) & 0xffUL).to_byte())
  }
}

///|
pub fn read_ebml_id(data : Bytes, pos_ref : Ref[Int]) -> UInt? {
  if pos_ref.val >= data.length() {
    return None
  }
  let first = data[pos_ref.val].to_int()
  if first == 0 {
    return None
  }
  let mut width = 1
  let mut mask = 0x80
  while (first & mask) == 0 && width <= 4 {
    mask = mask >> 1
    width = width + 1
  }
  if width > 4 || pos_ref.val + width > data.length() {
    return None
  }
  let mut id = 0U
  for i = 0; i < width; i = i + 1 {
    id = (id << 8) | data[pos_ref.val + i].to_int().reinterpret_as_uint()
  }
  pos_ref.val = pos_ref.val + width
  Some(id)
}

///|
pub fn read_vint_size(data : Bytes, pos_ref : Ref[Int]) -> UInt64? {
  if pos_ref.val >= data.length() {
    return None
  }
  let first = data[pos_ref.val].to_int()
  if first == 0 {
    return None
  }
  let mut width = 1
  let mut mask = 0x80
  while (first & mask) == 0 && width <= 8 {
    mask = mask >> 1
    width = width + 1
  }
  if width > 8 || pos_ref.val + width > data.length() {
    return None
  }
  let mut val = (first & (mask - 1)).to_uint64()
  let all_ones_hi = (mask - 1).to_uint64()
  let mut all_ones = val == all_ones_hi
  for i = 1; i < width; i = i + 1 {
    let b = data[pos_ref.val + i].to_int()
    if b != 0xff {
      all_ones = false
    }
    val = (val << 8) | b.to_uint64()
  }
  pos_ref.val = pos_ref.val + width
  if all_ones {
    Some(EBML_UNKNOWN_SIZE)
  } else {
    Some(val)
  }
}

///|
pub fn write_be_uint(buf : @buffer.Buffer, v : UInt64) -> Unit {
  if v == 0UL {
    return
  }
  let mut width = 1
  let mut tmp = v >> 8
  while tmp > 0UL {
    width = width + 1
    tmp = tmp >> 8
  }
  for i = width - 1; i >= 0; i = i - 1 {
    buf.write_byte(((v >> (i * 8)) & 0xffUL).to_byte())
  }
}

///|
pub fn read_be_uint(data : Bytes, start : Int, len : Int) -> UInt64 {
  let mut v = 0UL
  for i = 0; i < len; i = i + 1 {
    v = (v << 8) | data[start + i].to_int().to_uint64()
  }
  v
}

///|
pub fn write_be_float64(buf : @buffer.Buffer, d : Double) -> Unit {
  let bits = d.reinterpret_as_uint64()
  for i = 7; i >= 0; i = i - 1 {
    buf.write_byte(((bits >> (i * 8)) & 0xffUL).to_byte())
  }
}

///|
pub fn read_be_float64(data : Bytes, start : Int, len : Int) -> Double {
  if len == 8 {
    read_be_uint(data, start, 8).reinterpret_as_double()
  } else {
    0.0
  }
}

///|
pub fn ascii_bytes(s : String) -> Bytes {
  let buf = @buffer.Buffer(capacity=s.length())
  for i = 0; i < s.length(); i = i + 1 {
    buf.write_byte((s[i].to_int() & 0xff).to_byte())
  }
  buf.to_bytes()
}

///|
pub fn bytes_ascii(b : Bytes) -> String {
  let buf = @buffer.Buffer(capacity=b.length() * 2)
  for i = 0; i < b.length(); i = i + 1 {
    buf.write_byte(b[i])
    buf.write_byte(b'\x00')
  }
  buf.to_bytes().to_unchecked_string()
}
