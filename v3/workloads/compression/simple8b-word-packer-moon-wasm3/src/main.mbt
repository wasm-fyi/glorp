fn xorshift64(s : UInt64) -> UInt64 {
  let mut x = s
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  x
}

fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn make_corpus(n : Int, variant : Int) -> Array[UInt64] {
  let arr = Array::make(n, 0UL)
  let mut rng = 0x9E3779B97F4A7C15UL ^ variant.to_uint64()
  for i = 0; i < n; i = i + 1 {
    rng = xorshift64(rng)
    if variant == 0 {
      // Sparse inverted index gaps with long zero runs and occasional spikes
      if (i % 500) < 250 {
        arr[i] = 0UL
      } else {
        arr[i] = rng & ((1UL << ((i % 7) * 2 + 1)) - 1UL)
      }
    } else if variant == 1 {
      // Clustered telemetry deltas across 4..20 bit ranges
      let phase = (i / 48) % 5
      if phase == 0 {
        arr[i] = rng & 1UL
      } else if phase == 1 {
        arr[i] = rng & 15UL
      } else if phase == 2 {
        arr[i] = rng & 1023UL
      } else if phase == 3 {
        arr[i] = rng & 65535UL
      } else {
        arr[i] = rng & ((1UL << 42) - 1UL)
      }
    } else {
      // Mixed realistic docID gaps + outliers (< 2^60)
      if (rng & 31UL) == 0UL {
        arr[i] = rng & ((1UL << 55) - 1UL)
      } else {
        arr[i] = rng & 127UL
      }
    }
  }
  arr
}

pub fn benchmark() -> UInt64 {
  let mut h = 14695981039346656037UL

  for variant = 0; variant < 3; variant = variant + 1 {
    let input = make_corpus(2048, variant)
    let packed = simple8b_encode(input)
    h = fnv1a_u64(h, packed.length().to_uint64())

    for i = 0; i < packed.length(); i = i + 1 {
      h = fnv1a_u64(h, packed[i])
    }

    let unpacked = simple8b_decode(packed, input.length())
    if unpacked.length() != input.length() {
      return 0xDEAD0001UL
    }
    for i = 0; i < input.length(); i = i + 1 {
      if unpacked[i] != input[i] {
        return 0xDEAD0002UL
      }
      h = fnv1a_u64(h, unpacked[i])
    }
  }

  h
}
