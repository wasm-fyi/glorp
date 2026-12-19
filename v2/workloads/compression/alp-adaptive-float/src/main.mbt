fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h
  let mut w = v
  for _i = 0; _i < 8; _i = _i + 1 {
    x = (x ^ (w & 0xFFUL)) * 1099511628211UL
    w = w >> 8
  }
  x
}

fn xorshift64(state : UInt64) -> UInt64 {
  let mut x = state
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  x
}

fn build_telemetry_corpus() -> Array[Double] {
  let out : Array[Double] = []
  let mut rng = 0x9E3779B97F4A7C15UL

  // Regime 1: 256 temperature readings (2 decimal places, 18.00..34.99 C)
  for i = 0; i < 256; i = i + 1 {
    rng = xorshift64(rng)
    if i == 73 || i == 211 {
      // Inject -0.0 and NaN exceptions
      if i == 73 {
        out.push(0x8000000000000000UL.reinterpret_as_double())
      } else {
        out.push(0x7FF8000000000001UL.reinterpret_as_double())
      }
    } else {
      let ticks = 1800 + (rng % 1700UL).to_int()
      out.push(ticks.to_double() / 100.0)
    }
  }

  // Regime 2: 256 GPS latitude deltas around 37.774900 (6 decimal places)
  for i = 0; i < 256; i = i + 1 {
    rng = xorshift64(rng)
    if i % 64 == 17 {
      // High-precision outlier forcing exception fallback
      out.push(37.7749 + (rng & 0xFFFFUL).to_double() * 1.0e-11)
    } else {
      let micro = 37774900L + ((rng & 0x7FFUL).reinterpret_as_int64() - 1024L)
      out.push(micro.to_double() / 1000000.0)
    }
  }

  // Regime 3: 256 financial FX quotes (4 decimal places around 1.0850)
  for i = 0; i < 256; i = i + 1 {
    rng = xorshift64(rng)
    let bps = 10850 + ((rng & 0x1FFUL).to_int() - 256)
    out.push(bps.to_double() / 10000.0)
  }

  // Regime 4: 256 trailing-zero power integers scaled by 1000 (f > 0 case)
  for i = 0; i < 256; i = i + 1 {
    rng = xorshift64(rng)
    let kw = (420 + (rng & 0x3FUL).to_int()) * 1000
    out.push(kw.to_double())
  }

  out
}

pub fn benchmark() -> UInt64 {
  let corpus = build_telemetry_corpus()
  let mut hash = 14695981039346656037UL
  let mut offset = 0
  let total = corpus.length()
  let chunk = 256

  while offset < total {
    let len = if offset + chunk <= total { chunk } else { total - offset }
    let vec = alp_encode_vector(corpus, offset, len)
    let decoded = alp_decode_vector(vec)

    hash = fnv1a_u64(hash, vec.exp.to_uint64())
    hash = fnv1a_u64(hash, vec.fac.to_uint64())
    hash = fnv1a_u64(hash, vec.bit_width.to_uint64())
    hash = fnv1a_u64(hash, vec.exc_positions.length().to_uint64())
    hash = fnv1a_u64(hash, vec.packed_words.length().to_uint64())

    for w = 0; w < vec.packed_words.length(); w = w + 1 {
      hash = fnv1a_u64(hash, vec.packed_words[w])
    }

    for i = 0; i < len; i = i + 1 {
      let orig_bits = corpus[offset + i].reinterpret_as_uint64()
      let dec_bits = decoded[i].reinterpret_as_uint64()
      if orig_bits != dec_bits {
        return 0xDEAD000000000000UL | (offset + i).to_uint64()
      }
      hash = fnv1a_u64(hash, dec_bits)
    }

    offset = offset + len
  }

  hash
}
