pub struct JdEigenResult {
  evals : FixedArray[Double]
  evecs : FixedArray[FixedArray[Double]]
  res_norms : FixedArray[Double]
  outer_iters : Int
  inner_gmres_steps : Int
  restarts : Int
  converged_count : Int
}

fn expand_subspace(
  a : CsrMatrix,
  v : FixedArray[FixedArray[Double]],
  av : FixedArray[FixedArray[Double]],
  m : Int,
  vec : FixedArray[Double],
  locked : FixedArray[FixedArray[Double]],
  num_locked : Int
) -> Int {
  let n = a.n
  copy_vec(vec, v[m], n)
  orthogonalize_against(v[m], locked, num_locked, n)
  orthogonalize_against(v[m], v, m, n)
  let nrm = norm2_vec(v[m], n)
  if nrm <= 1.0e-12 {
    return m
  }
  scale_copy_vec(1.0 / nrm, v[m], v[m], n)
  spmv(a, v[m], av[m])
  m + 1
}

/// Computes `k_want` interior eigenpairs of symmetric CSR matrix `a` closest to `tau`
/// using Jacobi-Davidson with Harmonic Rayleigh-Ritz extraction, thick restarts, and locking.
pub fn solve_jacobi_davidson(
  a : CsrMatrix,
  tau : Double,
  k_want : Int,
  m_min : Int,
  m_max : Int,
  inner_m : Int,
  max_outer_iters : Int,
  tol : Double
) -> JdEigenResult {
  let n = a.n
  let evals = FixedArray::make(k_want, 0.0)
  let res_norms = FixedArray::make(k_want, 0.0)
  let locked = FixedArray::makei(k_want, fn(_i) { FixedArray::make(n, 0.0) })

  let v = FixedArray::makei(m_max + 1, fn(_i) { FixedArray::make(n, 0.0) })
  let av = FixedArray::makei(m_max + 1, fn(_i) { FixedArray::make(n, 0.0) })
  let u = FixedArray::make(n, 0.0)
  let au = FixedArray::make(n, 0.0)
  let r = FixedArray::make(n, 0.0)
  let t_corr = FixedArray::make(n, 0.0)
  let v_keep = FixedArray::makei(m_min + 2, fn(_i) { FixedArray::make(n, 0.0) })

  // Deterministic seed vector
  let seed = FixedArray::make(n, 0.0)
  for i = 0; i < n; i = i + 1 {
    seed[i] = 1.0 + 0.45 * ((i * 17 + 5) % 23).to_double() / 23.0 - 0.22
  }

  let mut num_locked = 0
  let mut m = expand_subspace(a, v, av, 0, seed, locked, 0)
  let mut outer_iters = 0
  let mut inner_steps = 0
  let mut restarts = 0

  while num_locked < k_want && outer_iters < max_outer_iters {
    if m == 0 {
      // Refill subspace with orthogonal deterministic probe
      for i = 0; i < n; i = i + 1 {
        seed[i] = ((i * 31 + outer_iters * 13 + 7) % 29).to_double() / 29.0 - 0.48
      }
      m = expand_subspace(a, v, av, 0, seed, locked, num_locked)
      if m == 0 {
        break
      }
    }

    let ritz = extract_harmonic_ritz(v, av, m, n, tau)

    // Pick Ritz vector closest to tau (`order[0]`)
    let best_idx = ritz.order[0]
    let theta = ritz.evals[best_idx]
    zero_vec(u, n)
    zero_vec(au, n)
    let col_off = best_idx * m
    for j = 0; j < m; j = j + 1 {
      let c = ritz.evecs[col_off + j]
      axpy_vec(c, v[j], u, n)
      axpy_vec(c, av[j], au, n)
    }

    // Re-normalize u and recompute A*u for exact residual
    orthogonalize_against(u, locked, num_locked, n)
    let unrm = norm2_vec(u, n)
    if unrm <= 1.0e-14 {
      m = 0
      continue
    }
    scale_copy_vec(1.0 / unrm, u, u, n)
    spmv(a, u, au)
    let rayleigh = dot_vec(u, au, n)

    for i = 0; i < n; i = i + 1 {
      r[i] = au[i] - rayleigh * u[i]
    }
    let rnorm = norm2_vec(r, n)
    if num_locked < k_want {
      res_norms[num_locked] = rnorm
    }

    if rnorm <= tol {
      // Lock converged eigenpair
      copy_vec(u, locked[num_locked], n)
      evals[num_locked] = rayleigh
      res_norms[num_locked] = rnorm
      num_locked = num_locked + 1

      // Deflate remaining Ritz vectors (excluding best_idx) to keep search subspace warm!
      let mut new_m = 0
      let keep_target = if m - 1 < m_min { m - 1 } else { m_min }
      for rk = 1; rk < m && new_m < keep_target; rk = rk + 1 {
        let idx = ritz.order[rk]
        let off = idx * m
        zero_vec(v_keep[new_m], n)
        for j = 0; j < m; j = j + 1 {
          axpy_vec(ritz.evecs[off + j], v[j], v_keep[new_m], n)
        }
        new_m = new_m + 1
      }
      m = 0
      for k = 0; k < new_m; k = k + 1 {
        m = expand_subspace(a, v, av, m, v_keep[k], locked, num_locked)
      }
      continue
    }

    // Thick-restart subspace if full
    if m >= m_max {
      restarts = restarts + 1
      let keep_target = if m < m_min { m } else { m_min }
      for rk = 0; rk < keep_target; rk = rk + 1 {
        let idx = ritz.order[rk]
        let off = idx * m
        zero_vec(v_keep[rk], n)
        for j = 0; j < m; j = j + 1 {
          axpy_vec(ritz.evecs[off + j], v[j], v_keep[rk], n)
        }
      }
      m = 0
      for rk = 0; rk < keep_target; rk = rk + 1 {
        m = expand_subspace(a, v, av, m, v_keep[rk], locked, num_locked)
      }
    }

    outer_iters = outer_iters + 1
    let steps = solve_correction_gmres(
      a,
      rayleigh,
      u,
      r,
      locked,
      num_locked,
      inner_m,
      t_corr
    )
    inner_steps = inner_steps + steps

    let prev_m = m
    m = expand_subspace(a, v, av, m, t_corr, locked, num_locked)
    if m == prev_m {
      // Fallback expansion with residual direction if correction collapsed
      m = expand_subspace(a, v, av, m, r, locked, num_locked)
    }
    let _ = theta
  }

  {
    evals,
    evecs: locked,
    res_norms,
    outer_iters,
    inner_gmres_steps: inner_steps,
    restarts,
    converged_count: num_locked,
  }
}
