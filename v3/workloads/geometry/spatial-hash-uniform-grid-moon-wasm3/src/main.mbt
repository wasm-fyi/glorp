fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn splitmix64(state : Ref[UInt64]) -> UInt64 {
  state.val = state.val + 0x9E3779B97F4A7C15UL
  let mut z = state.val
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL
  z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL
  z ^ (z >> 31)
}

fn rand_f64(state : Ref[UInt64], lo : Double, hi : Double) -> Double {
  let u = (splitmix64(state) >> 40).to_double() / 16777216.0
  lo + (hi - lo) * u
}

pub fn benchmark() -> UInt64 {
  let n = 1024
  let radius = 0.85
  let px = FixedArray::make(n, 0.0)
  let py = FixedArray::make(n, 0.0)
  let pz = FixedArray::make(n, 0.0)
  let vx = FixedArray::make(n, 0.0)
  let vy = FixedArray::make(n, 0.0)
  let vz = FixedArray::make(n, 0.0)

  let rng : Ref[UInt64] = { val: 0x5A17_981D_C0DE_1234UL }
  for i = 0; i < n; i = i + 1 {
    // 4 overlapping particle clusters for rich local neighborhoods
    let cluster = i & 3
    let cx = if (cluster & 1) == 0 { -1.2 } else { 1.2 }
    let cy = if (cluster & 2) == 0 { -1.0 } else { 1.0 }
    px[i] = cx + rand_f64(rng, -2.4, 2.4)
    py[i] = cy + rand_f64(rng, -2.4, 2.4)
    pz[i] = rand_f64(rng, -2.8, 2.8)
    vx[i] = rand_f64(rng, -0.15, 0.15)
    vy[i] = rand_f64(rng, -0.15, 0.15)
    vz[i] = rand_f64(rng, -0.15, 0.15)
  }

  let grid = SpatialHashGrid::new(n, radius)
  let mut hash = 14695981039346656037UL
  let mut total_neighbors = 0

  for step = 0; step < 5; step = step + 1 {
    grid.clear()
    for i = 0; i < n; i = i + 1 {
      grid.insert(i, px[i], py[i], pz[i])
    }

    for i = 0; i < n; i = i + 1 {
      let acc = grid.query_radius(i, px, py, pz, radius)
      total_neighbors = total_neighbors + acc.count

      // Cross-check first 24 particles on step 0 against brute-force O(N) check
      if step == 0 && i < 24 {
        let mut bf_count = 0
        let r2 = radius * radius
        for j = 0; j < n; j = j + 1 {
          if j != i {
            let dx = px[i] - px[j]
            let dy = py[i] - py[j]
            let dz = pz[i] - pz[j]
            if dx * dx + dy * dy + dz * dz <= r2 {
              bf_count = bf_count + 1
            }
          }
        }
        if bf_count != acc.count {
          return 0xBAD5A702UL
        }
      }

      // Integrate SPH-like repulsion velocity & position
      vx[i] = vx[i] * 0.94 + acc.fx * 0.015
      vy[i] = vy[i] * 0.94 + acc.fy * 0.015
      vz[i] = vz[i] * 0.94 + acc.fz * 0.015

      if (i & 7) == 0 {
        hash = fnv1a_u64(hash, acc.count.to_uint64())
        let qd = (acc.density * 4096.0).to_int().to_uint64()
        hash = fnv1a_u64(hash, qd)
      }
    }

    for i = 0; i < n; i = i + 1 {
      px[i] = px[i] + vx[i]
      py[i] = py[i] + vy[i]
      pz[i] = pz[i] + vz[i]
    }
  }

  hash = fnv1a_u64(hash, total_neighbors.to_uint64())
  hash
}
