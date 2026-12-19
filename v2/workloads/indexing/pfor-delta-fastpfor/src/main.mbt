fn fnv64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn xorshift32(s : UInt) -> UInt {
  let mut x = s
  x = x ^ (x << 13)
  x = x ^ (x >> 17)
  x = x ^ (x << 5)
  x
}

fn make_clustered_postings(n : Int) -> Array[UInt] {
  let out : Array[UInt] = Array::make(n, 0U)
  let mut rng = 0xCAFE1234U
  let mut doc = 100U
  for i = 0; i < n; i = i + 1 {
    rng = xorshift32(rng)
    let gap = if (i & 127) == 77 || (i & 127) == 19 {
      10000U + (rng & 0xFFFFU)
    } else if (rng & 15U) == 0U {
      32U + (rng & 0xFFU)
    } else {
      1U + (rng & 7U)
    }
    doc = doc + gap
    out[i] = doc
  }
  out
}

fn make_zipfian_freqs(n : Int) -> Array[UInt] {
  let out : Array[UInt] = Array::make(n, 0U)
  let mut rng = 0x98765432U
  for i = 0; i < n; i = i + 1 {
    rng = xorshift32(rng)
    if (rng & 63U) == 0U {
      out[i] = (rng & 0x3FFFFFU) + 50000U
    } else if (rng & 7U) == 0U {
      out[i] = rng & 0xFFFU
    } else {
      out[i] = rng & 0x3FU
    }
  }
  out
}

fn make_bimodal_gaps(n : Int) -> Array[UInt] {
  let out : Array[UInt] = Array::make(n, 0U)
  let mut rng = 0x13572468U
  for i = 0; i < n; i = i + 1 {
    rng = xorshift32(rng)
    out[i] = if (i & 31) == 5 { rng & 0x0FFFFFFFU } else { rng & 0x7FFFFU }
  }
  out
}

pub fn benchmark() -> UInt64 {
  let mut h = 14695981039346656037UL

  let corpora = [
    (make_clustered_postings(3072 + 43), true),
    (make_zipfian_freqs(3072 + 19), false),
    (make_bimodal_gaps(2048 + 77), false),
  ]

  for c = 0; c < corpora.length(); c = c + 1 {
    let (data, use_delta) = corpora[c]
    let encoded = encode_fastpfor(data, use_delta)
    let decoded = decode_fastpfor(encoded)

    if decoded.length() != data.length() {
      return 0xDEAD0000UL | c.to_uint64()
    }

    for i = 0; i < data.length(); i = i + 1 {
      if decoded[i] != data[i] {
        return 0xDEAD1000UL | i.to_uint64()
      }
      h = fnv64(h, decoded[i].to_uint64())
    }

    for p = 0; p < encoded.pages.length(); p = p + 1 {
      let page = encoded.pages[p]
      h = fnv64(h, page.packed_words.length().to_uint64())
      h = fnv64(h, page.exc_positions.length().to_uint64())
      for b = 0; b < page.metas.length(); b = b + 1 {
        let m = page.metas[b]
        let tag = (m.base_bit.to_uint64() << 16) |
          (m.max_bit.to_uint64() << 8) |
          m.exc_count.to_uint64()
        h = fnv64(h, tag)
      }
    }
    h = fnv64(h, encoded.vbyte_tail.length().to_uint64())
  }

  h
}
