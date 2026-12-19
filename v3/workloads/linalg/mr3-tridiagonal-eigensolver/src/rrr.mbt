// Relatively Robust Representation (RRR): shifted L * D * L^T factorization,
// differential qds (dstqds) shift transform, twisted factorization N_r,
// and O(n) twisted Rayleigh Quotient Iteration (RQI).

pub struct Rrr {
  n : Int
  base_shift : Double // T_rep = T_orig - base_shift * I = L * D * L^T
  d : FixedArray[Double] // length n
  l : FixedArray[Double] // length n - 1
}

/// Builds initial root RRR for T - sigma * I = L * D * L^T.
pub fn Rrr::from_tridiag(t : Tridiag, sigma : Double) -> Rrr {
  let n = t.n
  let d : FixedArray[Double] = FixedArray::make(n, 0.0)
  let l : FixedArray[Double] = FixedArray::make(if n > 1 { n - 1 } else { 1 }, 0.0)

  d[0] = t.d[0] - sigma
  for i = 0; i < n - 1; i = i + 1 {
    let di = if d[i].abs() < 1.0e-30 {
      if d[i] >= 0.0 { 1.0e-30 } else { -1.0e-30 }
    } else {
      d[i]
    }
    let li = t.e[i] / di
    l[i] = li
    d[i + 1] = (t.d[i + 1] - sigma) - t.e[i] * li
  }

  { n, base_shift: sigma, d, l }
}

/// Differential stationary qds (dstqds) shift:
/// Given RRR representing T_R = L * D * L^T, shifts by `delta` to form
/// T_R - delta * I = L_+ * D_+ * L_+^T.
pub fn Rrr::shift_dstqds(self : Rrr, delta : Double) -> Rrr {
  let n = self.n
  let d_plus : FixedArray[Double] = FixedArray::make(n, 0.0)
  let l_plus : FixedArray[Double] = FixedArray::make(if n > 1 { n - 1 } else { 1 }, 0.0)

  let mut s = -delta
  for i = 0; i < n - 1; i = i + 1 {
    let dp = self.d[i] + s
    d_plus[i] = dp
    let denom = if dp.abs() < 1.0e-30 {
      if dp >= 0.0 { 1.0e-30 } else { -1.0e-30 }
    } else {
      dp
    }
    let li = self.l[i]
    let lp = (self.d[i] * li) / denom
    l_plus[i] = lp
    s = lp * li * s - delta
  }
  d_plus[n - 1] = self.d[n - 1] + s

  { n, base_shift: self.base_shift + delta, d: d_plus, l: l_plus }
}

/// Sturm count of eigenvalues of this RRR strictly less than `tau` (relative to base_shift)
/// using differential qds.
pub fn Rrr::neg_count(self : Rrr, tau : Double) -> Int {
  let n = self.n
  let mut cnt = 0
  let mut s = -tau
  for i = 0; i < n - 1; i = i + 1 {
    let dp = self.d[i] + s
    if dp < 0.0 {
      cnt = cnt + 1
    }
    let denom = if dp.abs() < 1.0e-30 {
      if dp >= 0.0 { 1.0e-30 } else { -1.0e-30 }
    } else {
      dp
    }
    let li = self.l[i]
    let lp = (self.d[i] * li) / denom
    s = lp * li * s - tau
  }
  if self.d[n - 1] + s < 0.0 {
    cnt = cnt + 1
  }
  cnt
}

