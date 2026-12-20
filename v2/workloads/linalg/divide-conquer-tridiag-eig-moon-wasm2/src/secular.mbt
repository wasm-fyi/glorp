// Gu-Eisenstat rational secular-equation root solver and Lowner eigenvector construction

fn eval_secular_shifted(
  d : Array[Double],
  z_sq : Array[Double],
  rho : Double,
  shift : Double,
  delta : Double
) -> (Double, Double) {
  // Evaluates f(shift + delta) = 1 + rho * sum z_i^2 / ((d_i - shift) - delta)
  // and its derivative f'(shift + delta) = rho * sum z_i^2 / ((d_i - shift) - delta)^2
  let k = d.length()
  let mut f = 1.0
  let mut df = 0.0
  for i = 0; i < k; i = i + 1 {
    let diff = (d[i] - shift) - delta
    let term = z_sq[i] / diff
    f = f + rho * term
    df = df + rho * term / diff
  }
  (f, df)
}

/// Solves secular equation for root `idx` in [0..k) where rho > 0 and d is strictly increasing.
/// Returns (root_lambda, iterations_used).
fn solve_secular_root(
  d : Array[Double],
  z_sq : Array[Double],
  rho : Double,
  z_norm_sq : Double,
  idx : Int
) -> (Double, Int) {
  let k = d.length()

  if idx < k - 1 {
    // Interior root in (d[idx], d[idx + 1])
    let d_lo = d[idx]
    let d_hi = d[idx + 1]
    let mid = 0.5 * (d_lo + d_hi)

    // Evaluate at midpoint to choose closer pole as origin (avoids floating-point cancellation)
    let (f_mid, _) = eval_secular_shifted(d, z_sq, rho, mid, 0.0)
    let use_right_origin = f_mid < 0.0
    let origin = if use_right_origin { d_hi } else { d_lo }

    // Offset tau = lambda - origin
    let mut lo = if use_right_origin { d_lo - d_hi } else { 0.0 }
    let mut hi = if use_right_origin { 0.0 } else { d_hi - d_lo }
    let mut tau = mid - origin
    if tau <= lo || tau >= hi {
      tau = 0.5 * (lo + hi)
    }

    let mut iters = 0
    for it = 0; it < 64; it = it + 1 {
      iters = it + 1
      let (f, df) = eval_secular_shifted(d, z_sq, rho, origin, tau)
      let span = (hi - lo).abs()
      let scale = if origin.abs() > 1.0 { origin.abs() } else { 1.0 }
      if f.abs() <= 1.0e-13 * (1.0 + rho) || span <= 1.0e-15 * scale {
        break
      }

      if f > 0.0 {
        if tau < hi {
          hi = tau
        }
      } else if tau > lo {
        lo = tau
      }

      // Two-pole rational interpolation model (Li-Bunch style):
      // Approximate non-local terms as constant C and fit psi(t) = c + w0/(p0 - t) + w1/(p1 - t)
      let p0 = d_lo - origin
      let p1 = d_hi - origin
      let t0 = p0 - tau
      let t1 = p1 - tau
      let w0 = rho * z_sq[idx]
      let w1 = rho * z_sq[idx + 1]
      let c_rest = f - w0 / t0 - w1 / t1

      // Solve c_rest * (p0 - x)*(p1 - x) + w0*(p1 - x) + w1*(p0 - x) = 0
      // Equivalently in eta = x - tau: c_rest * (t0 - eta)*(t1 - eta) + w0*(t1 - eta) + w1*(t0 - eta) = 0
      let a_q = c_rest
      let b_q = -(c_rest * (t0 + t1) + w0 + w1)
      let c_q = f * t0 * t1

      let mut next_tau = tau - (if df > 1.0e-30 { f / df } else { 0.0 })
      let disc = b_q * b_q - 4.0 * a_q * c_q
      if disc >= 0.0 {
        let sq = disc.sqrt()
        let eta = if a_q.abs() > 1.0e-30 {
          if b_q >= 0.0 {
            (-b_q - sq) / (2.0 * a_q)
          } else {
            (2.0 * c_q) / (-b_q + sq)
          }
        } else if b_q.abs() > 1.0e-30 {
          -c_q / b_q
        } else {
          0.0
        }
        let cand = tau + eta
        if cand > lo && cand < hi {
          next_tau = cand
        }
      }

      if next_tau <= lo || next_tau >= hi {
        next_tau = 0.5 * (lo + hi)
      }
      if (next_tau - tau).abs() <= 1.0e-15 * (tau.abs() + scale) {
        tau = next_tau
        break
      }
      tau = next_tau
    }
    (origin + tau, iters)
  } else {
    // Largest root in (d[k - 1], d[k - 1] + rho * ||z||^2)
    let origin = d[k - 1]
    let mut lo : Double = 0.0
    let mut hi : Double = rho * z_norm_sq
    let mut tau : Double = rho * z_sq[k - 1]
    if tau <= lo || tau >= hi {
      tau = 0.5 * (lo + hi)
    }

    let mut iters = 0
    for it = 0; it < 64; it = it + 1 {
      iters = it + 1
      let (f, df) = eval_secular_shifted(d, z_sq, rho, origin, tau)
      let scale = if origin.abs() > 1.0 { origin.abs() } else { 1.0 }
      if f.abs() <= 1.0e-13 * (1.0 + rho) || (hi - lo) <= 1.0e-15 * scale {
        break
      }
      if f > 0.0 {
        if tau < hi {
          hi = tau
        }
      } else if tau > lo {
        lo = tau
      }
      let mut next_tau = if df > 1.0e-30 { tau - f / df } else { 0.5 * (lo + hi) }
      if next_tau <= lo || next_tau >= hi {
        next_tau = 0.5 * (lo + hi)
      }
      if (next_tau - tau).abs() <= 1.0e-15 * (tau.abs() + scale) {
        tau = next_tau
        break
      }
      tau = next_tau
    }
    (origin + tau, iters)
  }
}

