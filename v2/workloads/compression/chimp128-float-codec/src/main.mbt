fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h
  let mut w = v
  for _i = 0; _i < 8; _i = _i + 1 {
    x = (x ^ (w & 0xFFUL)) * 1099511628211UL
    w = w >> 8
  }
  x
}

fn xorshift64(s : UInt64) -> UInt64 {
  let mut x = s
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  x
}

fn build_timeseries_corpora() -> Array[Array[Double]] {
  let corpora : Array[Array[Double]] = []
  let mut rng = 0xD1B54A32D192ED03UL

  // Corpus 1: Cyclic multi-state industrial sensors (48 states repeating within 128 window)
  let c1 : Array[Double] = []
  for i = 0; i < 600; i = i + 1 {
    rng = xorshift64(rng)
    let state_idx = (i * 7 + (rng & 3UL).to_int()) % 48
    let base = 24.5 + state_idx.to_double() * 0.125
    // Every 29th sample has tiny LSB jitter sharing 14-bit prefix/suffix behavior
    let v = if i % 29 == 0 { base + 0.0625 } else { base }
    c1.push(v)
  }
  corpora.push(c1)

  // Corpus 2: Smooth random-walk telemetry with trailing-zero quantized increments
  let c2 : Array[Double] = []
  let mut level = 1024.0
  for i = 0; i < 600; i = i + 1 {
    rng = xorshift64(rng)
    let step = ((rng & 31UL).to_int() - 16).to_double() * 0.25
    level = level + step
    if i == 150 {
      c2.push(0x8000000000000000UL.reinterpret_as_double()) // -0.0
    } else if i == 333 {
      c2.push(0x7FF8000000000001UL.reinterpret_as_double()) // NaN
    } else {
      c2.push(level)
    }
  }
  corpora.push(c2)

  // Corpus 3: High-entropy scientific floats + periodic exact repeats
  let c3 : Array[Double] = []
  let anchors : Array[Double] = []
  for _k = 0; _k < 32; _k = _k + 1 {
    rng = xorshift64(rng)
    let mant = (rng & 0x000FFFFFFFFFFFFFUL).to_double() / 4503599627370496.0
    anchors.push(10.0 + mant * 90.0)
  }
  for i = 0; i < 600; i = i + 1 {
    rng = xorshift64(rng)
    if (rng & 3UL) == 0UL {
      c3.push(anchors[i % 32])
    } else {
      let delta = ((rng & 0xFFUL).to_int() - 128).to_double() * 1.0e-5
      c3.push(anchors[i % 32] + delta)
    }
  }
  corpora.push(c3)

  corpora
}

pub fn benchmark() -> UInt64 {
  let corpora = build_timeseries_corpora()
  let mut hash = 14695981039346656037UL

  for c = 0; c < corpora.length(); c = c + 1 {
    let orig = corpora[c]
    let enc = chimp128_encode(orig)
    let dec = chimp128_decode(enc)

    if dec.length() != orig.length() {
      return 0xDEAD0000UL | c.to_uint64()
    }

    hash = fnv1a_u64(hash, enc.flag_bits.to_uint64())
    hash = fnv1a_u64(hash, enc.data_bits.to_uint64())
    for k = 0; k < 4; k = k + 1 {
      hash = fnv1a_u64(hash, enc.case_counts[k].to_uint64())
    }
    for i = 0; i < enc.flag_bytes.length(); i = i + 1 {
      hash = fnv1a_u64(hash, enc.flag_bytes[i].to_uint64())
    }
    for i = 0; i < enc.data_bytes.length(); i = i + 1 {
      hash = fnv1a_u64(hash, enc.data_bytes[i].to_uint64())
    }

    for i = 0; i < orig.length(); i = i + 1 {
      let a = orig[i].reinterpret_as_uint64()
      let b = dec[i].reinterpret_as_uint64()
      if a != b {
        return 0xDEAD1000UL | i.to_uint64()
      }
      hash = fnv1a_u64(hash, b)
    }
  }

  hash
}
