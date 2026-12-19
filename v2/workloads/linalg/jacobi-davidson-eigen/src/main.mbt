fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h
  let mut w = v
  for _i = 0; _i < 8; _i = _i + 1 {
    x = (x ^ (w & 0xFFUL)) * 1099511628211UL
    w = w >> 8
  }
  x
}

fn quantize_f64(x : Double, scale : Double) -> UInt64 {
  let s = x * scale
  let rounded = if s >= 0.0 { (s + 0.5).to_int64() } else { (s - 0.5).to_int64() }
  rounded.reinterpret_as_uint64()
}

fn run_jd_case(
  a : CsrMatrix,
  tau : Double,
  k_want : Int,
  tol : Double,
  hash_in : UInt64,
  tag : UInt64
) -> (UInt64, UInt64) {
  let res = solve_jacobi_davidson(a, tau, k_want, 12, 28, 24, 500, tol)
  if res.converged_count != k_want {
    return (0UL, 0xDEAD0000UL | tag)
  }

  let n = a.n
  let ax = FixedArray::make(n, 0.0)

  // Verify true eigenpair residuals and mutual orthogonality
  for i = 0; i < k_want; i = i + 1 {
    spmv(a, res.evecs[i], ax)
    let lam = res.evals[i]
    let mut r2 = 0.0
    for r = 0; r < n; r = r + 1 {
      let d = ax[r] - lam * res.evecs[i][r]
      r2 = r2 + d * d
    }
    if r2.sqrt() > tol * 10.0 {
      return (0UL, 0xDEAD1000UL | (tag << 8) | i.to_uint64())
    }
    for j = i + 1; j < k_want; j = j + 1 {
      let ov = abs_f64(dot_vec(res.evecs[i], res.evecs[j], n))
      if ov > 1.0e-8 {
        return (0UL, 0xDEAD2000UL | (tag << 8) | i.to_uint64())
      }
    }
  }

  // Sort eigenvalues ascending so checksum is order-independent across restart paths
  let order = FixedArray::make(k_want, 0)
  for i = 0; i < k_want; i = i + 1 {
    order[i] = i
  }
  for i = 1; i < k_want; i = i + 1 {
    let key = order[i]
    let mut j = i - 1
    while j >= 0 && res.evals[order[j]] > res.evals[key] {
      order[j + 1] = order[j]
      j = j - 1
    }
    order[j + 1] = key
  }

  let mut h = hash_in
  h = fnv1a_u64(h, n.to_uint64())
  h = fnv1a_u64(h, res.outer_iters.to_uint64())
  h = fnv1a_u64(h, res.inner_gmres_steps.to_uint64())
  h = fnv1a_u64(h, res.restarts.to_uint64())
  for k = 0; k < k_want; k = k + 1 {
    let idx = order[k]
    h = fnv1a_u64(h, quantize_f64(res.evals[idx], 1.0e8))
    // Canonical sign via largest-magnitude component so eigenvector hash is sign-invariant
    let vec = res.evecs[idx]
    let mut max_i = 0
    let mut max_v = abs_f64(vec[0])
    for r = 1; r < n; r = r + 1 {
      let av = abs_f64(vec[r])
      if av > max_v {
        max_v = av
        max_i = r
      }
    }
    let sign = if vec[max_i] < 0.0 { -1.0 } else { 1.0 }
    for r = 0; r < n; r = r + 1 {
      h = fnv1a_u64(h, quantize_f64(sign * vec[r], 1.0e6))
    }
  }

  (h, 0UL)
}

pub fn benchmark() -> UInt64 {
  let mut h = 14695981039346656037UL

  // 1. Known-answer verification: 6x6 2D Schrodinger grid (N=36), 3 interior eigenpairs near tau=3.65
  let a1 = build_schrodinger_2d(6, 6, 1.0, 0.85, 2.2)
  let (h1, err1) = run_jd_case(a1, 3.65, 3, 1.0e-8, h, 1UL)
  if err1 != 0UL {
    return err1
  }
  h = h1

  // 2. Heavy Case A: 16x16 anisotropic 2D Schrodinger operator (N=256), 4 interior eigenpairs near tau=2.15
  let a2 = build_schrodinger_2d(16, 16, 1.15, 0.78, 3.4)
  let (h2, err2) = run_jd_case(a2, 2.15, 4, 1.0e-7, h, 2UL)
  if err2 != 0UL {
    return err2
  }
  h = h2

  // 3. Heavy Case B: 12x12 9-point coupled stiffness + graded potential (N=144), 4 interior eigenpairs near tau=3.15
  let a3 = build_nine_point_2d(12, 12, 3.85)
  let (h3, err3) = run_jd_case(a3, 3.15, 4, 1.0e-7, h, 3UL)
  if err3 != 0UL {
    return err3
  }
  h3
}
