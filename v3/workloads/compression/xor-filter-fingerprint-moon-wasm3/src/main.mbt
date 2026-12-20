fn fnv1a_u32(h : UInt, v : UInt) -> UInt {
  let mut x = h
  x = (x ^ (v & 0xFFU)) * 16777619U
  x = (x ^ ((v >> 8) & 0xFFU)) * 16777619U
  x = (x ^ ((v >> 16) & 0xFFU)) * 16777619U
  x = (x ^ ((v >> 24) & 0xFFU)) * 16777619U
  x
}

fn verify_kat() -> Bool {
  let keys = FixedArray::make(16, 0UL)
  for i = 0; i < 16; i = i + 1 {
    keys[i] = (i.to_uint64() + 1UL) * 0x9E3779B97F4A7C15UL
  }
  let (filter, ok) = build_xor8(keys, 16)
  if !ok {
    return false
  }
  for i = 0; i < 16; i = i + 1 {
    if !xor8_contains(filter, keys[i]) {
      return false
    }
  }
  true
}

pub fn benchmark() -> UInt {
  if !verify_kat() {
    return 0xDEAD0001U
  }

  let mut hash = 2166136261U
  let sizes = [512, 2048, 4096]

  for s_idx = 0; s_idx < 3; s_idx = s_idx + 1 {
    let n = sizes[s_idx]
    let keys = FixedArray::make(n, 0UL)
    let mut k_state = 0xCAFEBABE00000001UL + s_idx.to_uint64() * 0x1111111111111111UL
    for i = 0; i < n; i = i + 1 {
      k_state = splitmix64(k_state)
      // Ensure odd keys so probe keys (even) are strictly disjoint
      keys[i] = k_state | 1UL
    }

    let (filter, ok) = build_xor8(keys, n)
    if !ok {
      return 0xDEAD0010U + s_idx.reinterpret_as_uint()
    }

    // Verify 0 false negatives across all inserted keys
    for i = 0; i < n; i = i + 1 {
      if !xor8_contains(filter, keys[i]) {
        return 0xDEAD0020U + s_idx.reinterpret_as_uint()
      }
    }

    // Probe 8192 strictly disjoint keys (LSB = 0) and measure false positive rate (~1/256)
    let mut fp_count = 0
    let mut p_state = 0x2468ACE113579BDFUL + s_idx.to_uint64()
    for i = 0; i < 8192; i = i + 1 {
      p_state = splitmix64(p_state)
      let probe = p_state & 0xFFFFFFFFFFFFFFFEUL
      if xor8_contains(filter, probe) {
        fp_count = fp_count + 1
      }
    }
    if fp_count > 96 {
      return 0xDEAD0030U + s_idx.reinterpret_as_uint()
    }

    hash = fnv1a_u32(hash, filter.capacity.reinterpret_as_uint())
    hash = fnv1a_u32(hash, fp_count.reinterpret_as_uint())
    hash = fnv1a_u32(hash, (filter.seed & 0xFFFFFFFFUL).to_uint())
    let w_len = filter.packed_words.length()
    for w = 0; w < w_len; w = w + 1 {
      hash = fnv1a_u32(hash, filter.packed_words[w])
    }
  }

  hash
}
