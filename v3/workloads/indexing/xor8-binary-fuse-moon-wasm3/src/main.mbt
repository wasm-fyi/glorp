fn fnv1a_u32(h : UInt, v : UInt) -> UInt {
  let mut x = h
  x = (x ^ (v & 0xFFU)) * 16777619U
  x = (x ^ ((v >> 8) & 0xFFU)) * 16777619U
  x = (x ^ ((v >> 16) & 0xFFU)) * 16777619U
  x = (x ^ ((v >> 24) & 0xFFU)) * 16777619U
  x
}

fn verify_kat() -> Bool {
  let keys = FixedArray::make(32, 0UL)
  for i = 0; i < 32; i = i + 1 {
    keys[i] = (i.to_uint64() + 1UL) * 0x9E3779B97F4A7C15UL
  }
  for arity_idx = 0; arity_idx < 2; arity_idx = arity_idx + 1 {
    let arity = if arity_idx == 0 { 3 } else { 4 }
    let (f, ok) = build_binary_fuse8(keys, 32, arity)
    if !ok {
      return false
    }
    for i = 0; i < 32; i = i + 1 {
      if !fuse8_contains(f, keys[i]) {
        return false
      }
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
  let arities = [3, 4]

  for a_idx = 0; a_idx < 2; a_idx = a_idx + 1 {
    let arity = arities[a_idx]
    for s_idx = 0; s_idx < 3; s_idx = s_idx + 1 {
      let n = sizes[s_idx]
      let keys = FixedArray::make(n, 0UL)
      let mut k_state = 0xCAFEBABE00000001UL +
        s_idx.to_uint64() * 0x1111111111111111UL +
        a_idx.to_uint64() * 0x2222222222222222UL
      for i = 0; i < n; i = i + 1 {
        k_state = splitmix64(k_state)
        // Odd keys (LSB=1) so even probe keys are strictly disjoint.
        keys[i] = k_state | 1UL
      }

      let (filter, ok) = build_binary_fuse8(keys, n, arity)
      if !ok {
        return 0xDEAD0010U + (a_idx * 4 + s_idx).reinterpret_as_uint()
      }

      // Verify 0 false negatives across all inserted keys.
      for i = 0; i < n; i = i + 1 {
        if !fuse8_contains(filter, keys[i]) {
          return 0xDEAD0020U + (a_idx * 4 + s_idx).reinterpret_as_uint()
        }
      }

      // Probe 8192 strictly disjoint keys (LSB=0) and verify ~1/256 FP rate.
      let mut fp_count = 0
      let mut p_state = 0x13579BDF2468ACE0UL + s_idx.to_uint64()
      for i = 0; i < 8192; i = i + 1 {
        p_state = splitmix64(p_state)
        let probe = p_state & 0xFFFFFFFFFFFFFFFEUL
        if fuse8_contains(filter, probe) {
          fp_count = fp_count + 1
        }
      }
      if fp_count > 96 {
        return 0xDEAD0030U + (a_idx * 4 + s_idx).reinterpret_as_uint()
      }

      hash = fnv1a_u32(hash, filter.capacity.reinterpret_as_uint())
      hash = fnv1a_u32(hash, filter.segment_length.reinterpret_as_uint())
      hash = fnv1a_u32(hash, fp_count.reinterpret_as_uint())
      hash = fnv1a_u32(hash, (filter.seed & 0xFFFFFFFFUL).to_uint())
      for k = 0; k < filter.capacity; k = k + 8 {
        hash = fnv1a_u32(hash, filter.fingerprints[k])
      }
    }
  }

  hash
}
