let global_ws : OptimalWorkspace = OptimalWorkspace::new()

fn fnv1a_byte(h : UInt, b : Byte) -> UInt {
  (h ^ b.to_uint()) * 16777619U
}

fn fnv1a_u32(h : UInt, v : UInt) -> UInt {
  let mut x = h
  x = (x ^ (v & 0xFFU)) * 16777619U
  x = (x ^ ((v >> 8) & 0xFFU)) * 16777619U
  x = (x ^ ((v >> 16) & 0xFFU)) * 16777619U
  x = (x ^ ((v >> 24) & 0xFFU)) * 16777619U
  x
}

fn generate_structured_corpus(buf : FixedArray[Byte], n : Int) -> Unit {
  let tmpl : FixedArray[Byte] = [
    b'{', b'"', b'i', b'd', b'"', b':', b'1', b'0', b'2', b'4', b',', b'"',
    b't', b'a', b'g', b'"', b':', b'"', b'c', b'o', b'm', b'p', b'r', b'e',
    b's', b's', b'"', b',', b'"', b'v', b'a', b'l', b'"', b':', b'0', b'x',
    b'A', b'B', b'C', b'D', b',', b'"', b's', b'e', b'q', b'"', b':', b'0',
    b'0', b'1', b'}', b'\n',
  ]
  for i = 0; i < n; i = i + 1 {
    let blk = i >> 8
    let off = i & 255
    if (blk & 3) == 0 {
      buf[i] = tmpl[off % tmpl.length()]
    } else if (blk & 3) == 1 {
      // Overlapping repeat chains that reward optimal match truncation
      let mut v = tmpl[(off + 3) % tmpl.length()].to_int()
      if off > 24 && off < 96 {
        v = buf[i - 19].to_int()
      }
      buf[i] = v.to_byte()
    } else if (blk & 3) == 2 {
      // Semi-periodic tabular deltas
      buf[i] = (((off * 5) ^ (blk * 13)) & 0x3F).to_byte()
    } else {
      let x = (i * 1664525 + 1013904223) >> 17
      buf[i] = (if (off & 7) < 4 { x & 0x0F } else { tmpl[off % 16].to_int() }).to_byte()
    }
  }
}

pub fn benchmark() -> UInt {
  let n = 16384
  let src : FixedArray[Byte] = FixedArray::make(n, b'\x00')
  let greedy_out : FixedArray[Byte] = FixedArray::make(n + n / 64 + 64, b'\x00')
  let opt_out : FixedArray[Byte] = FixedArray::make(n + n / 64 + 64, b'\x00')
  let dec : FixedArray[Byte] = FixedArray::make(n, b'\x00')

  generate_structured_corpus(src, n)

  let mut hash = 2166136261U
  let depths : FixedArray[Int] = [32, 96]

  for d = 0; d < 2; d = d + 1 {
    let depth = depths[d]
    let g_len = lz4hc_compress_greedy(global_ws, src, n, greedy_out, depth)
    let o_len = lz4hc_compress_optimal(global_ws, src, n, opt_out, depth)

    if o_len <= 0 || o_len > g_len {
      panic()
    }

    let dec_g = lz4_decompress_safe(greedy_out, g_len, dec, n)
    if dec_g != n {
      panic()
    }
    let dec_o = lz4_decompress_safe(opt_out, o_len, dec, n)
    if dec_o != n {
      panic()
    }
    for i = 0; i < n; i = i + 1 {
      if src[i] != dec[i] {
        panic()
      }
    }

    hash = fnv1a_u32(hash, g_len.reinterpret_as_uint())
    hash = fnv1a_u32(hash, o_len.reinterpret_as_uint())
    for i = 0; i < o_len; i = i + 1 {
      hash = fnv1a_byte(hash, opt_out[i])
    }
  }
  hash
}
