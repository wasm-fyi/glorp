// MRRR Representation Tree (WasmGC recursive/queued tree of shifted RRR nodes)
// grouping eigenvalues into isolated singletons vs tight clusters.

pub struct RepTask {
  rrr : Rrr
  k_lo : Int // global 0-based eigenvalue index start
  k_hi : Int // global 0-based eigenvalue index end (inclusive)
  rel_eigs : Array[Double] // eigenvalues relative to rrr.base_shift
  depth : Int
}

pub struct Mr3Output {
  eigvals : Array[Double]
  eigvecs : Array[FixedArray[Double]]
  tree_nodes : Int
  max_depth : Int
  cluster_splits : Int
}

/// Two-pass Classical Gram-Schmidt orthonormalization of `v` against `basis[0..cnt-1]`.
fn cgs2_ortho(
  v : FixedArray[Double],
  basis : Array[FixedArray[Double]],
  cnt : Int,
  n : Int,
) -> Unit {
  for _pass = 0; _pass < 2; _pass = _pass + 1 {
    for j = 0; j < cnt; j = j + 1 {
      let bj = basis[j]
      let mut dot = 0.0
      for r = 0; r < n; r = r + 1 {
        dot = dot + bj[r] * v[r]
      }
      for r = 0; r < n; r = r + 1 {
        v[r] = v[r] - dot * bj[r]
      }
    }
  }
  let mut norm2 = 0.0
  for r = 0; r < n; r = r + 1 {
    norm2 = norm2 + v[r] * v[r]
  }
  let inv = 1.0 / norm2.sqrt().max(1.0e-30)
  for r = 0; r < n; r = r + 1 {
    v[r] = v[r] * inv
  }
}

/// Bisection refinement of relative eigenvalues [k_lo .. k_hi] inside a shifted RRR.
fn refine_cluster_eigs(
  rrr : Rrr,
  k_lo : Int,
  k_hi : Int,
  approx_rel : Array[Double],
  t_norm : Double,
) -> Array[Double] {
  let m = k_hi - k_lo + 1
  let out : Array[Double] = Array::make(m, 0.0)
  let pad = t_norm * 1.0e-3 + 1.0e-8
  for idx = 0; idx < m; idx = idx + 1 {
    let target_k = k_lo + idx
    let center = approx_rel[idx]
    let mut lo = center - pad
    let mut hi = center + pad
    // Expand bounds if needed so neg_count brackets target_k
    let mut expand = pad
    while rrr.neg_count(lo) > target_k {
      lo = lo - expand
      expand = expand * 2.0
    }
    expand = pad
    while rrr.neg_count(hi) <= target_k {
      hi = hi + expand
      expand = expand * 2.0
    }
    let tol = 1.0e-14 * (1.0 + center.abs())
    for _step = 0; _step < 52; _step = _step + 1 {
      let mid = 0.5 * (lo + hi)
      if hi - lo <= tol {
        break
      }
      if rrr.neg_count(mid) <= target_k {
        lo = mid
      } else {
        hi = mid
      }
    }
    out[idx] = 0.5 * (lo + hi)
  }
  out
}

