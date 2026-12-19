fn fnv1a64_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn splitmix64(state : UInt64) -> (UInt64, UInt64) {
  let s = state + 0x9e3779b97f4a7c15UL
  let mut z = s
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  (s, z ^ (z >> 31))
}

fn stage_voronoi_192() -> (Bool, UInt64) {
  let w = 192
  let h = 192
  let num_seeds = 64
  let seed_xs : Array[Int] = []
  let seed_ys : Array[Int] = []
  let mut st = 0x13579BDF2468ACE0UL
  let used = FixedArray::make(w * h, false)
  while seed_xs.length() < num_seeds {
    let (s1, r1) = splitmix64(st)
    let (s2, r2) = splitmix64(s1)
    st = s2
    let x = 4 + (r1 % (w - 8).to_uint64()).to_int()
    let y = 4 + (r2 % (h - 8).to_uint64()).to_int()
    if !used[y * w + x] {
      used[y * w + x] = true
      seed_xs.push(x)
      seed_ys.push(y)
    }
  }

  let res = run_jfa(w, h, seed_xs, seed_ys, true)

  // Verify JFA accuracy on a 16x16 stratified sample against brute-force EDT
  let mut max_err2 = 0
  let mut sum_err2 = 0
  let mut samples = 0
  for sy = 6; sy < h; sy = sy + 12 {
    for sx = 6; sx < w; sx = sx + 12 {
      let mut exact_d2 = 0x3FFFFFFF
      for i = 0; i < num_seeds; i = i + 1 {
        let dx = sx - seed_xs[i]
        let dy = sy - seed_ys[i]
        let d2 = dx * dx + dy * dy
        if d2 < exact_d2 {
          exact_d2 = d2
        }
      }
      let jfa_d2 = res.dist2[sy * w + sx]
      let err2 = if jfa_d2 > exact_d2 { jfa_d2 - exact_d2 } else { 0 }
      if err2 > max_err2 {
        max_err2 = err2
      }
      sum_err2 = sum_err2 + err2
      samples = samples + 1
    }
  }

  if max_err2 > 64 || sum_err2 > samples * 4 {
    return (false, 0xDEAD0001UL)
  }

  let mut hash = 14695981039346656037UL
  hash = fnv1a64_u64(hash, max_err2.to_uint64())
  hash = fnv1a64_u64(hash, sum_err2.to_uint64())
  for i = 0; i < w * h; i = i + 17 {
    hash = fnv1a64_u64(hash, res.coords[i].reinterpret_as_uint().to_uint64())
    hash = fnv1a64_u64(hash, res.dist2[i].to_uint64())
  }
  (true, hash)
}

fn stage_csg_sdf_192() -> (Bool, UInt64) {
  let w = 192
  let h = 192
  let mask = FixedArray::make(w * h, 0)
  for y = 0; y < h; y = y + 1 {
    for x = 0; x < w; x = x + 1 {
      let fx = x.to_double()
      let fy = y.to_double()
      let d1 = (fx - 78.0) * (fx - 78.0) + (fy - 92.0) * (fy - 92.0)
      let d2 = (fx - 118.0) * (fx - 118.0) + (fy - 96.0) * (fy - 96.0)
      let hole = (fx - 95.0) * (fx - 95.0) + (fy - 92.0) * (fy - 92.0)
      let in_box = x >= 44 && x <= 148 && y >= 124 && y <= 156
      if ((d1 <= 2025.0 || d2 <= 1849.0 || in_box) && hole > 256.0) {
        mask[y * w + x] = 1
      }
    }
  }

  let (sdf, boundary_cnt, interior_cnt) = compute_sdf_from_mask(w, h, mask)
  if boundary_cnt < 200 || interior_cnt < 2000 {
    return (false, 0xDEAD0002UL)
  }

  let mut hash = 14695981039346656037UL
  hash = fnv1a64_u64(hash, boundary_cnt.to_uint64())
  hash = fnv1a64_u64(hash, interior_cnt.to_uint64())
  let mut neg_sum = 0L
  let mut pos_sum = 0L
  for i = 0; i < w * h; i = i + 1 {
    let q = (sdf[i] * 64.0).to_int64()
    if sdf[i] < 0.0 {
      neg_sum = neg_sum + q
    } else {
      pos_sum = pos_sum + q
    }
    if (i & 31) == 0 {
      hash = fnv1a64_u64(hash, q.reinterpret_as_uint64())
    }
  }
  hash = fnv1a64_u64(hash, neg_sum.reinterpret_as_uint64())
  hash = fnv1a64_u64(hash, pos_sum.reinterpret_as_uint64())
  (true, hash)
}

fn stage_voronoi_centroids_128() -> (Bool, UInt64) {
  let w = 128
  let h = 128
  let num_seeds = 48
  let seed_xs : Array[Int] = []
  let seed_ys : Array[Int] = []
  let mut st = 0xCAFE123456789ABCUL
  for i = 0; i < num_seeds; i = i + 1 {
    let (s1, r1) = splitmix64(st)
    let (s2, r2) = splitmix64(s1)
    st = s2
    let _ = i
    seed_xs.push(2 + (r1 % (w - 4).to_uint64()).to_int())
    seed_ys.push(2 + (r2 % (h - 4).to_uint64()).to_int())
  }

  let res = run_jfa(w, h, seed_xs, seed_ys, false)
  let mut hash = 14695981039346656037UL
  let mut total_dist_q = 0L
  for i = 0; i < w * h; i = i + 1 {
    total_dist_q = total_dist_q + res.dist2[i].to_int64()
    if (i % 19) == 0 {
      hash = fnv1a64_u64(hash, res.coords[i].reinterpret_as_uint().to_uint64())
    }
  }
  hash = fnv1a64_u64(hash, total_dist_q.reinterpret_as_uint64())
  (true, hash)
}

pub fn benchmark() -> UInt64 {
  let stages : FixedArray[() -> (Bool, UInt64)] = [
    stage_voronoi_192,
    stage_csg_sdf_192,
    stage_voronoi_centroids_128,
  ]
  let mut acc = 14695981039346656037UL
  for i = 0; i < stages.length(); i = i + 1 {
    let f = stages[i]
    let (ok, digest) = f()
    if !ok {
      return digest
    }
    acc = fnv1a64_u64(acc, digest)
  }
  acc
}
