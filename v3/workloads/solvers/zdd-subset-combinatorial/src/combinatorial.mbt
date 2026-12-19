// Combinatorial ZDD Applications:
// 1. N-Queens non-attacking placement families (N=6, N=7)
// 2. Knight's graph non-attacking subsets & degree-constrained edge families (4x4, 5x5)
// 3. s-t Cutset & Independent Set families on 4x4 grid + Petersen graph

pub fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

// Build family of all N-Queens solutions using row-by-row ZDD join & conflict pruning
pub fn solve_n_queens_zdd(mgr : ZddManager, n : Int) -> Int {
  // Variable id for (r, c) is r * n + c + 1 (1-based)
  let mut family = 1 // Base family {∅}
  for r = 0; r < n; r = r + 1 {
    let mut next_family = 0
    for c = 0; c < n; c = c + 1 {
      let var_id = r * n + c + 1
      // Prune existing subsets in `family` that contain a conflicting queen in column c or diagonals
      let mut allowed = family
      for pr = 0; pr < r; pr = pr + 1 {
        let dr = r - pr
        // Same column
        allowed = mgr.offset(allowed, pr * n + c + 1)
        // Left diagonal
        if c - dr >= 0 {
          allowed = mgr.offset(allowed, pr * n + (c - dr) + 1)
        }
        // Right diagonal
        if c + dr < n {
          allowed = mgr.offset(allowed, pr * n + (c + dr) + 1)
        }
      }
      if allowed != 0 {
        let ext = mgr.change(allowed, var_id)
        next_family = mgr.union(next_family, ext)
      }
    }
    family = next_family
  }
  family
}

// Build family of all independent sets on a graph with n_verts and edge list
pub fn independent_sets_zdd(
  mgr : ZddManager,
  n_verts : Int,
  edges : Array[(Int, Int)],
) -> Int {
  // Start with full power set over vertices 1..n_verts
  let mut fam = 1
  for v = n_verts; v >= 1; v = v - 1 {
    fam = mgr.mk(v, fam, fam)
  }
  // Remove any subset containing both endpoints of an edge (u, v)
  for i = 0; i < edges.length(); i = i + 1 {
    let (u, v) = edges[i]
    let has_u = mgr.onset(fam, u)
    let has_both = mgr.onset(has_u, v)
    if has_both != 0 {
      let bad = mgr.change(mgr.change(has_both, u), v)
      fam = mgr.diff(fam, bad)
    }
  }
  fam
}

// Build all s-t cutsets (edge sets disconnecting s from t) on a small graph
pub fn st_cutsets_zdd(
  mgr : ZddManager,
  n_verts : Int,
  s : Int,
  t : Int,
  edges : Array[(Int, Int)],
) -> Int {
  // Enumerate all vertex bipartitions (S, V \ S) with s in S, t not in S
  // Each cutset is the set of edges crossing between S and V \ S.
  let mut cuts = 0
  let total_masks = 1 << n_verts
  for mask = 0; mask < total_masks; mask = mask + 1 {
    if ((mask >> s) & 1) == 1 && ((mask >> t) & 1) == 0 {
      let crossing = Array::new()
      for e = 0; e < edges.length(); e = e + 1 {
        let (u, v) = edges[e]
        let bu = (mask >> u) & 1
        let bv = (mask >> v) & 1
        if bu != bv {
          crossing.push(e + 1)
        }
      }
      let cut = mgr.from_subset(crossing)
      cuts = mgr.union(cuts, cut)
    }
  }
  cuts
}

pub fn knight_edges(rows : Int, cols : Int) -> Array[(Int, Int)] {
  let edges = Array::new()
  let drs = [1, 1, 2, 2]
  let dcs = [-2, 2, -1, 1]
  for r = 0; r < rows; r = r + 1 {
    for c = 0; c < cols; c = c + 1 {
      let u = r * cols + c + 1
      for k = 0; k < 4; k = k + 1 {
        let nr = r + drs[k]
        let nc = c + dcs[k]
        if nr >= 0 && nr < rows && nc >= 0 && nc < cols {
          let v = nr * cols + nc + 1
          if u < v {
            edges.push((u, v))
          } else {
            edges.push((v, u))
          }
        }
      }
    }
  }
  edges
}

pub fn grid_edges_zero_based(rows : Int, cols : Int) -> Array[(Int, Int)] {
  let edges = Array::new()
  for r = 0; r < rows; r = r + 1 {
    for c = 0; c < cols; c = c + 1 {
      let u = r * cols + c
      if c + 1 < cols {
        edges.push((u, u + 1))
      }
      if r + 1 < rows {
        edges.push((u, u + cols))
      }
    }
  }
  edges
}

pub fn petersen_edges_one_based() -> Array[(Int, Int)] {
  let edges = Array::new()
  // Outer 5-cycle: 1..5
  for i = 0; i < 5; i = i + 1 {
    let a = i + 1
    let b = ((i + 1) % 5) + 1
    edges.push(if a < b { (a, b) } else { (b, a) })
  }
  // Spokes: i+1 to i+6
  for i = 0; i < 5; i = i + 1 {
    edges.push((i + 1, i + 6))
  }
  // Inner pentagram: 6..10
  for i = 0; i < 5; i = i + 1 {
    let a = i + 6
    let b = ((i + 2) % 5) + 6
    edges.push(if a < b { (a, b) } else { (b, a) })
  }
  edges
}