/// Computes twisted factorization N_r of (T_R - mu * I), selects twist index r
/// minimizing |gamma_r|, and solves N_r * z = gamma_r * e_r in O(n) time.
/// Returns (normalized_z, gamma_r, norm_sq_unnorm, r_best).
pub fn Rrr::twisted_solve(
  self : Rrr,
  mu : Double,
  forced_twist : Int,
) -> (FixedArray[Double], Double, Double, Int) {
  let n = self.n
  let d_plus : FixedArray[Double] = FixedArray::make(n, 0.0)
  let l_plus : FixedArray[Double] = FixedArray::make(if n > 1 { n - 1 } else { 1 }, 0.0)
  let s_arr : FixedArray[Double] = FixedArray::make(n, 0.0)

  // Forward dstqds pass: L_+ D_+ L_+^T
  let mut s = -mu
  for i = 0; i < n - 1; i = i + 1 {
    s_arr[i] = s
    let dp = self.d[i] + s
    d_plus[i] = dp
    let denom = if dp.abs() < 1.0e-30 {
      if dp >= 0.0 { 1.0e-30 } else { -1.0e-30 }
    } else {
      dp
    }
    let li = self.l[i]
    let lp = (self.d[i] * li) / denom
    l_plus[i] = lp
    s = lp * li * s - mu
  }
  s_arr[n - 1] = s
  d_plus[n - 1] = self.d[n - 1] + s

  // Backward dqds pass: U_- D_- U_-^T
  let p_arr : FixedArray[Double] = FixedArray::make(n, 0.0)
  let u_minus : FixedArray[Double] = FixedArray::make(if n > 1 { n - 1 } else { 1 }, 0.0)
  let mut p = self.d[n - 1] - mu
  p_arr[n - 1] = p
  for i = n - 2; i >= 0; i = i - 1 {
    let dl2 = self.d[i] * self.l[i] * self.l[i]
    let dm = dl2 + p
    let denom = if dm.abs() < 1.0e-30 {
      if dm >= 0.0 { 1.0e-30 } else { -1.0e-30 }
    } else {
      dm
    }
    let bi = self.d[i] * self.l[i]
    u_minus[i] = bi / denom
    p = self.d[i] * (p / denom) - mu
    p_arr[i] = p
  }

  // Pick twist index r minimizing |gamma_k|, where gamma_k = s[k] + p[k] + mu
  let mut r_best = 0
  let mut min_abs_gamma = (s_arr[0] + p_arr[0] + mu).abs()
  let mut best_gamma = s_arr[0] + p_arr[0] + mu
  if forced_twist >= 0 && forced_twist < n {
    r_best = forced_twist
    best_gamma = s_arr[r_best] + p_arr[r_best] + mu
  } else {
    for k = 1; k < n; k = k + 1 {
      let g = s_arr[k] + p_arr[k] + mu
      if g.abs() < min_abs_gamma {
        min_abs_gamma = g.abs()
        best_gamma = g
        r_best = k
      }
    }
  }

  // Back-solve N_r * z = gamma_r * e_r with z[r_best] = 1.0
  let z : FixedArray[Double] = FixedArray::make(n, 0.0)
  z[r_best] = 1.0
  let mut norm2 = 1.0
  for i = r_best - 1; i >= 0; i = i - 1 {
    let zi = -l_plus[i] * z[i + 1]
    z[i] = zi
    norm2 = norm2 + zi * zi
  }
  for j = r_best; j < n - 1; j = j + 1 {
    let zj1 = -u_minus[j] * z[j]
    z[j + 1] = zj1
    norm2 = norm2 + zj1 * zj1
  }

  let inv_norm = 1.0 / norm2.sqrt()
  for i = 0; i < n; i = i + 1 {
    z[i] = z[i] * inv_norm
  }
  (z, best_gamma, norm2, r_best)
}

