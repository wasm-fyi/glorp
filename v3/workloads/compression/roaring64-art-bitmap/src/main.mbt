// ============================================================================
// Benchmark Suite: 64-bit Roaring Bitmap over WasmGC Adaptive Radix Tree
// ============================================================================

fn splitmix(state : Ref[UInt64]) -> UInt64 {
  state.val = state.val + 0x9e3779b97f4a7c15UL
  let mut z = state.val
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn build_dataset_a() -> (Roaring64, Array[UInt64]) {
  let bm = Roaring64::new()
  let samples : Array[UInt64] = []
  let rng : Ref[UInt64] = { val: 0x1122334455667788UL }

  // 1. Sparse 64-bit prefixes triggering ART Node4 -> Node16 -> Node48 -> Node256
  for p = 0; p < 70; p = p + 1 {
    let hi = (0x0001_0000_0000UL + p.to_uint64() * 0x0000_0101_0003UL) << 16
    for k = 0; k < 24; k = k + 1 {
      let low = (splitmix(rng) & 0xffffUL)
      let v = hi | low
      bm.insert(v)
      if k == 0 {
        samples.push(v)
      }
    }
  }

  // 2. Dense prefix triggering Array -> Bitset promotion (> 4096 elements)
  let dense_hi = 0x0042_cafe_0001_0000UL
  for i = 0; i < 4600; i = i + 1 {
    let low = (i * 11) & 0xffff
    let v = dense_hi | low.to_uint64()
    bm.insert(v)
    if (i & 511) == 0 {
      samples.push(v)
    }
  }

  // 3. Contiguous run cluster triggering RunContainer on optimize()
  let run_hi = 0x0042_cafe_0002_0000UL
  for i = 100; i < 1800; i = i + 1 {
    bm.insert(run_hi | i.to_uint64())
  }
  bm.remove(run_hi | 999UL)
  samples.push(run_hi | 500UL)

  bm.optimize()
  (bm, samples)
}

fn build_dataset_b() -> Roaring64 {
  let bm = Roaring64::new()
  let rng : Ref[UInt64] = { val: 0xfeedfacecafebeefUL }

  // Overlapping prefixes with A + distinct prefixes
  for p = 20; p < 90; p = p + 1 {
    let hi = (0x0001_0000_0000UL + p.to_uint64() * 0x0000_0101_0003UL) << 16
    for _k = 0; _k < 18; _k = _k + 1 {
      bm.insert(hi | (splitmix(rng) & 0xffffUL))
    }
  }

  // Overlapping dense + run prefixes
  let dense_hi = 0x0042_cafe_0001_0000UL
  for i = 0; i < 4600; i = i + 1 {
    if (i & 1) == 0 {
      bm.insert(dense_hi | ((i * 11) & 0xffff).to_uint64())
    }
  }
  let run_hi = 0x0042_cafe_0002_0000UL
  for i = 900; i < 2500; i = i + 1 {
    bm.insert(run_hi | i.to_uint64())
  }
  bm.optimize()
  bm
}

pub fn benchmark() -> UInt64 {
  let (a, samples) = build_dataset_a()
  let b = build_dataset_b()

  let u = a.union(b)
  let inter = a.intersect(b)
  let diff = a.difference(b)

  let ca = a.cardinality()
  let cb = b.cardinality()
  let cu = u.cardinality()
  let ci = inter.cardinality()
  let cd = diff.cardinality()

  // Set-algebra cardinality invariants
  if cu + ci != ca + cb {
    return 0xBAD00001UL
  }
  if cd + ci != ca {
    return 0xBAD00002UL
  }

  let mut h = 14695981039346656037UL
  h = fnv1a_u64(h, ca)
  h = fnv1a_u64(h, cb)
  h = fnv1a_u64(h, cu)
  h = fnv1a_u64(h, ci)
  h = fnv1a_u64(h, cd)

  // Verify contains + rank64 + select64 round-trip on sampled elements
  for i = 0; i < samples.length(); i = i + 1 {
    let x = samples[i]
    if !a.contains(x) {
      return 0xBAD00003UL | i.to_uint64()
    }
    let rk = a.rank64(x)
    if rk == 0UL {
      return 0xBAD00004UL | i.to_uint64()
    }
    match a.select64(rk - 1UL) {
      None => return 0xBAD00005UL | i.to_uint64()
      Some(got) => {
        if got != x {
          return 0xBAD00006UL | i.to_uint64()
        }
        h = fnv1a_u64(h, rk ^ got)
      }
    }
  }

  // Fingerprint container summary across union & intersection
  let u_entries : Array[(Bytes, Container)] = []
  art_collect(u.root, u_entries)
  for i = 0; i < u_entries.length(); i = i + 1 {
    let (k, c) = u_entries[i]
    h = fnv1a_u64(h, bytes_to_hi48(k))
    h = fnv1a_u64(h, c.cardinality().to_uint64())
  }
  h
}
