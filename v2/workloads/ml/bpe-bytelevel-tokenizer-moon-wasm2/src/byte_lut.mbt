// ============================================================================
// GPT-2 Byte-to-Unicode Bijection LUT & Strict UTF-8 Codec
// ============================================================================

priv struct ByteUnicodeLut {
  b2u : Array[Int] // 256 -> Unicode scalar
  u2b : @hashmap.HashMap[Int, Int]
}

fn is_direct_byte(b : Int) -> Bool {
  (b >= 33 && b <= 126) || (b >= 161 && b <= 172) || (b >= 174 && b <= 255)
}

fn ByteUnicodeLut::new() -> ByteUnicodeLut {
  let b2u = Array::make(256, 0)
  let u2b : @hashmap.HashMap[Int, Int] = @hashmap.HashMap([], capacity=512)
  let mut extra = 0
  for b = 0; b < 256; b = b + 1 {
    let cp = if is_direct_byte(b) {
      b
    } else {
      let c = 256 + extra
      extra = extra + 1
      c
    }
    b2u[b] = cp
    u2b.set(cp, b)
  }
  for b = 0; b < 256; b = b + 1 {
    match u2b.get(b2u[b]) {
      Some(back) => {
        if back != b {
          abort("byte-to-unicode LUT bijection broken")
        }
      }
      None => abort("missing reverse LUT entry")
    }
  }
  { b2u, u2b }
}

fn string_to_utf8_bytes(s : String) -> Array[Int] {
  let buf = @buffer.Buffer(capacity=s.length() * 2)
  buf.write_string_utf8(s)
  let raw = buf.to_bytes()
  let out : Array[Int] = Array::makei(raw.length(), fn(i) { raw[i].to_int() })
  out
}

fn utf8_bytes_to_string(bytes : Array[Int]) -> String {
  let sb = StringBuilder::new(capacity=bytes.length())
  let n = bytes.length()
  let mut i = 0
  while i < n {
    let b0 = bytes[i]
    let cp = if (b0 & 0x80) == 0 {
      i = i + 1
      b0
    } else if (b0 & 0xE0) == 0xC0 && i + 1 < n {
      let c = ((b0 & 0x1F) << 6) | (bytes[i + 1] & 0x3F)
      i = i + 2
      c
    } else if (b0 & 0xF0) == 0xE0 && i + 2 < n {
      let c = ((b0 & 0x0F) << 12) |
        ((bytes[i + 1] & 0x3F) << 6) |
        (bytes[i + 2] & 0x3F)
      i = i + 3
      c
    } else if (b0 & 0xF8) == 0xF0 && i + 3 < n {
      let c = ((b0 & 0x07) << 18) |
        ((bytes[i + 1] & 0x3F) << 12) |
        ((bytes[i + 2] & 0x3F) << 6) |
        (bytes[i + 3] & 0x3F)
      i = i + 4
      c
    } else {
      i = i + 1
      0xFFFD
    }
    sb.write_char(cp.unsafe_to_char())
  }
  sb.to_string()
}

fn bytes_to_unicode_str(lut : ByteUnicodeLut, bytes : Array[Int]) -> String {
  let sb = StringBuilder::new(capacity=bytes.length() * 2)
  for i = 0; i < bytes.length(); i = i + 1 {
    sb.write_char(lut.b2u[bytes[i]].unsafe_to_char())
  }
  sb.to_string()
}

fn unicode_str_to_bytes(lut : ByteUnicodeLut, s : String) -> Array[Int] {
  let out : Array[Int] = []
  for ch in s {
    let cp = ch.to_int()
    match lut.u2b.get(cp) {
      Some(b) => out.push(b)
      None => abort("invalid byte-level unicode symbol")
    }
  }
  out
}
