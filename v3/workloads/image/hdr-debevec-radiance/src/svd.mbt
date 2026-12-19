// ============================================================================
// WasmGC Dense Householder QR + Golub-Kahan Bidiagonal SVD Least-Squares Solver
// ============================================================================

priv struct DenseMatrix {
  rows : Int
  cols : Int
  data : Array[Double]
}

fn DenseMatrix::zeros(rows : Int, cols : Int) -> DenseMatrix {
  { rows, cols, data: Array::make(rows * cols, 0.0) }
}

fn DenseMatrix::get(self : DenseMatrix, r : Int, c : Int) -> Double {
  self.data[r * self.cols + c]
}

fn DenseMatrix::set(self : DenseMatrix, r : Int, c : Int, v : Double) -> Unit {
  self.data[r * self.cols + c] = v
}

fn hypot_d(a : Double, b : Double) -> Double {
  let aa = a.abs()
  let bb = b.abs()
  if aa > bb {
    let r = bb / aa
    aa * (1.0 + r * r).sqrt()
  } else if bb > 0.0 {
    let r = aa / bb
    bb * (1.0 + r * r).sqrt()
  } else {
    0.0
  }
}

/// Apply Givens rotation (c, s) to columns i and j of n x n matrix M
fn rot_cols(m : DenseMatrix, i : Int, j : Int, c : Double, s : Double) -> Unit {
  let n = m.rows
  for r = 0; r < n; r = r + 1 {
    let a = m.get(r, i)
    let b = m.get(r, j)
    m.set(r, i, c * a + s * b)
    m.set(r, j, -s * a + c * b)
  }
}