/// Solves secular equation for all `k` active eigenvalues and constructs orthogonal
/// eigenvector matrix `U` (k x k) using the Gu-Eisenstat Lowner formula.
fn solve_secular_system(
  d : Array[Double],
  z : Array[Double],
  rho : Double
) -> (Array[Double], Array[Double], Int) {
  let k = d.length()
  let z_sq = Array::make(k, 0.0)
  let mut z_norm_sq = 0.0
  for i = 0; i < k; i = i + 1 {
    z_sq[i] = z[i] * z[i]
    z_norm_sq = z_norm_sq + z_sq[i]
  }

  let lambdas = Array::make(k, 0.0)
  let mut total_iters = 0
  for j = 0; j < k; j = j + 1 {
    let (lam, it) = solve_secular_root(d, z_sq, rho, z_norm_sq, j)
    lambdas[j] = lam
    total_iters = total_iters + it
  }

  // Reconstruct modified z_hat via Gu-Eisenstat Lowner formula for guaranteed orthogonality
  let z_hat = Array::make(k, 0.0)
  for i = 0; i < k; i = i + 1 {
    let mut prod = (lambdas[i] - d[i]) / rho
    for j = 0; j < k; j = j + 1 {
      if j != i {
        prod = prod * ((lambdas[j] - d[i]) / (d[j] - d[i]))
      }
    }
    let mag = if prod > 0.0 { prod.sqrt() } else { z[i].abs() }
    z_hat[i] = if z[i] >= 0.0 { mag } else { -mag }
  }

  // Build k x k eigenvector matrix U: u_{i,j} = z_hat[i] / (d[i] - lambdas[j]), normalized
  let u = Array::make(k * k, 0.0)
  for j = 0; j < k; j = j + 1 {
    let mut norm_sq = 0.0
    for i = 0; i < k; i = i + 1 {
      let diff = d[i] - lambdas[j]
      let val = if diff.abs() > 1.0e-30 { z_hat[i] / diff } else { 1.0e15 * z_hat[i] }
      u[i * k + j] = val
      norm_sq = norm_sq + val * val
    }
    let inv_norm = if norm_sq > 0.0 { 1.0 / norm_sq.sqrt() } else { 1.0 }
    for i = 0; i < k; i = i + 1 {
      u[i * k + j] = u[i * k + j] * inv_norm
    }
  }

  (lambdas, u, total_iters)
}
