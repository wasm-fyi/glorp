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

fn fill_payload(buf : FixedArray[Byte], n : Int) -> Unit {
  // Structured telemetry + repeating protocol frames spaced > 8192 bytes apart
  // so both near matches and 16-bit extended-distance matches trigger.
  let header : FixedArray[Byte] = [
    b'F', b'A', b'S', b'T', b'L', b'Z', b'2', b':', b'F', b'R', b'A', b'M',
    b'E', b'=', b'0', b'x',
  ]
  for i = 0; i < n; i = i + 1 {
    let phase = i % 256
    if phase < 16 {
      buf[i] = header[phase]
    } else if i >= 12288 && i < 20480 {
      // Far-distance duplicate region (>= 12KB back)
      buf[i] = buf[i - 12288]
    } else if phase < 80 {
      buf[i] = ((i / 256) ^ (phase * 7)).to_byte()
    } else if phase < 144 {
      // Overlapping RLE-friendly periodic sequence
      buf[i] = ((phase & 3) + 65).to_byte()
    } else {
      let x = (i * 1103515245 + 12345) >> 16
      buf[i] = ((x ^ (i >> 3)) & 0x7F).to_byte()
    }
  }
}

pub fn benchmark() -> UInt {
  let n = 24576
  let src : FixedArray[Byte] = FixedArray::make(n, b'\x00')
  let comp : FixedArray[Byte] = FixedArray::make(n + n / 8 + 64, b'\x00')
  let dec : FixedArray[Byte] = FixedArray::make(n, b'\x00')

  fill_payload(src, n)

  let mut hash = 2166136261U
  for round = 0; round < 4; round = round + 1 {
    // Slightly perturb payload each round for varied match distributions
    if round > 0 {
      src[round * 131] = (src[round * 131].to_int() ^ (round * 17)).to_byte()
      src[12288 + round * 131] = src[round * 131]
    }
    let comp_len = fastlz2_compress(src, n, comp)
    let dec_len = fastlz2_decompress(comp, comp_len, dec, n)

    let mut mismatch = 0
    if dec_len != n {
      mismatch = 1
    } else {
      for i = 0; i < n; i = i + 1 {
        if src[i] != dec[i] {
          mismatch = mismatch + 1
          break
        }
      }
    }

    if mismatch != 0 || comp_len >= n {
      panic()
    }
    hash = fnv1a_u32(hash, comp_len.reinterpret_as_uint())
    hash = fnv1a_u32(hash, dec_len.reinterpret_as_uint())
    hash = fnv1a_u32(hash, mismatch.reinterpret_as_uint())
    for i = 0; i < comp_len; i = i + 1 {
      hash = fnv1a_byte(hash, comp[i])
    }
  }
  hash
}