/// Solve overdetermined min ||A x - b||_2 via Householder QR + Bidiagonal Golub-Kahan SVD
fn svd_solve_least_squares(a : DenseMatrix, b_in : Array[Double]) -> Array[Double] {
  let m = a.rows
  let n = a.cols
  let b = Array::make(m, 0.0)
  for i = 0; i < m; i = i + 1 {
    b[i] = b_in[i]
  }

  // 1. In-place Householder QR of A (m x n), transforming b -> Q^T b simultaneously
  for k = 0; k < n; k = k + 1 {
    let mut norm2 = 0.0
    for i = k; i < m; i = i + 1 {
      let v = a.get(i, k)
      norm2 = norm2 + v * v
    }
    let norm = norm2.sqrt()
    if norm > 1.0e-15 {
      let akk = a.get(k, k)
      let sign = if akk >= 0.0 { 1.0 } else { -1.0 }
      let u0 = akk + sign * norm
      a.set(k, k, u0)

      let mut u_norm2 = u0 * u0
      for i = k + 1; i < m; i = i + 1 {
        let v = a.get(i, k)
        u_norm2 = u_norm2 + v * v
      }
      if u_norm2 > 1.0e-30 {
        let tau = 2.0 / u_norm2

        // Apply reflector to remaining columns of A
        for j = k + 1; j < n; j = j + 1 {
          let mut dot = 0.0
          for i = k; i < m; i = i + 1 {
            dot = dot + a.get(i, k) * a.get(i, j)
          }
          let scale = tau * dot
          for i = k; i < m; i = i + 1 {
            a.set(i, j, a.get(i, j) - scale * a.get(i, k))
          }
        }

        // Apply reflector to RHS b
        let mut dot_b = 0.0
        for i = k; i < m; i = i + 1 {
          dot_b = dot_b + a.get(i, k) * b[i]
        }
        let scale_b = tau * dot_b
        for i = k; i < m; i = i + 1 {
          b[i] = b[i] - scale_b * a.get(i, k)
        }
      }

      a.set(k, k, -sign * norm)
      for i = k + 1; i < m; i = i + 1 {
        a.set(i, k, 0.0)
      }
    }
  }

  // Extract upper-triangular R (n x n) and rhs y = (Q^T b)[0..n]
  let r_mat = DenseMatrix::zeros(n, n)
  let rhs = Array::make(n, 0.0)
  for i = 0; i < n; i = i + 1 {
    rhs[i] = b[i]
    for j = i; j < n; j = j + 1 {
      r_mat.set(i, j, a.get(i, j))
    }
  }

  // 2. Householder Bidiagonalization of R (n x n) -> U_b^T * R * V = B(d, e)
  // Accumulate U_b^T * rhs directly into vector u_rhs[0..n], and V (n x n)
  let v_mat = DenseMatrix::zeros(n, n)
  for i = 0; i < n; i = i + 1 {
    v_mat.set(i, i, 1.0)
  }

  let d = Array::make(n, 0.0)
  let e = Array::make(n, 0.0) // e[k] is superdiagonal (k, k+1)

  for k = 0; k < n; k = k + 1 {
    // Left Householder to zero column k below diagonal
    let mut norm2 = 0.0
    for i = k; i < n; i = i + 1 {
      let v = r_mat.get(i, k)
      norm2 = norm2 + v * v
    }
    let norm = norm2.sqrt()
    if norm > 1.0e-15 {
      let rkk = r_mat.get(k, k)
      let sign = if rkk >= 0.0 { 1.0 } else { -1.0 }
      let u0 = rkk + sign * norm
      r_mat.set(k, k, u0)
      let mut u_norm2 = u0 * u0
      for i = k + 1; i < n; i = i + 1 {
        let v = r_mat.get(i, k)
        u_norm2 = u_norm2 + v * v
      }
      if u_norm2 > 1.0e-30 {
        let tau = 2.0 / u_norm2
        for j = k + 1; j < n; j = j + 1 {
          let mut dot = 0.0
          for i = k; i < n; i = i + 1 {
            dot = dot + r_mat.get(i, k) * r_mat.get(i, j)
          }
          let s = tau * dot
          for i = k; i < n; i = i + 1 {
            r_mat.set(i, j, r_mat.get(i, j) - s * r_mat.get(i, k))
          }
        }
        let mut dot_y = 0.0
        for i = k; i < n; i = i + 1 {
          dot_y = dot_y + r_mat.get(i, k) * rhs[i]
        }
        let sy = tau * dot_y
        for i = k; i < n; i = i + 1 {
          rhs[i] = rhs[i] - sy * r_mat.get(i, k)
        }
      }
      d[k] = -sign * norm
    } else {
      d[k] = 0.0
    }

    // Right Householder to zero row k after superdiagonal (k+1)
    if k + 2 < n {
      let mut rnorm2 = 0.0
      for j = k + 1; j < n; j = j + 1 {
        let v = r_mat.get(k, j)
        rnorm2 = rnorm2 + v * v
      }
      let rnorm = rnorm2.sqrt()
      if rnorm > 1.0e-15 {
        let rk1 = r_mat.get(k, k + 1)
        let sign = if rk1 >= 0.0 { 1.0 } else { -1.0 }
        let v0 = rk1 + sign * rnorm
        r_mat.set(k, k + 1, v0)
        let mut v_norm2 = v0 * v0
        for j = k + 2; j < n; j = j + 1 {
          let v = r_mat.get(k, j)
          v_norm2 = v_norm2 + v * v
        }
        if v_norm2 > 1.0e-30 {
          let tau = 2.0 / v_norm2
          for i = k + 1; i < n; i = i + 1 {
            let mut dot = 0.0
            for j = k + 1; j < n; j = j + 1 {
              dot = dot + r_mat.get(i, j) * r_mat.get(k, j)
            }
            let s = tau * dot
            for j = k + 1; j < n; j = j + 1 {
              r_mat.set(i, j, r_mat.get(i, j) - s * r_mat.get(k, j))
            }
          }
          // Accumulate right reflection into V (n x n)
          for i = 0; i < n; i = i + 1 {
            let mut dot = 0.0
            for j = k + 1; j < n; j = j + 1 {
              dot = dot + v_mat.get(i, j) * r_mat.get(k, j)
            }
            let s = tau * dot
            for j = k + 1; j < n; j = j + 1 {
              v_mat.set(i, j, v_mat.get(i, j) - s * r_mat.get(k, j))
            }
          }
        }
        e[k] = -sign * rnorm
      } else {
        e[k] = 0.0
      }
    } else if k + 1 < n {
      e[k] = r_mat.get(k, k + 1)
    }
  }

  // 3. Implicit-shift Golub-Kahan SVD QR iterations on bidiagonal (d, e)
  let mut norm_inf = 0.0
  for i = 0; i < n; i = i + 1 {
    let sum = d[i].abs() + (if i < n - 1 { e[i].abs() } else { 0.0 })
    if sum > norm_inf { norm_inf = sum }
  }

  let eps = 2.220446049250313e-16
  let tol = eps * norm_inf

  let mut k = n - 1
  let mut iter = 0
  let max_iter = 40 * n
  while k > 0 && iter < max_iter {
    iter = iter + 1
    // Find largest unreduced subblock [l .. k]
    let mut l = k
    while l > 0 {
      if e[l - 1].abs() <= eps * (d[l - 1].abs() + d[l].abs()) || e[l - 1].abs() <= tol {
        e[l - 1] = 0.0
        break
      }
      l = l - 1
    }

    if l == k {
      k = k - 1
      continue
    }

    // Check if any diagonal d[i] in [l .. k-1] is near zero -> chase superdiagonal out
    let mut split_zero = false
    for i = l; i < k; i = i + 1 {
      if d[i].abs() <= tol {
        d[i] = 0.0
        let mut f = e[i]
        e[i] = 0.0
        for j = i + 1; j <= k; j = j + 1 {
          let r = hypot_d(f, d[j])
          let c = d[j] / r
          let s = f / r
          d[j] = r
          if j < k {
            f = -s * e[j]
            e[j] = c * e[j]
          }
          // Left rotation on rhs (rows i and j)
          let ri = rhs[i]
          let rj = rhs[j]
          rhs[i] = c * ri - s * rj
          rhs[j] = s * ri + c * rj
        }
        split_zero = true
        break
      }
    }
    if split_zero {
      continue
    }

    // Wilkinson shift from trailing 2x2 of B^T B
    let dm1 = d[k - 1]
    let dk = d[k]
    let em1 = e[k - 1]
    let em2 = if k >= 2 && k - 2 >= l { e[k - 2] } else { 0.0 }

    let t11 = dm1 * dm1 + em2 * em2
    let t22 = dk * dk + em1 * em1
    let t12 = dm1 * em1
    let dd = 0.5 * (t11 - t22)
    let mu = t22 - (t12 * t12) / (dd + (if dd >= 0.0 { 1.0 } else { -1.0 }) * hypot_d(dd, t12))

    let mut y = d[l] * d[l] - mu
    let mut z = d[l] * e[l]

    for i = l; i < k; i = i + 1 {
      // Right Givens rotation to zero z in columns (i, i+1)
      let r1 = hypot_d(y, z)
      let c1 = if r1 > 0.0 { y / r1 } else { 1.0 }
      let s1 = if r1 > 0.0 { z / r1 } else { 0.0 }

      if i > l {
        e[i - 1] = r1
      }
      let f_di = c1 * d[i] + s1 * e[i]
      let f_ei = -s1 * d[i] + c1 * e[i]
      let g_sub = s1 * d[i + 1]
      let d_next = c1 * d[i + 1]
      rot_cols(v_mat, i, i + 1, c1, s1)

      // Left Givens rotation to zero g_sub in rows (i, i+1)
      let r2 = hypot_d(f_di, g_sub)
      let c2 = if r2 > 0.0 { f_di / r2 } else { 1.0 }
      let s2 = if r2 > 0.0 { g_sub / r2 } else { 0.0 }

      d[i] = r2
      let new_ei = c2 * f_ei + s2 * d_next
      d[i + 1] = -s2 * f_ei + c2 * d_next
      e[i] = new_ei

      let ri = rhs[i]
      let rj = rhs[i + 1]
      rhs[i] = c2 * ri + s2 * rj
      rhs[i + 1] = -s2 * ri + c2 * rj

      if i + 1 < k {
        y = new_ei
        z = s2 * e[i + 1]
        e[i + 1] = c2 * e[i + 1]
      }
    }
  }

  // 4. Truncated pseudoinverse solution: x = V * Sigma^+ * (U^T b)
  let mut s_max = 0.0
  for i = 0; i < n; i = i + 1 {
    if d[i].abs() > s_max { s_max = d[i].abs() }
  }
  let s_cut = s_max * 1.0e-10
  let y_scaled = Array::make(n, 0.0)
  for i = 0; i < n; i = i + 1 {
    if d[i].abs() > s_cut {
      y_scaled[i] = rhs[i] / d[i]
    }
  }

  let x = Array::make(n, 0.0)
  for i = 0; i < n; i = i + 1 {
    let mut sum = 0.0
    for j = 0; j < n; j = j + 1 {
      sum = sum + v_mat.get(i, j) * y_scaled[j]
    }
    x[i] = sum
  }
  x
}
