// ACA+ (Adaptive Cross Approximation with partial pivoting + reference fallback)
// and Modified Gram-Schmidt thin-QR low-rank recompression

/// Evaluate residual row r of block (row_start..row_start+m, col_start..col_start+n)
fn eval_residual_row(
  pts : Array[Point2D],
  row_start : Int,
  col_start : Int,
  n : Int,
  r : Int,
  u_cols : Array[Array[Double]],
  v_cols : Array[Array[Double]],
  kernel : (Point2D, Point2D, Int, Int) -> Double,
) -> Array[Double] {
  let row = Array::make(n, 0.0)
  let gi = row_start + r
  let pi = pts[gi]
  let k_cur = u_cols.length()
  for j = 0; j < n; j = j + 1 {
    let gj = col_start + j
    let mut val = kernel(pi, pts[gj], gi, gj)
    for l = 0; l < k_cur; l = l + 1 {
      val = val - u_cols[l][r] * v_cols[l][j]
    }
    row[j] = val
  }
  row
}

/// Evaluate residual col c of block (row_start..row_start+m, col_start..col_start+n)
fn eval_residual_col(
  pts : Array[Point2D],
  row_start : Int,
  col_start : Int,
  m : Int,
  c : Int,
  u_cols : Array[Array[Double]],
  v_cols : Array[Array[Double]],
  kernel : (Point2D, Point2D, Int, Int) -> Double,
) -> Array[Double] {
  let col = Array::make(m, 0.0)
  let gj = col_start + c
  let pj = pts[gj]
  let k_cur = u_cols.length()
  for i = 0; i < m; i = i + 1 {
    let gi = row_start + i
    let mut val = kernel(pts[gi], pj, gi, gj)
    for l = 0; l < k_cur; l = l + 1 {
      val = val - u_cols[l][i] * v_cols[l][c]
    }
    col[i] = val
  }
  col
}