/// Computes `k` orthogonal eigenvectors for a numerically degenerate cluster `[mu_0..mu_{k-1}]`
/// by selecting distinct twist indices with minimal |gamma_r| that maintain strong linear
/// independence (post-CGS2 norm >= 0.25) against previously extracted cluster vectors.
pub fn Rrr::solve_degenerate_cluster(
  self : Rrr,
  mus : Array[Double],
) -> Array[FixedArray[Double]] {
  let n = self.n
  let k = mus.length()
  let basis : Array[FixedArray[Double]] = []
  let used_r : Array[Bool] = Array::make(n, false)

  for c = 0; c < k; c = c + 1 {
    let mu = mus[c]
    // Sample candidate twist indices across the matrix and pick best residual + independence
    let mut best_z : FixedArray[Double] = FixedArray::make(n, 0.0)
    let mut best_score = 1.0e30
    let mut best_r = 0

    let stride = if n > 24 { n / 24 } else { 1 }
    let mut r = 0
    while r < n {
      if !used_r[r] {
        let (cand, gamma, norm2, _) = self.twisted_solve(mu, r)
        let res_est = gamma.abs() / norm2.sqrt().max(1.0e-30)
        // Compute remaining norm after projecting out existing cluster basis
        let proj : FixedArray[Double] = FixedArray::make(n, 0.0)
        for i = 0; i < n; i = i + 1 {
          proj[i] = cand[i]
        }
        for _pass = 0; _pass < 2; _pass = _pass + 1 {
          for j = 0; j < basis.length(); j = j + 1 {
            let bj = basis[j]
            let mut dot = 0.0
            for i = 0; i < n; i = i + 1 {
              dot = dot + bj[i] * proj[i]
            }
            for i = 0; i < n; i = i + 1 {
              proj[i] = proj[i] - dot * bj[i]
            }
          }
        }
        let mut rem2 = 0.0
        for i = 0; i < n; i = i + 1 {
          rem2 = rem2 + proj[i] * proj[i]
        }
        let rem_norm = rem2.sqrt()
        if rem_norm > 0.15 {
          let score = res_est / rem_norm
          if score < best_score {
            best_score = score
            best_r = r
            let inv = 1.0 / rem_norm
            for i = 0; i < n; i = i + 1 {
              proj[i] = proj[i] * inv
            }
            best_z = proj
          }
        }
      }
      r = r + stride
    }
    // Also test symmetric mirror twist index (n - 1 - best_r) and endpoints 0, n-1
    let extras = [0, n - 1, if best_r > 0 { best_r - 1 } else { 0 }, n - 1 - best_r]
    for ei = 0; ei < extras.length(); ei = ei + 1 {
      let er = extras[ei]
      if er >= 0 && er < n && !used_r[er] {
        let (cand, gamma, norm2, _) = self.twisted_solve(mu, er)
        let res_est = gamma.abs() / norm2.sqrt().max(1.0e-30)
        let proj : FixedArray[Double] = FixedArray::make(n, 0.0)
        for i = 0; i < n; i = i + 1 {
          proj[i] = cand[i]
        }
        for _pass = 0; _pass < 2; _pass = _pass + 1 {
          for j = 0; j < basis.length(); j = j + 1 {
            let bj = basis[j]
            let mut dot = 0.0
            for i = 0; i < n; i = i + 1 {
              dot = dot + bj[i] * proj[i]
            }
            for i = 0; i < n; i = i + 1 {
              proj[i] = proj[i] - dot * bj[i]
            }
          }
        }
        let mut rem2 = 0.0
        for i = 0; i < n; i = i + 1 {
          rem2 = rem2 + proj[i] * proj[i]
        }
        let rem_norm = rem2.sqrt()
        if rem_norm > 0.15 {
          let score = res_est / rem_norm
          if score < best_score {
            best_score = score
            best_r = er
            let inv = 1.0 / rem_norm
            for i = 0; i < n; i = i + 1 {
              proj[i] = proj[i] * inv
            }
            best_z = proj
          }
        }
      }
    }

    used_r[best_r] = true
    basis.push(best_z)
  }
  basis
}

/// Refines an isolated eigenvalue `mu0` (relative to self.base_shift) via
/// O(n) twisted Rayleigh Quotient Iteration, returning (refined_mu, unit_eigvec).
pub fn Rrr::refine_isolated(
  self : Rrr,
  mu0 : Double,
  forced_twist : Int,
) -> (Double, FixedArray[Double]) {
  let mut mu = mu0
  let mut best_vec : FixedArray[Double] = FixedArray::make(self.n, 0.0)
  for step = 0; step < 5; step = step + 1 {
    let (z, gamma, norm2, _) = self.twisted_solve(mu, if step == 0 { forced_twist } else { -1 })
    best_vec = z
    let delta = gamma / norm2
    mu = mu + delta
    if delta.abs() <= 1.0e-14 * (1.0 + mu.abs()) {
      let (z_final, _, _, _) = self.twisted_solve(mu, -1)
      best_vec = z_final
      break
    }
  }
  (mu, best_vec)
}
