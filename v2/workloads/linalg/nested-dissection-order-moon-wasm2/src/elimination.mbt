// Exact Symbolic Cholesky Elimination Tree & Fill-in Counter (Liu's Algorithm)

/// Compute exact symbolic Cholesky elimination tree, nnz(L), flop work, and etree height
/// for graph g reordered by `iperm` (new_id = iperm[old_id]).
/// Returns multi-value (nnz_L, flop_work, max_col_nnz, etree_height, parent_array)
pub fn symbolic_cholesky_stats(
  g : CsrGraph,
  iperm : Array[Int],
) -> (Int, Int64, Int, Int, Array[Int]) {
  let n = g.n

  // Build upper-triangle neighbor lists in reordered numbering:
  // for each row i, store predecessors j < i adjacent to i in P A P^T
  let lower_preds : Array[Array[Int]] = Array::makei(n, fn(_i) { [] })
  for old_u = 0; old_u < n; old_u = old_u + 1 {
    let u = iperm[old_u]
    for e = g.xadj[old_u]; e < g.xadj[old_u + 1]; e = e + 1 {
      let v = iperm[g.adjncy[e]]
      if v < u {
        lower_preds[u].push(v)
      }
    }
  }

  // 1. Liu's elimination tree algorithm with path compression (`ancestor`)
  let parent = Array::make(n, -1)
  let ancestor = Array::make(n, -1)

  for i = 0; i < n; i = i + 1 {
    let preds = lower_preds[i]
    for k = 0; k < preds.length(); k = k + 1 {
      let mut r = preds[k]
      while r != -1 && r < i {
        let next = ancestor[r]
        ancestor[r] = i
        if next == -1 {
          parent[r] = i
        }
        r = next
      }
    }
  }

  // 2. Exact row-subtree traversal to count exact nnz in every column of Cholesky factor L
  let col_nnz = Array::make(n, 1) // include diagonal entry L[j, j]
  let visited = Array::make(n, -1)

  for i = 0; i < n; i = i + 1 {
    visited[i] = i
    let preds = lower_preds[i]
    for k = 0; k < preds.length(); k = k + 1 {
      let mut j = preds[k]
      while j != -1 && visited[j] != i {
        visited[j] = i
        col_nnz[j] = col_nnz[j] + 1
        j = parent[j]
      }
    }
  }

  let mut total_nnz = 0
  let mut flop_work = 0L
  let mut max_col = 0
  for j = 0; j < n; j = j + 1 {
    let c = col_nnz[j]
    total_nnz = total_nnz + c
    if c > max_col {
      max_col = c
    }
    let c64 = c.to_int64()
    flop_work = flop_work + c64 * c64
  }

  // Compute elimination tree height
  let depth = Array::make(n, 0)
  let mut max_h = 0
  for ii = 0; ii < n; ii = ii + 1 {
    let j = n - 1 - ii
    let p = parent[j]
    if p >= 0 {
      depth[j] = depth[p] + 1
      if depth[j] > max_h {
        max_h = depth[j]
      }
    }
  }

  (total_nnz, flop_work, max_col, max_h, parent)
}