/// ACA+ compression returning multi-value tuple (LowRank, estimated_frobenius_norm)
pub fn aca_plus_compress(
  pts : Array[Point2D],
  row_start : Int,
  m : Int,
  col_start : Int,
  n : Int,
  eps : Double,
  max_rank : Int,
  kernel : (Point2D, Point2D, Int, Int) -> Double,
) -> (LowRank, Double) {
  let limit = if max_rank < m {
    if max_rank < n { max_rank } else { n }
  } else if m < n {
    m
  } else {
    n
  }

  let used_row = Array::make(m, false)
  let used_col = Array::make(n, false)
  let u_cols : Array[Array[Double]] = []
  let v_cols : Array[Array[Double]] = []

  // Reference row & column for ACA+ stagnation/zero-pivot fallback
  let mut ref_row_idx = m / 2
  let mut ref_col_idx = n / 2
  let mut cur_row_idx = 0
  let mut frob2 = 0.0
  let eps2 = eps * eps

  for _step = 0; _step < limit; _step = _step + 1 {
    // Pick an unused row; if current row is already used, scan for an unused row
    if used_row[cur_row_idx] {
      let mut found = -1
      for i = 0; i < m; i = i + 1 {
        if !used_row[i] {
          found = i
          break
        }
      }
      if found < 0 {
        break
      }
      cur_row_idx = found
    }

    // Evaluate candidate pivot row
    let mut row_vec = eval_residual_row(
      pts, row_start, col_start, n, cur_row_idx, u_cols, v_cols, kernel,
    )
    let mut piv_c = -1
    let mut max_abs = 0.0
    for j = 0; j < n; j = j + 1 {
      if !used_col[j] {
        let a = row_vec[j].abs()
        if a > max_abs {
          max_abs = a
          piv_c = j
        }
      }
    }

    // ACA+ fallback: if chosen row has near-zero residual, probe reference column
    if piv_c < 0 || max_abs < 1.0e-14 {
      used_row[cur_row_idx] = true
      if used_col[ref_col_idx] {
        for j = 0; j < n; j = j + 1 {
          if !used_col[j] {
            ref_col_idx = j
            break
          }
        }
      }
      if used_col[ref_col_idx] {
        break
      }
      let ref_col = eval_residual_col(
        pts, row_start, col_start, m, ref_col_idx, u_cols, v_cols, kernel,
      )
      let mut best_r = -1
      let mut best_a = 0.0
      for i = 0; i < m; i = i + 1 {
        if !used_row[i] {
          let a = ref_col[i].abs()
          if a > best_a {
            best_a = a
            best_r = i
          }
        }
      }
      if best_r < 0 || best_a < 1.0e-14 {
        // Also try reference row
        if !used_row[ref_row_idx] {
          row_vec = eval_residual_row(
            pts, row_start, col_start, n, ref_row_idx, u_cols, v_cols, kernel,
          )
          for j = 0; j < n; j = j + 1 {
            if !used_col[j] {
              let a = row_vec[j].abs()
              if a > max_abs {
                max_abs = a
                piv_c = j
              }
            }
          }
          if piv_c < 0 || max_abs < 1.0e-14 {
            break
          }
          cur_row_idx = ref_row_idx
        } else {
          break
        }
      } else {
        cur_row_idx = best_r
        row_vec = eval_residual_row(
          pts, row_start, col_start, n, cur_row_idx, u_cols, v_cols, kernel,
        )
        piv_c = -1
        max_abs = 0.0
        for j = 0; j < n; j = j + 1 {
          if !used_col[j] {
            let a = row_vec[j].abs()
            if a > max_abs {
              max_abs = a
              piv_c = j
            }
          }
        }
        if piv_c < 0 || max_abs < 1.0e-14 {
          break
        }
      }
    }

    let pivot = row_vec[piv_c]
    let inv_piv = 1.0 / pivot
    let v_vec = Array::make(n, 0.0)
    for j = 0; j < n; j = j + 1 {
      v_vec[j] = row_vec[j] * inv_piv
    }

    let u_vec = eval_residual_col(
      pts, row_start, col_start, m, piv_c, u_cols, v_cols, kernel,
    )

    used_row[cur_row_idx] = true
    used_col[piv_c] = true

    // Incremental Frobenius norm squared update
    let mut un2 = 0.0
    for i = 0; i < m; i = i + 1 {
      un2 = un2 + u_vec[i] * u_vec[i]
    }
    let mut vn2 = 0.0
    for j = 0; j < n; j = j + 1 {
      vn2 = vn2 + v_vec[j] * v_vec[j]
    }
    let step_norm2 = un2 * vn2

    let mut cross = 0.0
    for l = 0; l < u_cols.length(); l = l + 1 {
      let mut du = 0.0
      for i = 0; i < m; i = i + 1 {
        du = du + u_cols[l][i] * u_vec[i]
      }
      let mut dv = 0.0
      for j = 0; j < n; j = j + 1 {
        dv = dv + v_cols[l][j] * v_vec[j]
      }
      cross = cross + du * dv
    }
    frob2 = frob2 + step_norm2 + 2.0 * cross
    if frob2 < 0.0 {
      frob2 = step_norm2
    }

    u_cols.push(u_vec)
    v_cols.push(v_vec)

    if step_norm2 <= eps2 * frob2 {
      break
    }

    // Choose next pivot row as max unused |u_vec[i]|
    let mut next_r = -1
    let mut next_a = -1.0
    for i = 0; i < m; i = i + 1 {
      if !used_row[i] {
        let a = u_vec[i].abs()
        if a > next_a {
          next_a = a
          next_r = i
        }
      }
    }
    if next_r < 0 {
      break
    }
    cur_row_idx = next_r
    if used_row[ref_row_idx] {
      ref_row_idx = next_r
    }
  }

  let rank = u_cols.length()
  let u_flat = Array::make(m * rank, 0.0)
  let v_flat = Array::make(n * rank, 0.0)
  for k = 0; k < rank; k = k + 1 {
    for i = 0; i < m; i = i + 1 {
      u_flat[i * rank + k] = u_cols[k][i]
    }
    for j = 0; j < n; j = j + 1 {
      v_flat[j * rank + k] = v_cols[k][j]
    }
  }
  let raw : LowRank = { rows: m, cols: n, rank, u: u_flat, v: v_flat }
  let recompressed = recompress_low_rank(raw, eps * 0.5)
  (recompressed, frob2.sqrt())
}

