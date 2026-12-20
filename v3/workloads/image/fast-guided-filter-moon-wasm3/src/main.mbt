fn fnv1a64(h_in : UInt64, v_in : UInt64) -> UInt64 {
  let mut h = h_in
  let mut v = v_in
  for _i = 0; _i < 8; _i = _i + 1 {
    h = (h ^ (v & 0xFFUL)) * 1099511628211UL
    v = v >> 8
  }
  h
}

fn splitmix64(state : UInt64) -> UInt64 {
  let mut z = state + 0x9E3779B97F4A7C15UL
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL
  z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL
  z ^ (z >> 31)
}

fn synthesize_pair(
  w : Int,
  h : Int,
  seed : UInt64
) -> (FixedArray[Double], FixedArray[Double]) {
  let n = w * h
  let guide = FixedArray::make(n, 0.0)
  let noisy = FixedArray::make(n, 0.0)
  let mut rng = seed

  for y = 0; y < h; y = y + 1 {
    let fy = y.to_double() / h.to_double()
    for x = 0; x < w; x = x + 1 {
      let fx = x.to_double() / w.to_double()
      // Smooth sky + sharp building silhouette + circular sun disc
      let mut g = 0.2 + 0.35 * fy
      if x >= 20 && x < 54 && y >= 28 && y < 86 {
        g = 0.82 - 0.1 * fx
      }
      if x >= 58 && x < 84 && y >= 42 && y < 86 {
        g = 0.15 + 0.05 * fy
      }
      let dx = x.to_double() - 70.0
      let dy = y.to_double() - 22.0
      if dx * dx + dy * dy < 121.0 {
        g = 0.94
      }
      guide[y * w + x] = g

      // Add zero-mean noise to filtering input
      let mut u = 0.0
      for _k = 0; _k < 4; _k = _k + 1 {
        rng = splitmix64(rng)
        u = u + (rng & 0xFFFFUL).to_double() / 65536.0
      }
      let noise = (u - 2.0) * 0.11
      let p = g + noise
      noisy[y * w + x] = if p < 0.0 { 0.0 } else if p > 1.0 { 1.0 } else { p }
    }
  }
  (guide, noisy)
}

fn mse(a : FixedArray[Double], b : FixedArray[Double], n : Int) -> Double {
  let mut acc = 0.0
  for i = 0; i < n; i = i + 1 {
    let d = a[i] - b[i]
    acc = acc + d * d
  }
  acc / n.to_double()
}

fn mae(a : FixedArray[Double], b : FixedArray[Double], n : Int) -> Double {
  let mut acc = 0.0
  for i = 0; i < n; i = i + 1 {
    acc = acc + (a[i] - b[i]).abs()
  }
  acc / n.to_double()
}

pub fn benchmark() -> UInt64 {
  let w = 96
  let h = 96
  let n = w * h
  let mut hash = 14695981039346656037UL

  let seeds : FixedArray[UInt64] = [0x9E3779B97F4A7C15UL, 0x243F6A8885A308D3UL]
  for pass = 0; pass < 2; pass = pass + 1 {
    let (guide, noisy) = synthesize_pair(w, h, seeds[pass])
    let mse_noisy = mse(guide, noisy, n)

    // Full-resolution Guided Filter (s = 1) vs Fast Guided Filter (s = 2 and s = 3)
    let q_full = fast_guided_filter(guide, noisy, w, h, 6, 0.015, 1)
    let q_fast2 = fast_guided_filter(guide, noisy, w, h, 6, 0.015, 2)
    let q_fast3 = fast_guided_filter(guide, noisy, w, h, 6, 0.015, 3)

    let mse_full = mse(guide, q_full, n)
    let mse_fast2 = mse(guide, q_fast2, n)
    let diff_fast2 = mae(q_full, q_fast2, n)

    // Fast Guided Filter must denoise dramatically and match full-res closely
    if mse_full >= mse_noisy * 0.4 || mse_fast2 >= mse_noisy * 0.5 {
      return 0xDEAD0001UL | pass.to_uint64()
    }
    if diff_fast2 > 0.03 {
      return 0xDEAD0002UL | pass.to_uint64()
    }

    // Detail enhancement pass: boost = guide + 1.5 * (guide - smooth)
    let smooth_g = fast_guided_filter(guide, guide, w, h, 6, 0.02, 2)
    for i = 0; i < n; i = i + 1 {
      let q2 = (q_fast2[i] * 4096.0 + 0.5).to_int().to_uint64()
      let q3 = (q_fast3[i] * 4096.0 + 0.5).to_int().to_uint64()
      let detail = guide[i] + 1.5 * (guide[i] - smooth_g[i])
      let dc = if detail < 0.0 { 0.0 } else if detail > 1.0 { 1.0 } else { detail }
      let qd = (dc * 4096.0 + 0.5).to_int().to_uint64()
      hash = fnv1a64(hash, q2 ^ (q3 << 16) ^ (qd << 32))
    }
    hash = fnv1a64(hash, (diff_fast2 * 100000.0).to_int().to_uint64())
  }

  hash
}
