// ============================================================================
// Gilbert-Peierls Symbolic DFS Topological Reachability & Elimination Tree
// Computes exact nonzero pattern of x = L^{-1} b in topological order using
// epoch-stamped visited markers, GC factor columns, and typed visitor hooks.
// ============================================================================

pub struct FactorCol {
  indices : Array[Int]
  values : Array[Double]
}

pub fn FactorCol::new() -> FactorCol {
  { indices: [], values: [] }
}

pub struct ReachWorkspace {
  xi : Array[Int]          // Topological reach stack: active entries in xi[top..n)
  pstack : Array[Int]      // Explicit DFS edge cursor stack (zero recursion overflow)
  visited : Array[Int]     // Epoch-stamped visited markers (avoids O(n) reset)
  mut epoch : Int
  mut total_dfs_nodes : Int
  mut total_dfs_edges : Int
}

pub fn ReachWorkspace::new(n : Int) -> ReachWorkspace {
  {
    xi: Array::make(n, 0),
    pstack: Array::make(n, 0),
    visited: Array::make(n, 0),
    epoch: 0,
    total_dfs_nodes: 0,
    total_dfs_edges: 0,
  }
}

/// Tail-recursive helper that advances a DFS frontier step on the directed graph G(L).
/// Exercises Wasm 3.0 tail-call and multi-value tuple returns `(top, visited_edges)`.
fn dfs_loop(
  head : Int,
  top : Int,
  epoch : Int,
  l_cols : Array[FactorCol],
  pinv : Array[Int],
  xi : Array[Int],
  pstack : Array[Int],
  visited : Array[Int],
  edges_acc : Int,
  on_finish : (Int, Int) -> Unit,
) -> (Int, Int) {
  if head < 0 {
    return (top, edges_acc)
  }
  let j = xi[head]
  let jnew = pinv[j]
  if visited[j] != epoch {
    visited[j] = epoch
    pstack[head] = 0
  }
  let mut edges = edges_acc
  let mut done = true
  if jnew >= 0 {
    let col_idx = l_cols[jnew].indices
    let col_len = col_idx.length()
    let mut p = pstack[head]
    while p < col_len {
      let i = col_idx[p]
      p = p + 1
      edges = edges + 1
      if visited[i] != epoch {
        // Pause current node and descend to unvisited neighbor i
        pstack[head] = p
        xi[head + 1] = i
        done = false
        break
      }
    }
    if done {
      pstack[head] = p
    }
  }
  if done {
    let next_t = top - 1
    xi[next_t] = j
    on_finish(j, next_t)
    dfs_loop(
      head - 1,
      next_t,
      epoch,
      l_cols,
      pinv,
      xi,
      pstack,
      visited,
      edges,
      on_finish,
    )
  } else {
    dfs_loop(
      head + 1,
      top,
      epoch,
      l_cols,
      pinv,
      xi,
      pstack,
      visited,
      edges,
      on_finish,
    )
  }
}

/// Computes the topological reach `Reach_L(A[:, k])` in O(flops) time.
/// Returns `top` such that `ws.xi[top .. n)` contains all rows/columns reachable
/// from the nonzero rows of column `k` of `a`, sorted in topological order of L.
pub fn reach_column(
  a : CscMatrix,
  col_k : Int,
  l_cols : Array[FactorCol],
  pinv : Array[Int],
  ws : ReachWorkspace,
  on_finish : (Int, Int) -> Unit,
) -> Int {
  let n = a.nrows
  ws.epoch = ws.epoch + 1
  let ep = ws.epoch
  let mut top = n
  let p_start = a.col_ptr[col_k]
  let p_end = a.col_ptr[col_k + 1]

  for p = p_start; p < p_end; p = p + 1 {
    let r = a.row_idx[p]
    if ws.visited[r] != ep {
      ws.xi[0] = r
      let (new_top, edge_delta) = dfs_loop(
        0,
        top,
        ep,
        l_cols,
        pinv,
        ws.xi,
        ws.pstack,
        ws.visited,
        0,
        on_finish,
      )
      top = new_top
      ws.total_dfs_edges = ws.total_dfs_edges + edge_delta
    }
  }
  ws.total_dfs_nodes = ws.total_dfs_nodes + (n - top)
  top
}

/// Computes symbolic elimination tree of A^T A (or symmetrized pattern) using
/// union-find path compression, returning `(parent, height, total_col_counts)`.
pub fn symbolic_etree_analysis(a : CscMatrix) -> (Array[Int], Int, Int) {
  let n = a.ncols
  let parent = Array::make(n, -1)
  let ancestor = Array::make(n, -1)
  let prev = Array::make(a.nrows, -1)

  for k = 0; k < n; k = k + 1 {
    for p = a.col_ptr[k]; p < a.col_ptr[k + 1]; p = p + 1 {
      let row = a.row_idx[p]
      let mut i = prev[row]
      while i != -1 && i < k {
        let inext = ancestor[i]
        ancestor[i] = k
        if inext == -1 {
          parent[i] = k
        }
        i = inext
      }
      prev[row] = k
    }
  }

  // Compute heights and approximate column counts along etree paths
  let depth = Array::make(n, 1)
  let mut max_h = 1
  let mut total_paths = 0
  for k = n - 1; k >= 0; k = k - 1 {
    let p = parent[k]
    if p != -1 {
      depth[k] = depth[p] + 1
      if depth[k] > max_h {
        max_h = depth[k]
      }
    }
    total_paths = total_paths + depth[k]
  }
  (parent, max_h, total_paths)
}
