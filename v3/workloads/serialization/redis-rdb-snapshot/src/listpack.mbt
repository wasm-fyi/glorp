///| Redis Listpack encoder & decoder (used by RDB TYPE_HASH_LISTPACK & TYPE_ZSET_LISTPACK)
fn write_backlen(buf : @buffer.Buffer, entry_len : Int) -> Unit {
  if entry_len <= 127 {
    buf.write_byte(entry_len.to_byte())
  } else if entry_len < 16384 {
    buf.write_byte((entry_len & 0x7F).to_byte())
    buf.write_byte(((entry_len >> 7) | 0x80).to_byte())
  } else {
    buf.write_byte((entry_len & 0x7F).to_byte())
    buf.write_byte((((entry_len >> 7) & 0x7F) | 0x80).to_byte())
    buf.write_byte(((entry_len >> 14) | 0x80).to_byte())
  }
}

fn parse_ascii_int(b : Bytes) -> Int64? {
  let n = b.length()
  if n == 0 || n > 19 {
    return None
  }
  let mut neg = false
  let mut i = 0
  if b[0] == b'-' {
    neg = true
    i = 1
    if n == 1 {
      return None
    }
  }
  if b[i] == b'0' && i + 1 < n {
    return None
  }
  let mut acc = 0L
  while i < n {
    let ch = b[i].to_int()
    if ch < 48 || ch > 57 {
      return None
    }
    acc = acc * 10L + (ch - 48).to_int64()
    i = i + 1
  }
  if neg {
    Some(-acc)
  } else {
    Some(acc)
  }
}

pub fn encode_listpack(elements : Array[Bytes]) -> Bytes {
  let body = @buffer.new(size_hint=256)
  for el in elements {
    match parse_ascii_int(el) {
      Some(v) if v >= 0L && v <= 127L => {
        body.write_byte(v.to_int().to_byte())
        write_backlen(body, 1)
      }
      Some(v) if v >= -4096L && v <= 4095L => {
        let u = (v & 0x1FFFL).to_int()
        body.write_byte((0xC0 | (u >> 8)).to_byte())
        body.write_byte((u & 0xFF).to_byte())
        write_backlen(body, 2)
      }
      _ => {
        let slen = el.length()
        if slen < 64 {
          body.write_byte((0x80 | slen).to_byte())
          body.write_bytes(el)
          write_backlen(body, 1 + slen)
        } else {
          body.write_byte((0xE0 | (slen >> 8)).to_byte())
          body.write_byte((slen & 0xFF).to_byte())
          body.write_bytes(el)
          write_backlen(body, 2 + slen)
        }
      }
    }
  }
  let body_bytes = body.to_bytes()
  let total = 6 + body_bytes.length() + 1
  let out = @buffer.new(size_hint=total)
  out.write_int_le(total)
  let cnt = if elements.length() < 65535 { elements.length() } else { 65535 }
  out.write_uint16_le(cnt.to_uint16())
  out.write_bytes(body_bytes)
  out.write_byte(b'\xFF')
  out.to_bytes()
}

fn int64_to_ascii_bytes(v0 : Int64) -> Bytes {
  if v0 == 0L {
    return b"0"
  }
  let neg = v0 < 0L
  let mut v = if neg { -v0 } else { v0 }
  let digits : Array[Byte] = []
  while v > 0L {
    digits.push((48 + (v % 10L).to_int()).to_byte())
    v = v / 10L
  }
  let buf = @buffer.new(size_hint=digits.length() + 1)
  if neg {
    buf.write_byte(b'-')
  }
  let mut i = digits.length() - 1
  while i >= 0 {
    buf.write_byte(digits[i])
    i = i - 1
  }
  buf.to_bytes()
}

pub fn decode_listpack(lp : Bytes) -> Array[Bytes]? {
  let n = lp.length()
  if n < 7 || lp[n - 1] != b'\xFF' {
    return None
  }
  let total = lp[0].to_int() |
    (lp[1].to_int() << 8) |
    (lp[2].to_int() << 16) |
    (lp[3].to_int() << 24)
  if total != n {
    return None
  }
  let out : Array[Bytes] = []
  let mut pos = 6
  while pos < n - 1 {
    let b0 = lp[pos].to_int()
    let mut elen = 0
    if (b0 & 0x80) == 0 {
      out.push(int64_to_ascii_bytes(b0.to_int64()))
      elen = 1
      pos = pos + 1
    } else if (b0 & 0xC0) == 0x80 {
      let slen = b0 & 0x3F
      pos = pos + 1
      if pos + slen > n - 1 {
        return None
      }
      out.push(lp[pos:pos + slen].to_bytes())
      pos = pos + slen
      elen = 1 + slen
    } else if (b0 & 0xE0) == 0xC0 {
      if pos + 2 > n - 1 {
        return None
      }
      let raw = ((b0 & 0x1F) << 8) | lp[pos + 1].to_int()
      let sval = if (raw & 0x1000) != 0 { raw - 8192 } else { raw }
      out.push(int64_to_ascii_bytes(sval.to_int64()))
      pos = pos + 2
      elen = 2
    } else if (b0 & 0xF0) == 0xE0 {
      if pos + 2 > n - 1 {
        return None
      }
      let slen = ((b0 & 0x0F) << 8) | lp[pos + 1].to_int()
      pos = pos + 2
      if pos + slen > n - 1 {
        return None
      }
      out.push(lp[pos:pos + slen].to_bytes())
      pos = pos + slen
      elen = 2 + slen
    } else {
      return None
    }
    // Skip varint backlen (up to 3 bytes)
    let mut back_bytes = 0
    while pos < n - 1 {
      let bl = lp[pos].to_int()
      pos = pos + 1
      back_bytes = back_bytes + 1
      if (bl & 0x80) == 0 && back_bytes == 1 {
        break
      }
      if back_bytes >= 2 && (bl & 0x80) != 0 {
        // verify non-empty
        ignore(elen)
      }
      if (bl & 0x80) == 0 || (back_bytes == 2 && elen < 16384) || back_bytes == 3 {
        break
      }
    }
  }
  Some(out)
}
