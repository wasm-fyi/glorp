// Recursive Cuppen divide-and-conquer driver with explicit WasmGC merge tree

const BASE_THRESHOLD : Int = 10

fn cuppen_dac_rec(
  diag : Array[Double],
  offdiag : Array[Double],
  start : Int,
  len : Int
) -> EigResult {
  if len <= BASE_THRESHOLD {
    return solve_base_tridiag_ql(diag, offdiag, start, len)
  }

  let m = len / 2
  let beta = offdiag[start + m - 1]
  let rho = beta.abs()

  // Handle decoupled block directly if tearing off-diagonal is already zero
  if rho <= 1.0e-15 {
    let left_res = cuppen_dac_rec(diag, offdiag, start, m)
    let right_res = cuppen_dac_rec(diag, offdiag, start + m, len - m)
    let d_all = Array::make(len, 0.0)
    let q_all = Array::make(len * len, 0.0)
    for i = 0; i < m; i = i + 1 {
      d_all[i] = left_res.evals[i]
      for r = 0; r < m; r = r + 1 {
        q_all[r * len + i] = left_res.q[r * m + i]
      }
    }
    let rn = len - m
    for i = 0; i < rn; i = i + 1 {
      d_all[m + i] = right_res.evals[i]
      for r = 0; r < rn; r = r + 1 {
        q_all[(m + r) * len + (m + i)] = right_res.q[r * rn + i]
      }
    }
    // Sort merged eigenpairs ascending
    for i = 0; i < len; i = i + 1 {
      let mut best = i
      for j = i + 1; j < len; j = j + 1 {
        if d_all[j] < d_all[best] {
          best = j
        }
      }
      if best != i {
        let tmp = d_all[i]
        d_all[i] = d_all[best]
        d_all[best] = tmp
        for r = 0; r < len; r = r + 1 {
          let tq = q_all[r * len + i]
          q_all[r * len + i] = q_all[r * len + best]
          q_all[r * len + best] = tq
        }
      }
    }
    let mask : Array[DeflationState] = Array::make(len, DeflationState::DeflatedSmallZ)
    let tree : MergeTreeNode = {
      size: len,
      split_idx: m,
      rho: 0.0,
      active_count: 0,
      deflated_count: len,
      secular_iters: 0,
      deflation_mask: mask,
      secular_roots: d_all.copy(),
      left: Some(left_res.tree),
      right: Some(right_res.tree),
    }
    return { evals: d_all, q: q_all, tree }
  }

  // Rank-1 tearing: T = diag(T1, T2) + rho * v * v^T
  // Modify boundary diagonal entries in place on copies of boundary values
  let sgn_beta = if beta >= 0.0 { 1.0 } else { -1.0 }
  let saved_left_end = diag[start + m - 1]
  let saved_right_beg = diag[start + m]
  diag[start + m - 1] = saved_left_end - rho
  diag[start + m] = saved_right_beg - rho

  let left_res = cuppen_dac_rec(diag, offdiag, start, m)
  let right_res = cuppen_dac_rec(diag, offdiag, start + m, len - m)

  diag[start + m - 1] = saved_left_end
  diag[start + m] = saved_right_beg

  // Form block-diagonal Q_prev = diag(Q1, Q2), D_prev = [D1; D2], and z_norm = (1/sqrt(2)) * [sgn(beta)*Q1[m-1,:]^T; Q2[0,:]^T]
  let d_prev = Array::make(len, 0.0)
  let z_prev = Array::make(len, 0.0)
  let q_prev = Array::make(len * len, 0.0)
  let inv_sqrt2 = 0.7071067811865475244

  for i = 0; i < m; i = i + 1 {
    d_prev[i] = left_res.evals[i]
    z_prev[i] = sgn_beta * inv_sqrt2 * left_res.q[(m - 1) * m + i]
    for r = 0; r < m; r = r + 1 {
      q_prev[r * len + i] = left_res.q[r * m + i]
    }
  }
  let rn = len - m
  for i = 0; i < rn; i = i + 1 {
    d_prev[m + i] = right_res.evals[i]
    z_prev[m + i] = inv_sqrt2 * right_res.q[0 * rn + i]
    for r = 0; r < rn; r = r + 1 {
      q_prev[(m + r) * len + (m + i)] = right_res.q[r * rn + i]
    }
  }

  let rho_eff = 2.0 * rho
  let prep = prepare_and_deflate(d_prev, z_prev, q_prev, len, rho_eff)
  let k = prep.active_d.length()

  let merged_evals = Array::make(len, 0.0)
  let merged_q = Array::make(len * len, 0.0)
  let mut sec_iters = 0
  let mut sec_roots : Array[Double] = []

  if k > 0 {
    let (lambdas, u_mat, iters) = solve_secular_system(prep.active_d, prep.active_z, rho_eff)
    sec_iters = iters
    sec_roots = lambdas

    // Assemble un-sorted combined eigenpairs:
    // Active columns: Q_active = Q_perm[:, active_cols] * U
    // Deflated columns: unchanged from Q_perm[:, deflated_cols]
    let tmp_evals = Array::make(len, 0.0)
    let tmp_q = Array::make(len * len, 0.0)

    for j = 0; j < k; j = j + 1 {
      tmp_evals[j] = lambdas[j]
      for r = 0; r < len; r = r + 1 {
        let mut sum = 0.0
        for p = 0; p < k; p = p + 1 {
          let col_p = prep.active_cols[p]
          sum = sum + prep.q_perm[r * len + col_p] * u_mat[p * k + j]
        }
        tmp_q[r * len + j] = sum
      }
    }

    for j = 0; j < prep.deflated_count; j = j + 1 {
      let col_d = prep.deflated_cols[j]
      tmp_evals[k + j] = prep.d_sorted[col_d]
      for r = 0; r < len; r = r + 1 {
        tmp_q[r * len + (k + j)] = prep.q_perm[r * len + col_d]
      }
    }

    // Sort all `len` eigenvalues ascending along with columns of tmp_q
    let order = Array::make(len, 0)
    for i = 0; i < len; i = i + 1 {
      order[i] = i
    }
    for i = 1; i < len; i = i + 1 {
      let key_idx = order[i]
      let key_val = tmp_evals[key_idx]
      let mut j = i - 1
      while j >= 0 && tmp_evals[order[j]] > key_val {
        order[j + 1] = order[j]
        j = j - 1
      }
      order[j + 1] = key_idx
    }
    for j = 0; j < len; j = j + 1 {
      let src = order[j]
      merged_evals[j] = tmp_evals[src]
      for r = 0; r < len; r = r + 1 {
        merged_q[r * len + j] = tmp_q[r * len + src]
      }
    }
  } else {
    for j = 0; j < len; j = j + 1 {
      merged_evals[j] = prep.d_sorted[j]
      for r = 0; r < len; r = r + 1 {
        merged_q[r * len + j] = prep.q_perm[r * len + j]
      }
    }
  }

  let tree : MergeTreeNode = {
    size: len,
    split_idx: m,
    rho: rho_eff,
    active_count: k,
    deflated_count: prep.deflated_count,
    secular_iters: sec_iters,
    deflation_mask: prep.mask,
    secular_roots: sec_roots,
    left: Some(left_res.tree),
    right: Some(right_res.tree),
  }
  { evals: merged_evals, q: merged_q, tree }
}

fn solve_cuppen_dac(mat : SymTridiag) -> EigResult {
  let diag_copy = mat.diag.copy()
  cuppen_dac_rec(diag_copy, mat.offdiag, 0, mat.n)
}
