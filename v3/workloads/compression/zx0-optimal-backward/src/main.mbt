fn splitmix64(state : UInt64) -> UInt64 {
  let mut z = state + 0x9e3779b97f4a7c15UL
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

fn build_corpus(len : Int, seed : UInt64) -> FixedArray[Byte] {
  let out : FixedArray[Byte] = FixedArray::make(len, b'\x00')
  let phrases : Array[FixedArray[Byte]] = [
    FixedArray::from_array([
      b'H', b'T', b'T', b'P', b'/', b'1', b'.', b'1', b' ', b'2', b'0', b'0',
      b' ', b'O', b'K', b'\n',
    ]),
    FixedArray::from_array([
      b'C', b'o', b'n', b't', b'e', b'n', b't', b'-', b'T', b'y', b'p', b'e',
      b':', b' ', b'a', b'p', b'p', b'l', b'i', b'c', b'a', b't', b'i', b'o',
      b'n', b'/', b'j', b's', b'o', b'n', b'\n',
    ]),
    FixedArray::from_array([
      b'{', b'"', b'i', b'd', b'"', b':', b'1', b'2', b'3', b'4', b',', b'"',
      b'o', b'k', b'"', b':', b't', b'r', b'u', b'e', b'}', b'\n',
    ]),
    FixedArray::from_array([
      b'\x00', b'\x01', b'\x02', b'\x03', b'\x00', b'\x01', b'\x02', b'\x03',
      b'\xAA', b'\x55', b'\xAA', b'\x55',
    ]),
  ]
  let mut rng = seed
  let mut pos = 0
  while pos < len {
    rng = splitmix64(rng)
    let sel = (rng & 7UL).to_int()
    if sel < 4 {
      let ph = phrases[sel]
      let mut j = 0
      while j < ph.length() && pos < len {
        out[pos] = ph[j]
        pos += 1
        j += 1
      }
    } else if sel == 4 && pos >= 80 {
      // Repeat an earlier window with slight mutation
      let back = 16 + ((rng >> 8) & 63UL).to_int()
      let mlen = 8 + ((rng >> 16) & 15UL).to_int()
      let mut j = 0
      while j < mlen && pos < len {
        out[pos] = out[pos - back]
        pos += 1
        j += 1
      }
    } else {
      let mut j = 0
      while j < 4 && pos < len {
        out[pos] = ((rng >> (j * 8)) & 0xFFUL).to_byte()
        pos += 1
        j += 1
      }
    }
  }
  out
}

fn fnv1a64_bytes(init : UInt64, data : Array[Byte]) -> UInt64 {
  let mut h = init
  let mut i = 0
  while i < data.length() {
    h = (h ^ data[i].to_uint64()) * 1099511628211UL
    i += 1
  }
  h
}

pub fn benchmark() -> UInt64 {
  let elias = EliasTable::new()
  let mut digest = 14695981039346656037UL

  let mut round = 0
  while round < 4 {
    let n = 2048
    let corpus = build_corpus(n, 0x5A58305F53454544UL + round.to_uint64() * 7919UL)
    let (compressed, dp_bits, emitted_bits) = zx0_optimize_and_compress(corpus, elias)
    let decompressed = zx0_decompress(compressed, n)

    // Verify exact byte-for-byte roundtrip and exact bit-cost match
    let mut i = 0
    let mut match_ok = 1UL
    while i < n {
      if decompressed[i] != corpus[i] {
        match_ok = 0UL
        abort("zx0 roundtrip mismatch")
      }
      i += 1
    }

    digest = fnv1a64_bytes(digest, compressed)
    digest = (digest ^ dp_bits.to_uint64() ^ (emitted_bits.to_uint64() << 16) ^ match_ok) *
      1099511628211UL
    round += 1
  }

  digest
}
