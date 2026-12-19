// ============================================================================
// Sparse Triangular Solves, Iterative Refinement & Hager-Higham 1-Norm Cond Est
// ============================================================================

/// Solves A * x = b using precomputed LU factors P * (A * Q) = L * U.
pub fn lu_solve(factors : LuFactors, b : Array[Double]) -> Array[Double] {
  let n = factors.n
  // 1. Apply row permutation: y = P * b
  let y = Array::make(n, 0.0)
  for k = 0; k < n; k = k + 1 {
    y[k] = b[factors.p[k]]
  }

  // 2. Forward substitution: L * y_new = y (L has implicit unit diagonal)
  for k = 0; k < n; k = k + 1 {
    let yk = y[k]
    if yk != 0.0 {
      let l_idx = factors.l_cols[k].indices
      let l_val = factors.l_cols[k].values
      for p = 0; p < l_idx.length(); p = p + 1 {
        let r = l_idx[p]
        y[r] = y[r] - l_val[p] * yk
      }
    }
  }

  // 3. Backward substitution: U * z = y (diagonal U[k, k] is last entry of u_cols[k])
  let z = Array::make(n, 0.0)
  for k = n - 1; k >= 0; k = k - 1 {
    let u_idx = factors.u_cols[k].indices
    let u_val = factors.u_cols[k].values
    let last = u_idx.length() - 1
    let diag = u_val[last]
    let zk = y[k] / diag
    z[k] = zk
    if zk != 0.0 {
      for p = 0; p < last; p = p + 1 {
        let r = u_idx[p]
        y[r] = y[r] - u_val[p] * zk
      }
    }
  }

  // 4. Apply column permutation: x = Q * z
  let x = Array::make(n, 0.0)
  for k = 0; k < n; k = k + 1 {
    x[factors.q[k]] = z[k]
  }
  x
}

/// Solves A^T * x = b using precomputed LU factors Q^T * A^T * P^T = U^T * L^T.
pub fn lu_solve_transpose(
  factors : LuFactors,
  b : Array[Double],
) -> Array[Double] {
  let n = factors.n
  // 1. w = Q^T * b
  let w = Array::make(n, 0.0)
  for k = 0; k < n; k = k + 1 {
    w[k] = b[factors.q[k]]
  }

  // 2. Forward solve U^T * u = w
  let u = Array::make(n, 0.0)
  for k = 0; k < n; k = k + 1 {
    let u_idx = factors.u_cols[k].indices
    let u_val = factors.u_cols[k].values
    let last = u_idx.length() - 1
    let mut s = w[k]
    for p = 0; p < last; p = p + 1 {
      s = s - u_val[p] * u[u_idx[p]]
    }
    u[k] = s / u_val[last]
  }

  // 3. Backward solve L^T * v = u
  let v = Array::make(n, 0.0)
  for k = n - 1; k >= 0; k = k - 1 {
    let l_idx = factors.l_cols[k].indices
    let l_val = factors.l_cols[k].values
    let mut s = u[k]
    for p = 0; p < l_idx.length(); p = p + 1 {
      s = s - l_val[p] * v[l_idx[p]]
    }
    v[k] = s
  }

  // 4. x = P^T * v
  let x = Array::make(n, 0.0)
  for k = 0; k < n; k = k + 1 {
    x[factors.p[k]] = v[k]
  }
  x
}

pub fn vec_inf_norm(v : Array[Double]) -> Double {
  let mut best = 0.0
  for i = 0; i < v.length(); i = i + 1 {
    let av = abs_f64(v[i])
    if av > best {
      best = av
    }
  }
  best
}

pub fn vec_one_norm(v : Array[Double]) -> Double {
  let mut s = 0.0
  for i = 0; i < v.length(); i = i + 1 {
    s = s + abs_f64(v[i])
  }
  s
}

pub struct SolveReport {
  x : Array[Double]
  backward_err : Double
  refinement_steps : Int
  cond1_est : Double
}

/// Solves A * x = b with iterative refinement and computes backward error
/// ||b - A*x||_inf / (||A||_inf * ||x||_inf + ||b||_inf).
pub fn solve_and_refine(
  a : CscMatrix,
  factors : LuFactors,
  b : Array[Double],
  max_refine : Int,
) -> SolveReport {
  let n = a.ncols
  let x = lu_solve(factors, b)
  let a_norm = a.inf_norm()
  let b_norm = vec_inf_norm(b)

  let mut steps = 0
  let mut berr = 1.0
  for step = 0; step <= max_refine; step = step + 1 {
    let ax = a.spmv(x)
    let r = Array::make(n, 0.0)
    for i = 0; i < n; i = i + 1 {
      r[i] = b[i] - ax[i]
    }
    let r_norm = vec_inf_norm(r)
    let x_norm = vec_inf_norm(x)
    berr = r_norm / (a_norm * x_norm + b_norm + 1.0e-30)
    if step == max_refine || berr < 1.0e-14 {
      break
    }
    let dx = lu_solve(factors, r)
    for i = 0; i < n; i = i + 1 {
      x[i] = x[i] + dx[i]
    }
    steps = steps + 1
  }

  let cond1 = estimate_cond1(a, factors)
  { x, backward_err: berr, refinement_steps: steps, cond1_est: cond1 }
}

/// Hager-Higham 1-norm condition number estimator: kappa_1(A) = ||A||_1 * ||A^{-1}||_1.
pub fn estimate_cond1(a : CscMatrix, factors : LuFactors) -> Double {
  let n = a.ncols
  let v = Array::make(n, 1.0 / n.to_double())
  let mut x = lu_solve(factors, v)
  let mut gamma = vec_one_norm(x)
  let xi = Array::make(n, 1.0)

  for _iter = 0; _iter < 5; _iter = _iter + 1 {
    for i = 0; i < n; i = i + 1 {
      xi[i] = if x[i] >= 0.0 { 1.0 } else { -1.0 }
    }
    let z = lu_solve_transpose(factors, xi)
    let mut z_max = -1.0
    let mut j_max = 0
    for i = 0; i < n; i = i + 1 {
      let az = abs_f64(z[i])
      if az > z_max {
        z_max = az
        j_max = i
      }
    }
    let mut z_dot_v = 0.0
    for i = 0; i < n; i = i + 1 {
      z_dot_v = z_dot_v + z[i] * v[i]
    }
    if z_max <= z_dot_v {
      break
    }
    for i = 0; i < n; i = i + 1 {
      v[i] = if i == j_max { 1.0 } else { 0.0 }
    }
    x = lu_solve(factors, v)
    let next_gamma = vec_one_norm(x)
    if next_gamma <= gamma {
      break
    }
    gamma = next_gamma
  }

  a.one_norm() * gamma
}
