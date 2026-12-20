// Cuppen Divide-and-Conquer Tridiagonal Eigensolver - Benchmark Entrypoint

fn hash_mix(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 29)
}

fn quantize_f64(x : Double, scale : Double) -> UInt64 {
  let scaled = x * scale
  let clamped = if scaled > 1.0e15 {
    1.0e15
  } else if scaled < -1.0e15 {
    -1.0e15
  } else {
    scaled
  }
  clamped.round().to_int64().reinterpret_as_uint64()
}

pub fn benchmark() -> UInt64 {
  let sizes = [32, 48, 64, 80]
  let mut h : UInt64 = 0xCBF29CE484222325UL

  for idx = 0; idx < sizes.length(); idx = idx + 1 {
    let n = sizes[idx]
    let mat = build_tridiag_system(n, idx, 0x9E3779B97F4A7C15UL ^ (idx.to_uint64() << 12))
    let res = solve_cuppen_dac(mat)
    let metrics = verify_eigensystem(mat, res)

    h = hash_mix(h, n.to_uint64())
    h = hash_mix(h, metrics.total_deflated.to_uint64())
    h = hash_mix(h, metrics.total_sec_iters.to_uint64())
    h = hash_mix(h, metrics.tree_digest)
    h = hash_mix(h, quantize_f64(metrics.rel_residual, 1.0e12))
    h = hash_mix(h, quantize_f64(metrics.ortho_error, 1.0e12))

    for i = 0; i < n; i = i + 1 {
      h = hash_mix(h, quantize_f64(res.evals[i], 1.0e8))
      // Sample diagonal and anti-diagonal of Q (up to sign convention) via squared entries
      let q_diag = res.q[i * n + i]
      let q_anti = res.q[i * n + (n - 1 - i)]
      h = hash_mix(h, quantize_f64(q_diag * q_diag + 2.0 * q_anti * q_anti, 1.0e8))
    }
  }

  h
}