/// Thin Modified Gram-Schmidt QR recompression of LowRank M = U * V^T
/// Computes U = Q_u R_u, forms B = R_u V^T (k x n), then pivoted MGS on B^T dropping tiny components
pub fn recompress_low_rank(lr : LowRank, tol : Double) -> LowRank {
  let m = lr.rows
  let n = lr.cols
  let k = lr.rank
  if k <= 1 {
    return lr
  }

  // 1. Modified Gram-Schmidt on columns of U (m x k) -> Q_u (m x r1), R_u (r1 x k)
  let q_u : Array[Array[Double]] = []
  let r_u = DenseMat::zeros(k, k)
  for j = 0; j < k; j = j + 1 {
    let w = Array::make(m, 0.0)
    for i = 0; i < m; i = i + 1 {
      w[i] = lr.u[i * k + j]
    }
    // Two-pass MGS for orthogonality stability
    for _pass = 0; _pass < 2; _pass = _pass + 1 {
      for p = 0; p < q_u.length(); p = p + 1 {
        let mut dot = 0.0
        for i = 0; i < m; i = i + 1 {
          dot = dot + q_u[p][i] * w[i]
        }
        r_u.set(p, j, r_u.get(p, j) + dot)
        for i = 0; i < m; i = i + 1 {
          w[i] = w[i] - dot * q_u[p][i]
        }
      }
    }
    let mut nrm = 0.0
    for i = 0; i < m; i = i + 1 {
      nrm = nrm + w[i] * w[i]
    }
    nrm = nrm.sqrt()
    if nrm > 1.0e-14 {
      let inv = 1.0 / nrm
      for i = 0; i < m; i = i + 1 {
        w[i] = w[i] * inv
      }
      r_u.set(q_u.length(), j, nrm)
      q_u.push(w)
    }
  }
  let r1 = q_u.length()
  if r1 == 0 {
    return { rows: m, cols: n, rank: 0, u: [], v: [] }
  }

  // 2. Form W = V * R_u^T (n x r1) so M = Q_u * W^T
  let w_cols : Array[Array[Double]] = []
  let col_norms2 = Array::make(r1, 0.0)
  let mut total_norm2 = 0.0
  for p = 0; p < r1; p = p + 1 {
    let wc = Array::make(n, 0.0)
    let mut cn2 = 0.0
    for i = 0; i < n; i = i + 1 {
      let mut s = 0.0
      for j = 0; j < k; j = j + 1 {
        s = s + lr.v[i * k + j] * r_u.get(p, j)
      }
      wc[i] = s
      cn2 = cn2 + s * s
    }
    w_cols.push(wc)
    col_norms2[p] = cn2
    total_norm2 = total_norm2 + cn2
  }

  let thresh2 = tol * tol * total_norm2
  let keep : Array[Int] = []
  for p = 0; p < r1; p = p + 1 {
    if col_norms2[p] > thresh2 {
      keep.push(p)
    }
  }
  let new_r = keep.length()
  if new_r == 0 || new_r == k {
    // Still return orthogonalized U = Q_u, V = W for numerical conditioning
    let u_out = Array::make(m * r1, 0.0)
    let v_out = Array::make(n * r1, 0.0)
    for p = 0; p < r1; p = p + 1 {
      for i = 0; i < m; i = i + 1 {
        u_out[i * r1 + p] = q_u[p][i]
      }
      for i = 0; i < n; i = i + 1 {
        v_out[i * r1 + p] = w_cols[p][i]
      }
    }
    return { rows: m, cols: n, rank: r1, u: u_out, v: v_out }
  }

  let u_out = Array::make(m * new_r, 0.0)
  let v_out = Array::make(n * new_r, 0.0)
  for idx = 0; idx < new_r; idx = idx + 1 {
    let p = keep[idx]
    for i = 0; i < m; i = i + 1 {
      u_out[i * new_r + idx] = q_u[p][i]
    }
    for i = 0; i < n; i = i + 1 {
      v_out[i * new_r + idx] = w_cols[p][i]
    }
  }
  { rows: m, cols: n, rank: new_r, u: u_out, v: v_out }
}
