///|
/// ASN.1 BER TLV encoder & decoder (Universal, Application, Context-specific tags; definite lengths).
pub struct BerNode {
  tag_class : Int // 0x00=univ, 0x40=app, 0x80=ctx, 0xc0=priv
  constructed : Bool
  tag_num : Int
  raw_value : Bytes
  children : Array[BerNode]
}

///|
pub fn BerNode::prim(tag_class : Int, tag_num : Int, val : Bytes) -> BerNode {
  { tag_class, constructed: false, tag_num, raw_value: val, children: [] }
}

///|
pub fn BerNode::cons(tag_class : Int, tag_num : Int, children : Array[BerNode]) -> BerNode {
  { tag_class, constructed: true, tag_num, raw_value: b"", children }
}

///|
pub fn ascii_to_bytes(s : String) -> Bytes {
  let buf = @buffer.Buffer(capacity=s.length())
  for i = 0; i < s.length(); i = i + 1 {
    buf.write_byte((s[i].to_int() & 0xff).to_byte())
  }
  buf.to_bytes()
}

///|
pub fn bytes_to_ascii(b : Bytes) -> String {
  let buf = @buffer.Buffer(capacity=b.length() * 2)
  for i = 0; i < b.length(); i = i + 1 {
    buf.write_byte(b[i])
    buf.write_byte(b'\x00')
  }
  buf.to_bytes().to_unchecked_string()
}

///|
pub fn ber_int_bytes(v : Int64) -> Bytes {
  if v == 0L {
    return b"\x00"
  }
  let tmp : Array[Byte] = []
  let mut x = v
  while true {
    tmp.push((x & 0xffL).to_byte())
    let byte_val = (x & 0xffL).to_int()
    let next = x >> 8
    if (next == 0L && (byte_val & 0x80) == 0) || (next == -1L && (byte_val & 0x80) != 0) {
      break
    }
    x = next
  }
  let buf = @buffer.Buffer(capacity=tmp.length())
  for i = tmp.length() - 1; i >= 0; i = i - 1 {
    buf.write_byte(tmp[i])
  }
  buf.to_bytes()
}

///|
pub fn ber_decode_int(b : Bytes) -> Int64 {
  if b.length() == 0 {
    return 0L
  }
  let first = b[0].to_int()
  let mut acc = if (first & 0x80) != 0 { -1L } else { 0L }
  for i = 0; i < b.length(); i = i + 1 {
    acc = (acc << 8) | b[i].to_int().to_int64()
  }
  acc
}

///|
fn write_ber_tag(buf : @buffer.Buffer, tag_class : Int, constructed : Bool, tag_num : Int) -> Unit {
  let cbit = if constructed { 0x20 } else { 0x00 }
  if tag_num < 31 {
    buf.write_byte((tag_class | cbit | tag_num).to_byte())
  } else {
    buf.write_byte((tag_class | cbit | 0x1f).to_byte())
    let chunks : Array[Int] = []
    let mut n = tag_num
    while n > 0 {
      chunks.push(n & 0x7f)
      n = n >> 7
    }
    for i = chunks.length() - 1; i >= 0; i = i - 1 {
      let hi = if i > 0 { 0x80 } else { 0 }
      buf.write_byte((chunks[i] | hi).to_byte())
    }
  }
}

///|
fn write_ber_len(buf : @buffer.Buffer, len : Int) -> Unit {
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
}

///|
pub fn encode_ber_into(buf : @buffer.Buffer, node : BerNode) -> Unit {
  write_ber_tag(buf, node.tag_class, node.constructed, node.tag_num)
  if !node.constructed {
    write_ber_len(buf, node.raw_value.length())
    buf.write_bytesview(node.raw_value)
  } else {
    let inner = @buffer.Buffer(capacity=64)
    for i = 0; i < node.children.length(); i = i + 1 {
      encode_ber_into(inner, node.children[i])
    }
    let payload = inner.to_bytes()
    write_ber_len(buf, payload.length())
    buf.write_bytesview(payload)
  }
}

///|
pub fn encode_ber(node : BerNode) -> Bytes {
  let buf = @buffer.Buffer(capacity=128)
  encode_ber_into(buf, node)
  buf.to_bytes()
}

///|
pub fn decode_ber(data : Bytes, pos_ref : Ref[Int]) -> BerNode? {
  if pos_ref.val >= data.length() {
    return None
  }
  let lead = data[pos_ref.val].to_int()
  pos_ref.val = pos_ref.val + 1
  let tag_class = lead & 0xc0
  let constructed = (lead & 0x20) != 0
  let mut tag_num = lead & 0x1f
  if tag_num == 0x1f {
    tag_num = 0
    while pos_ref.val < data.length() {
      let b = data[pos_ref.val].to_int()
      pos_ref.val = pos_ref.val + 1
      tag_num = (tag_num << 7) | (b & 0x7f)
      if (b & 0x80) == 0 {
        break
      }
    }
  }
  if pos_ref.val >= data.length() {
    return None
  }
  let l0 = data[pos_ref.val].to_int()
  pos_ref.val = pos_ref.val + 1
  let mut len = 0
  if (l0 & 0x80) == 0 {
    len = l0
  } else {
    let nbytes = l0 & 0x7f
    if nbytes == 0 || pos_ref.val + nbytes > data.length() {
      return None
    }
    for i = 0; i < nbytes; i = i + 1 {
      len = (len << 8) | data[pos_ref.val].to_int()
      pos_ref.val = pos_ref.val + 1
    }
  }
  let end = pos_ref.val + len
  if end > data.length() {
    return None
  }
  if !constructed {
    let slice = data[pos_ref.val:end].to_owned()
    pos_ref.val = end
    Some({ tag_class, constructed: false, tag_num, raw_value: slice, children: [] })
  } else {
    let children : Array[BerNode] = []
    while pos_ref.val < end {
      match decode_ber(data, pos_ref) {
        Some(ch) => children.push(ch)
        None => return None
      }
    }
    Some({ tag_class, constructed: true, tag_num, raw_value: b"", children })
  }
}
