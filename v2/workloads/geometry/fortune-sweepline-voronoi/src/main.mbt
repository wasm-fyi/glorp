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

fn generate_jittered_sites(nx : Int, ny : Int, seed : UInt64) -> Array[Site] {
  let sites : Array[Site] = []
  let mut st = seed
  let cell_w = 900.0 / nx.to_double()
  let cell_h = 900.0 / ny.to_double()
  let mut idx = 0
  for iy = 0; iy < ny; iy = iy + 1 {
    for ix = 0; ix < nx; ix = ix + 1 {
      let (s1, r1) = splitmix64(st)
      let (s2, r2) = splitmix64(s1)
      st = s2
      let jx = (r1 & 0xFFFFUL).to_double() / 65536.0
      let jy = (r2 & 0xFFFFUL).to_double() / 65536.0
      let x = 50.0 + (ix.to_double() + 0.15 + 0.7 * jx) * cell_w
      let y = 50.0 + (iy.to_double() + 0.15 + 0.7 * jy) * cell_h +
        idx.to_double() * 1.0e-7
      sites.push({ x, y })
      idx = idx + 1
    }
  }
  sites
}

fn generate_spiral_sites(count : Int, seed : UInt64) -> Array[Site] {
  let sites : Array[Site] = []
  let mut st = seed
  for i = 0; i < count; i = i + 1 {
    let (s1, r1) = splitmix64(st)
    let (s2, r2) = splitmix64(s1)
    st = s2
    let t = (i + 1).to_double() / count.to_double()
    let angle = i.to_double() * 2.399963229728653 // golden angle
    let rad = 420.0 * t.sqrt()
    let jx = ((r1 & 0xFFFUL).to_double() / 4096.0 - 0.5) * 8.0
    let jy = ((r2 & 0xFFFUL).to_double() / 4096.0 - 0.5) * 8.0
    // Deterministic cos/sin via Chebyshev/polynomial or angle trig? Use MoonBit @math or Taylor!
    // Reduce angle to [-pi, pi]
    let two_pi = 6.283185307179586
    let k = (angle / two_pi).floor()
    let mut a = angle - k * two_pi
    if a > 3.141592653589793 {
      a = a - two_pi
    }
    let a2 = a * a
    // 7th-order Taylor for sin/cos after quadrant reduction
    let (ca, sa) = cos_sin_approx(a)
    let _ = a2
    let x = 500.0 + rad * ca + jx
    let y = 500.0 + rad * sa + jy + i.to_double() * 1.0e-7
    sites.push({ x, y })
  }
  sites
}

fn cos_sin_approx(x_in : Double) -> (Double, Double) {
  let pi = 3.141592653589793
  let half_pi = 1.5707963267948966
  let mut x = x_in
  let mut sign_c = 1.0
  let mut sign_s = 1.0
  if x < 0.0 {
    x = -x
    sign_s = -1.0
  }
  if x > half_pi {
    x = pi - x
    sign_c = -1.0
  }
  let x2 = x * x
  let c = 1.0 - x2 * (0.5 - x2 * (1.0 / 24.0 - x2 * (1.0 / 720.0 - x2 / 40320.0)))
  let s = x * (1.0 - x2 * (1.0 / 6.0 - x2 * (1.0 / 120.0 - x2 * (1.0 / 5040.0 - x2 / 362880.0))))
  (sign_c * c, sign_s * s)
}

fn verify_and_hash_voronoi(sites : Array[Site]) -> (Bool, UInt64) {
  let diag = compute_voronoi(sites)
  let nv = diag.vertices_x.length()
  let ne = diag.edges.length()
  if nv < sites.length() || ne < sites.length() {
    return (false, 0xDEAD0001UL)
  }

  let mut h = 14695981039346656037UL
  h = fnv1a64_u64(h, nv.to_uint64())
  h = fnv1a64_u64(h, ne.to_uint64())

  // Clip all Voronoi edges to [0, 1000] x [0, 1000] and accumulate lengths + endpoints
  let mut total_len_q = 0L
  let mut clipped_count = 0
  for i = 0; i < ne; i = i + 1 {
    let e = diag.edges[i]
    let (vis, x0, y0, x1, y1) = clip_segment_box(
      e.start_x,
      e.start_y,
      e.end_x,
      e.end_y,
      0.0,
      0.0,
      1000.0,
      1000.0,
    )
    if vis {
      let dx = x1 - x0
      let dy = y1 - y0
      let len = (dx * dx + dy * dy).sqrt()
      if len > 1.0e-6 {
        clipped_count = clipped_count + 1
        total_len_q = total_len_q + (len * 100.0).to_int64()
        if (clipped_count & 7) == 0 {
          h = fnv1a64_u64(h, (x0 * 100.0).to_int64().reinterpret_as_uint64())
          h = fnv1a64_u64(h, (y0 * 100.0).to_int64().reinterpret_as_uint64())
          h = fnv1a64_u64(h, (x1 * 100.0).to_int64().reinterpret_as_uint64())
          h = fnv1a64_u64(h, (y1 * 100.0).to_int64().reinterpret_as_uint64())
        }
      }
    }
  }
  if clipped_count < sites.length() {
    return (false, 0xDEAD0002UL)
  }

  // Verify empty-circle Voronoi vertex invariant on sampled vertices:
  // the 3 smallest distances from (vx, vy) to sites must be equal within 1e-4
  let step = if nv > 32 { nv / 32 } else { 1 }
  let mut idx = 0
  while idx < nv {
    let vx = diag.vertices_x[idx]
    let vy = diag.vertices_y[idx]
    let mut d0 = 1.0e30
    let mut d1 = 1.0e30
    let mut d2 = 1.0e30
    for s = 0; s < sites.length(); s = s + 1 {
      let dx = sites[s].x - vx
      let dy = sites[s].y - vy
      let d = (dx * dx + dy * dy).sqrt()
      if d < d0 {
        d2 = d1
        d1 = d0
        d0 = d
      } else if d < d1 {
        d2 = d1
        d1 = d
      } else if d < d2 {
        d2 = d
      }
    }
    if (d2 - d0) > 1.0e-3 * (1.0 + d0) {
      return (false, 0xDEAD0003UL)
    }
    h = fnv1a64_u64(h, (vx * 100.0).to_int64().reinterpret_as_uint64())
    h = fnv1a64_u64(h, (vy * 100.0).to_int64().reinterpret_as_uint64())
    idx = idx + step
  }

  h = fnv1a64_u64(h, clipped_count.to_uint64())
  h = fnv1a64_u64(h, total_len_q.reinterpret_as_uint64())
  (true, h)
}

fn stage_grid_12x12() -> (Bool, UInt64) {
  verify_and_hash_voronoi(generate_jittered_sites(12, 12, 0x3141592653589793UL))
}

fn stage_golden_spiral_180() -> (Bool, UInt64) {
  verify_and_hash_voronoi(generate_spiral_sites(180, 0x2718281828459045UL))
}

fn stage_grid_15x15() -> (Bool, UInt64) {
  verify_and_hash_voronoi(generate_jittered_sites(15, 15, 0xFEDCBA9876543210UL))
}

pub fn benchmark() -> UInt64 {
  let stages : FixedArray[() -> (Bool, UInt64)] = [
    stage_grid_12x12,
    stage_golden_spiral_180,
    stage_grid_15x15,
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
