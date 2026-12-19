///| Authentic LZF block compressor & decompressor for Redis RDB 0xC3 string encoding
pub fn lzf_compress(src : Bytes) -> Bytes? {
  let in_len = src.length()
  if in_len < 12 {
    return None
  }
  let htab : FixedArray[Int] = FixedArray::make(4096, -1)
  let out = @buffer.new(size_hint=in_len)
  let mut ip = 0
  let mut lit = 0
  let mut lit_start = 0

  while ip + 3 < in_len {
    let v = (src[ip].to_int() << 16) |
      (src[ip + 1].to_int() << 8) |
      src[ip + 2].to_int()
    let h = ((v >> 12) ^ v) & 0xFFF
    let ref_pos = htab[h]
    htab[h] = ip

    if ref_pos >= 0 &&
      ip - ref_pos <= 8192 &&
      src[ref_pos] == src[ip] &&
      src[ref_pos + 1] == src[ip + 1] &&
      src[ref_pos + 2] == src[ip + 2] {
      // Flush pending literals
      if lit > 0 {
        out.write_byte((lit - 1).to_byte())
        for k = 0; k < lit; k = k + 1 {
          out.write_byte(src[lit_start + k])
        }
        lit = 0
      }

      let max_len = if in_len - ip < 264 { in_len - ip } else { 264 }
      let mut mlen = 3
      while mlen < max_len && src[ref_pos + mlen] == src[ip + mlen] {
        mlen = mlen + 1
      }
      let off = ip - ref_pos - 1
      let enc_len = mlen - 2
      if enc_len < 7 {
        out.write_byte(((enc_len << 5) | (off >> 8)).to_byte())
      } else {
        out.write_byte(((7 << 5) | (off >> 8)).to_byte())
        out.write_byte((enc_len - 7).to_byte())
      }
      out.write_byte((off & 0xFF).to_byte())
      ip = ip + mlen
      lit_start = ip
    } else {
      if lit == 0 {
        lit_start = ip
      }
      lit = lit + 1
      ip = ip + 1
      if lit == 32 {
        out.write_byte((31).to_byte())
        for k = 0; k < 32; k = k + 1 {
          out.write_byte(src[lit_start + k])
        }
        lit = 0
        lit_start = ip
      }
    }
  }

  while ip < in_len {
    if lit == 0 {
      lit_start = ip
    }
    lit = lit + 1
    ip = ip + 1
    if lit == 32 {
      out.write_byte((31).to_byte())
      for k = 0; k < 32; k = k + 1 {
        out.write_byte(src[lit_start + k])
      }
      lit = 0
      lit_start = ip
    }
  }
  if lit > 0 {
    out.write_byte((lit - 1).to_byte())
    for k = 0; k < lit; k = k + 1 {
      out.write_byte(src[lit_start + k])
    }
  }

  let res = out.to_bytes()
  if res.length() + 4 < in_len {
    Some(res)
  } else {
    None
  }
}

pub fn lzf_decompress(src : Bytes, expected_len : Int) -> Bytes? {
  let dst : FixedArray[Byte] = FixedArray::make(expected_len, b'\x00')
  let mut ip = 0
  let mut op = 0
  let in_len = src.length()

  while ip < in_len {
    let ctrl = src[ip].to_int()
    ip = ip + 1
    if ctrl < 32 {
      let run = ctrl + 1
      if ip + run > in_len || op + run > expected_len {
        return None
      }
      for k = 0; k < run; k = k + 1 {
        dst[op + k] = src[ip + k]
      }
      ip = ip + run
      op = op + run
    } else {
      let mut mlen = ctrl >> 5
      let mut ref_pos = op - ((ctrl & 0x1F) << 8) - 1
      if mlen == 7 {
        if ip >= in_len {
          return None
        }
        mlen = mlen + src[ip].to_int()
        ip = ip + 1
      }
      if ip >= in_len {
        return None
      }
      ref_pos = ref_pos - src[ip].to_int()
      ip = ip + 1
      mlen = mlen + 2
      if ref_pos < 0 || op + mlen > expected_len {
        return None
      }
      for _k = 0; _k < mlen; _k = _k + 1 {
        dst[op] = dst[ref_pos]
        op = op + 1
        ref_pos = ref_pos + 1
      }
    }
  }

  if op != expected_len {
    return None
  }
  Some(Bytes::from_array(dst))
}
