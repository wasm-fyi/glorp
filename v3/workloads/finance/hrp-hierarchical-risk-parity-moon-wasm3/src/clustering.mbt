pub struct LinkageMerge {
  left : Int
  right : Int
  dist : Double
  count : Int
}

pub enum LinkageMethod {
  Single
  Average
}

/// Lopez de Prado correlation distance:
/// 1) D_ij = sqrt(0.5 * (1 - rho_ij))
/// 2) Dtilde_ij = sqrt(sum_k (D_ik - D_jk)^2)
pub fn build_hrp_distance_matrix(corr : FixedArray[Double], n : Int) -> FixedArray[Double] {
  let d_base = FixedArray::make(n * n, 0.0)
  for i = 0; i < n; i = i + 1 {
    for j = i + 1; j < n; j = j + 1 {
      let arg = max_d(0.5 * (1.0 - corr[i * n + j]), 0.0)
      let d = arg.sqrt()
      d_base[i * n + j] = d
      d_base[j * n + i] = d
    }
  }

  let d_tilde = FixedArray::make(n * n, 0.0)
  for i = 0; i < n; i = i + 1 {
    for j = i + 1; j < n; j = j + 1 {
      let mut s2 = 0.0
      for k = 0; k < n; k = k + 1 {
        let diff = d_base[i * n + k] - d_base[j * n + k]
        s2 = s2 + diff * diff
      }
      let dist = s2.sqrt()
      d_tilde[i * n + j] = dist
      d_tilde[j * n + i] = dist
    }
  }
  d_tilde
}

/// Agglomerative hierarchical clustering returning (N - 1) LinkageMerge nodes.
/// Cluster IDs 0..N-1 are leaves; internal nodes are N..(2N - 2).
pub fn hierarchical_cluster(
  dist_mat : FixedArray[Double],
  n : Int,
  linkage : LinkageMethod,
) -> Array[LinkageMerge] {
  let merges : Array[LinkageMerge] = []
  if n <= 1 {
    return merges
  }

  let total_nodes = 2 * n - 1
  let active = FixedArray::make(total_nodes, false)
  let sizes = FixedArray::make(total_nodes, 1)
  // Working distance matrix over active clusters (indexed 0..total_nodes-1)
  let d = FixedArray::make(total_nodes * total_nodes, 1.0e30)

  for i = 0; i < n; i = i + 1 {
    active[i] = true
    sizes[i] = 1
    for j = 0; j < n; j = j + 1 {
      d[i * total_nodes + j] = dist_mat[i * n + j]
    }
  }

  for step = 0; step < n - 1; step = step + 1 {
    let new_id = n + step
    let mut best_i = -1
    let mut best_j = -1
    let mut best_d = 1.0e30

    for i = 0; i < new_id; i = i + 1 {
      if !active[i] {
        continue
      }
      for j = i + 1; j < new_id; j = j + 1 {
        if !active[j] {
          continue
        }
        let cij = d[i * total_nodes + j]
        if cij < best_d {
          best_d = cij
          best_i = i
          best_j = j
        }
      }
    }

    let sz_i = sizes[best_i]
    let sz_j = sizes[best_j]
    let sz_new = sz_i + sz_j

    active[best_i] = false
    active[best_j] = false
    active[new_id] = true
    sizes[new_id] = sz_new

    merges.push({ left: best_i, right: best_j, dist: best_d, count: sz_new })

    // Lance-Williams update for remaining active clusters k
    for k = 0; k < new_id; k = k + 1 {
      if !active[k] {
        continue
      }
      let dik = d[best_i * total_nodes + k]
      let djk = d[best_j * total_nodes + k]
      let d_new = match linkage {
        Single => min_d(dik, djk)
        Average =>
          (sz_i.to_double() * dik + sz_j.to_double() * djk) / sz_new.to_double()
      }
      d[new_id * total_nodes + k] = d_new
      d[k * total_nodes + new_id] = d_new
    }
  }

  merges
}

/// Quasi-diagonalization (seriation): in-order traversal of dendrogram leaves
pub fn get_quasi_diag(merges : Array[LinkageMerge], n : Int) -> Array[Int] {
  if n == 0 {
    return []
  }
  if n == 1 {
    return [0]
  }
  let root = 2 * n - 2
  let stack : Array[Int] = [root]
  let order : Array[Int] = []

  while stack.length() > 0 {
    let node = stack.pop().unwrap()
    if node < n {
      order.push(node)
    } else {
      let m = merges[node - n]
      // Push right first so left pops first (deterministic left-to-right tree order)
      stack.push(m.right)
      stack.push(m.left)
    }
  }
  order
}
