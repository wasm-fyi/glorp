// ============================================================================
// Gilbert-Peierls Left-Looking Sparse LU Factorization with Threshold Pivoting
// Computes P * (A * Q) = L * U on WasmGC factor columns using O(flops) sparse
// triangular solves and configurable typed-function-reference pivot policies.
// ============================================================================

pub struct LuFactors {
  n : Int
  l_cols : Array[FactorCol]   // Strictly lower triangular (unit diagonal implicit), permuted row indices
  u_cols : Array[FactorCol]   // Upper triangular; diagonal U[k, k] is always the LAST entry of u_cols[k]
  p : Array[Int]              // Row permutation: row k of PAQ is original row p[k]
  pinv : Array[Int]           // Inverse row permutation: original row i -> permuted row pinv[i]
  q : Array[Int]              // Column permutation: col k of PAQ is original col q[k]
  nnz_l : Int
  nnz_u : Int
  diag_pivots : Int
  offdiag_pivots : Int
  min_pivot : Double
  max_pivot : Double
  total_dfs_nodes : Int
  total_dfs_edges : Int
  total_flops : Int
}

/// Typed function reference for pivot acceptance:
/// (is_preferred_diag, cand_abs, max_abs) -> accept_candidate
pub fn make_threshold_pivot_policy(tol : Double) -> (Bool, Double, Double) -> Bool {
  fn(is_diag : Bool, cand_abs : Double, max_abs : Double) -> Bool {
    if is_diag {
      cand_abs >= tol * max_abs && cand_abs > 1.0e-15
    } else {
      cand_abs >= max_abs
    }
  }
}

/// Factors column-permuted matrix `aq = A * Q` via Gilbert-Peierls left-looking LU.
/// `q` is passed so threshold partial pivoting prefers the original diagonal row `q[k]`.
pub fn sparse_lu_gilbert_peierls(
  aq : CscMatrix,
  q : Array[Int],
  pivot_policy : (Bool, Double, Double) -> Bool,
) -> LuFactors {
  let n = aq.ncols
  let l_cols : Array[FactorCol] = Array::makei(n, fn(_i) { FactorCol::new() })
  let u_cols : Array[FactorCol] = Array::makei(n, fn(_i) { FactorCol::new() })
  let p = Array::make(n, -1)
  let pinv = Array::make(n, -1)
  let x = Array::make(n, 0.0)
  let ws = ReachWorkspace::new(n)

  let mut nnz_l = 0
  let mut nnz_u = 0
  let mut diag_pivots = 0
  let mut offdiag_pivots = 0
  let mut min_pivot = 1.0e300
  let mut max_pivot = 0.0
  let mut total_flops = 0
  let mut reach_checksum = 0

  // Typed closure passed into DFS reachability to track topological order depth
  let on_visit : (Int, Int) -> Unit = fn(node : Int, pos : Int) -> Unit {
    reach_checksum = reach_checksum ^ (node * 31 + pos)
  }

  for k = 0; k < n; k = k + 1 {
    // 1. Symbolic reach: find topological order of all rows reachable from A[:, k] via L
    let top = reach_column(aq, k, l_cols, pinv, ws, on_visit)

    // 2. Scatter column k of A*Q into dense workspace x
    for ap = aq.col_ptr[k]; ap < aq.col_ptr[k + 1]; ap = ap + 1 {
      x[aq.row_idx[ap]] = aq.values[ap]
    }

    // 3. Left-looking sparse lower triangular solve L * x = A[:, k] in topological order
    for px = top; px < n; px = px + 1 {
      let j = ws.xi[px]
      let jnew = pinv[j]
      if jnew < 0 {
        continue
      }
      let xj = x[j]
      if xj == 0.0 {
        continue
      }
      let l_idx = l_cols[jnew].indices
      let l_val = l_cols[jnew].values
      let len = l_idx.length()
      for lp = 0; lp < len; lp = lp + 1 {
        let row = l_idx[lp]
        x[row] = x[row] - l_val[lp] * xj
      }
      total_flops = total_flops + len * 2
    }

    // 4. Separate upper entries (pinv[i] >= 0) from pivot candidates (pinv[i] < 0)
    let diag_row = q[k]
    let mut ipiv = -1
    let mut max_abs = 0.0
    let mut diag_found = false
    let mut diag_abs = 0.0

    for px = top; px < n; px = px + 1 {
      let i = ws.xi[px]
      let inew = pinv[i]
      let xi_val = x[i]
      if inew >= 0 {
        if abs_f64(xi_val) > 1.0e-18 {
          u_cols[k].indices.push(inew)
          u_cols[k].values.push(xi_val)
          nnz_u = nnz_u + 1
        }
      } else {
        let av = abs_f64(xi_val)
        if av > max_abs {
          max_abs = av
          ipiv = i
        }
        if i == diag_row {
          diag_found = true
          diag_abs = av
        }
      }
    }

    // Apply threshold partial pivoting policy: prefer structural diagonal if acceptable
    if diag_found && pivot_policy(true, diag_abs, max_abs) {
      ipiv = diag_row
      diag_pivots = diag_pivots + 1
    } else if ipiv != -1 {
      if ipiv == diag_row {
        diag_pivots = diag_pivots + 1
      } else {
        offdiag_pivots = offdiag_pivots + 1
      }
    }

    // Singular column fallback: pick first unpivoted row with tiny regularized pivot
    if ipiv == -1 {
      for r = 0; r < n; r = r + 1 {
        if pinv[r] < 0 {
          ipiv = r
          break
        }
      }
      x[ipiv] = 1.0e-12
      offdiag_pivots = offdiag_pivots + 1
    }

    let pivot = x[ipiv]
    let piv_abs = abs_f64(pivot)
    if piv_abs < min_pivot {
      min_pivot = piv_abs
    }
    if piv_abs > max_pivot {
      max_pivot = piv_abs
    }

    // 5. Commit pivot row and store diagonal U[k, k] + scaled subdiagonal column L[:, k]
    pinv[ipiv] = k
    p[k] = ipiv
    u_cols[k].indices.push(k)
    u_cols[k].values.push(pivot)
    nnz_u = nnz_u + 1

    let inv_pivot = 1.0 / pivot
    let lk_idx = l_cols[k].indices
    let lk_val = l_cols[k].values

    for px = top; px < n; px = px + 1 {
      let i = ws.xi[px]
      let val = x[i]
      x[i] = 0.0 // Clear touched workspace entry in O(nnz)
      if i != ipiv && pinv[i] < 0 {
        let scaled = val * inv_pivot
        if abs_f64(scaled) > 1.0e-18 {
          lk_idx.push(i)
          lk_val.push(scaled)
          nnz_l = nnz_l + 1
          total_flops = total_flops + 1
        }
      }
    }
    x[ipiv] = 0.0
  }

  // 6. Remap L row indices from original coordinates to final permuted coordinates pinv[i]
  for k = 0; k < n; k = k + 1 {
    let idx = l_cols[k].indices
    for lp = 0; lp < idx.length(); lp = lp + 1 {
      idx[lp] = pinv[idx[lp]]
    }
  }

  // Fold reach_checksum slightly into total_dfs_nodes? No, keep exact counts.
  let _ = reach_checksum
  {
    n,
    l_cols,
    u_cols,
    p,
    pinv,
    q,
    nnz_l,
    nnz_u,
    diag_pivots,
    offdiag_pivots,
    min_pivot,
    max_pivot,
    total_dfs_nodes: ws.total_dfs_nodes,
    total_dfs_edges: ws.total_dfs_edges,
    total_flops,
  }
}