/// Runs Dhillon-Parlett MRRR representation tree solver for eigenvalues [k_lo .. k_hi].
pub fn solve_mr3_range(
  t : Tridiag,
  k_lo : Int,
  k_hi : Int,
) -> Mr3Output {
  let n = t.n
  let total_k = k_hi - k_lo + 1
  let eigvals : Array[Double] = Array::make(total_k, 0.0)
  let eigvecs : Array[FixedArray[Double]] = Array::make(
    total_k,
    FixedArray::make(n, 0.0),
  )

  let (gl, gu) = t.gershgorin_bounds()
  let t_norm = t.frobenius_norm().max(1.0)
  let span = (gu - gl).max(1.0)

  // Initial root shift strictly below the spectrum -> SPD root RRR
  let sigma0 = gl - 0.05 * span - 1.0
  let root_rrr = Rrr::from_tridiag(t, sigma0)
  let abs_eigs = t.bisect_range(k_lo, k_hi)
  let rel0 : Array[Double] = Array::make(total_k, 0.0)
  for i = 0; i < total_k; i = i + 1 {
    rel0[i] = abs_eigs[i] - sigma0
  }

  let queue : @deque.Deque[RepTask] = @deque.new()
  queue.push_back({
    rrr: root_rrr,
    k_lo,
    k_hi,
    rel_eigs: rel0,
    depth: 0,
  })

  let mut tree_nodes = 0
  let mut max_depth = 0
  let mut cluster_splits = 0
  let relgap_tol = 1.0e-3

  while !queue.is_empty() {
    let task = queue.pop_front().unwrap()
    tree_nodes = tree_nodes + 1
    if task.depth > max_depth {
      max_depth = task.depth
    }

    let m = task.k_hi - task.k_lo + 1
    if m == 1 {
      let (mu_ref, vec) = task.rrr.refine_isolated(task.rel_eigs[0], -1)
      let out_idx = task.k_lo - k_lo
      eigvals[out_idx] = task.rrr.base_shift + mu_ref
      eigvecs[out_idx] = vec
      continue
    }

    // Partition [0 .. m-1] into isolated eigenvalues vs clusters using relative gap
    let mut i = 0
    while i < m {
      let left_gap = if i > 0 {
        (task.rel_eigs[i] - task.rel_eigs[i - 1]).abs()
      } else {
        1.0e30
      }
      let right_gap = if i + 1 < m {
        (task.rel_eigs[i + 1] - task.rel_eigs[i]).abs()
      } else {
        1.0e30
      }
      let scale_i = task.rel_eigs[i].abs().max(1.0e-12)
      let rel_gap = left_gap.min(right_gap) / scale_i

      if rel_gap >= relgap_tol {
        // Isolated inside current RRR -> compute O(n) eigenvector directly
        let (mu_ref, vec) = task.rrr.refine_isolated(task.rel_eigs[i], -1)
        let out_idx = (task.k_lo + i) - k_lo
        eigvals[out_idx] = task.rrr.base_shift + mu_ref
        eigvecs[out_idx] = vec
        i = i + 1
      } else {
        // Extend cluster end j while consecutive eigenvalues have rel_gap < relgap_tol
        let mut j = i
        while j + 1 < m {
          let g = (task.rel_eigs[j + 1] - task.rel_eigs[j]).abs()
          let sc = task.rel_eigs[j].abs().max(task.rel_eigs[j + 1].abs()).max(1.0e-12)
          if g / sc < relgap_tol {
            j = j + 1
          } else {
            break
          }
        }

        let c_len = j - i + 1
        let c_span = (task.rel_eigs[j] - task.rel_eigs[i]).abs()

        // If cluster is numerically degenerate (like Wilkinson W_{65}^+) or max depth reached,
        // solve invariant subspace using distinct-twist selection + CGS2 orthogonalization
        if c_span <= t_norm * 1.0e-11 || task.depth >= 6 {
          let mus : Array[Double] = Array::make(c_len, 0.0)
          for c = 0; c < c_len; c = c + 1 {
            mus[c] = task.rel_eigs[i + c]
          }
          let cluster_vecs = task.rrr.solve_degenerate_cluster(mus)
          for c = 0; c < c_len; c = c + 1 {
            let out_idx = (task.k_lo + i + c) - k_lo
            eigvals[out_idx] = task.rrr.base_shift + mus[c]
            eigvecs[out_idx] = cluster_vecs[c]
          }
        } else {
          // Shift RRR close to the left edge of the cluster via dstqds
          cluster_splits = cluster_splits + 1
          let delta = task.rel_eigs[i] - 0.1 * c_span - t_norm * 1.0e-12
          let child_rrr = task.rrr.shift_dstqds(delta)
          let approx_child : Array[Double] = Array::make(c_len, 0.0)
          for c = 0; c < c_len; c = c + 1 {
            approx_child[c] = task.rel_eigs[i + c] - delta
          }
          let refined_child = refine_cluster_eigs(
            child_rrr,
            task.k_lo + i,
            task.k_lo + j,
            approx_child,
            t_norm,
          )
          queue.push_back({
            rrr: child_rrr,
            k_lo: task.k_lo + i,
            k_hi: task.k_lo + j,
            rel_eigs: refined_child,
            depth: task.depth + 1,
          })
        }
        i = j + 1
      }
    }
  }

  // Final light CGS2 polish on any nearly-adjacent global eigenvectors across adjacent clusters
  for idx = 1; idx < total_k; idx = idx + 1 {
    let gap = (eigvals[idx] - eigvals[idx - 1]).abs()
    if gap < t_norm * 1.0e-5 {
      // Orthogonalize against close predecessor window
      let window_start = if idx >= 4 { idx - 4 } else { 0 }
      let v = eigvecs[idx]
      for _pass = 0; _pass < 2; _pass = _pass + 1 {
        for prev = window_start; prev < idx; prev = prev + 1 {
          let vp = eigvecs[prev]
          let mut dot = 0.0
          for r = 0; r < n; r = r + 1 {
            dot = dot + vp[r] * v[r]
          }
          if dot.abs() > 1.0e-14 {
            for r = 0; r < n; r = r + 1 {
              v[r] = v[r] - dot * vp[r]
            }
          }
        }
      }
      let mut nrm2 = 0.0
      for r = 0; r < n; r = r + 1 {
        nrm2 = nrm2 + v[r] * v[r]
      }
      let inv = 1.0 / nrm2.sqrt().max(1.0e-30)
      for r = 0; r < n; r = r + 1 {
        v[r] = v[r] * inv
      }
    }
  }

  { eigvals, eigvecs, tree_nodes, max_depth, cluster_splits }
}
