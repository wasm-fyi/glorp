// ============================================================================
// Approximate Minimum Degree (AMD) Fill-Reducing Column Ordering
// Implements quotient-graph elimination, element absorption, approximate
// external degree updates, supervariable detection via HashMap, and
// elimination-tree post-ordering using WasmGC collections.
// ============================================================================

priv struct DegreeEntry {
  deg : Int
  node : Int
}

impl Eq for DegreeEntry with equal(self, other) {
  self.deg == other.deg && self.node == other.node
}

/// Min-heap ordering for MoonBit's max-PriorityQueue: smaller degree first,
/// then smaller node index for strict deterministic tie-breaking.
impl Compare for DegreeEntry with compare(self, other) {
  if self.deg != other.deg {
    other.deg.compare(self.deg)
  } else {
    other.node.compare(self.node)
  }
}

pub struct AmdResult {
  perm : Array[Int]
  inv_perm : Array[Int]
  supervars_merged : Int
  elements_absorbed : Int
  max_clique_size : Int
  etree_height : Int
}

/// Computes an Approximate Minimum Degree fill-reducing permutation Q for A
/// from the symmetrized structural graph of (A + A^T).
pub fn compute_amd_ordering(a : CscMatrix) -> AmdResult {
  let n = a.ncols
  let sym_adj = a.symmetrize_pattern()

  // Quotient graph state:
  //   vars[i]: current variable neighbors of supervariable i
  //   elems[i]: current adjacent eliminated elements of supervariable i
  //   clique[e]: variable list of eliminated element e (when is_elem[e] == true)
  let vars : Array[Array[Int]] = Array::makei(n, fn(i) { sym_adj[i].copy() })
  let elems : Array[Array[Int]] = Array::makei(n, fn(_i) { [] })
  let clique : Array[Array[Int]] = Array::makei(n, fn(_i) { [] })

  // Supervariable metadata:
  //   nv[i] > 0 means i is a principal active supervariable of size nv[i]
  //   nv[i] == 0 means i was merged into another supervariable (parent[i] >= 0)
  //   is_elem[i] == true means i has been eliminated and is now an element
  let nv = Array::make(n, 1)
  let is_elem = Array::make(n, false)
  let absorbed = Array::make(n, false)
  let parent = Array::make(n, -1)
  let approx_deg = Array::make(n, 0)
  let dense_threshold = {
    let root = n.to_double().sqrt().to_int()
    let t = root * 3 + 12
    if t < 24 {
      24
    } else {
      t
    }
  }

  let pq : @priority_queue.PriorityQueue[DegreeEntry] = @priority_queue.PriorityQueue([])
  let dense_vars : Array[Int] = []

  // Initialize approximate degrees and isolate dense rows/columns (pushed to end)
  for i = 0; i < n; i = i + 1 {
    let d = vars[i].length()
    if d >= dense_threshold && n > 64 {
      approx_deg[i] = n
      dense_vars.push(i)
    } else {
      approx_deg[i] = d
      pq.push({ deg: d, node: i })
    }
  }

  // Mark dense vertices so they are excluded from active quotient graph until the end
  let is_dense = Array::make(n, false)
  for idx = 0; idx < dense_vars.length(); idx = idx + 1 {
    is_dense[dense_vars[idx]] = true
  }
  if dense_vars.length() > 0 {
    for i = 0; i < n; i = i + 1 {
      if !is_dense[i] {
        let filtered : Array[Int] = []
        for k = 0; k < vars[i].length(); k = k + 1 {
          let nb = vars[i][k]
          if !is_dense[nb] {
            filtered.push(nb)
          }
        }
        vars[i] = filtered
        approx_deg[i] = filtered.length()
        pq.push({ deg: filtered.length(), node: i })
      }
    }
  }

  let mark = Array::make(n, 0)
  let elem_w = Array::make(n, 0)
  let mut epoch = 1
  let mut eliminated_count = dense_vars.length()
  let mut supervars_merged = 0
  let mut elements_absorbed = 0
  let mut max_clique_size = 0

  let elem_order : Array[Int] = []

  while eliminated_count < n {
    // Pop minimum approximate-degree active principal supervariable
    let mut piv = -1
    while piv == -1 {
      match pq.pop() {
        Some(entry) => {
          let u = entry.node
          if !is_elem[u] && !is_dense[u] && nv[u] > 0 && approx_deg[u] == entry.deg {
            piv = u
          }
        }
        None => {
          // Fallback scan if heap exhausted
          for i = 0; i < n; i = i + 1 {
            if !is_elem[i] && !is_dense[i] && nv[i] > 0 {
              piv = i
              break
            }
          }
          break
        }
      }
    }
    if piv == -1 {
      break
    }

    // Eliminate pivot supervariable `piv`: form new element clique L_p
    is_elem[piv] = true
    eliminated_count = eliminated_count + nv[piv]
    elem_order.push(piv)

    epoch = epoch + 1
    let cur_epoch = epoch
    mark[piv] = cur_epoch

    let new_clique : Array[Int] = []
    let mut clique_weight = 0

    // Direct variable neighbors of piv
    let pv = vars[piv]
    for k = 0; k < pv.length(); k = k + 1 {
      let nb = pv[k]
      if !is_elem[nb] && !is_dense[nb] && nv[nb] > 0 && mark[nb] != cur_epoch {
        mark[nb] = cur_epoch
        new_clique.push(nb)
        clique_weight = clique_weight + nv[nb]
      }
    }

    // Absorb all adjacent unabsorbed elements of piv into new element piv
    let pe = elems[piv]
    for k = 0; k < pe.length(); k = k + 1 {
      let e = pe[k]
      if !absorbed[e] {
        absorbed[e] = true
        parent[e] = piv
        elements_absorbed = elements_absorbed + 1
        let ec = clique[e]
        for j = 0; j < ec.length(); j = j + 1 {
          let nb = ec[j]
          if !is_elem[nb] && !is_dense[nb] && nv[nb] > 0 && mark[nb] != cur_epoch {
            mark[nb] = cur_epoch
            new_clique.push(nb)
            clique_weight = clique_weight + nv[nb]
          }
        }
        clique[e] = []
      }
    }

    vars[piv] = []
    elems[piv] = []
    clique[piv] = new_clique
    if clique_weight > max_clique_size {
      max_clique_size = clique_weight
    }

    // Compute exact external overlap |L_e \ L_p| for every adjacent element e of each i in L_p
    // using Tim Davis's two-pass w[e] accumulation!
    let touched_elems : Array[Int] = []
    epoch = epoch + 1
    let elem_touch_epoch = epoch

    for idx = 0; idx < new_clique.length(); idx = idx + 1 {
      let u = new_clique[idx]
      let ue = elems[u]
      let mut write_pos = 0
      for k = 0; k < ue.length(); k = k + 1 {
        let e = ue[k]
        if !absorbed[e] {
          ue[write_pos] = e
          write_pos = write_pos + 1
          if mark[e] != elem_touch_epoch {
            mark[e] = elem_touch_epoch
            // Initial weight = total weight of element e
            let mut ew = 0
            let ec = clique[e]
            for j = 0; j < ec.length(); j = j + 1 {
              let v = ec[j]
              if !is_elem[v] && nv[v] > 0 {
                ew = ew + nv[v]
              }
            }
            elem_w[e] = ew - nv[u]
            touched_elems.push(e)
          } else {
            elem_w[e] = elem_w[e] - nv[u]
          }
        }
      }
      ue.truncate(write_pos)
    }

    // Update each neighbor u in new_clique: prune vars[u] in L_p, attach element piv,
    // compute AMD approximate external degree, and group by structural hash for mass elimination
    let remaining = n - eliminated_count
    let hash_buckets : @hashmap.HashMap[Int, Array[Int]] = @hashmap.HashMap([], capacity=64)

    for idx = 0; idx < new_clique.length(); idx = idx + 1 {
      let u = new_clique[idx]

      // Filter vars[u]: remove eliminated, absorbed, or members of L_p (which are now represented by element piv)
      let uv = vars[u]
      let mut w_pos = 0
      let mut direct_var_weight = 0
      let mut sig_hash = piv * 1315423911
      for k = 0; k < uv.length(); k = k + 1 {
        let nb = uv[k]
        if !is_elem[nb] && !is_dense[nb] && nv[nb] > 0 && mark[nb] != cur_epoch {
          uv[w_pos] = nb
          w_pos = w_pos + 1
          direct_var_weight = direct_var_weight + nv[nb]
          sig_hash = sig_hash ^ (nb * 1640531527)
        }
      }
      uv.truncate(w_pos)

      // Compute AMD external degree bound: d_bar(u)
      let mut ext_elem_sum = 0
      let ue = elems[u]
      for k = 0; k < ue.length(); k = k + 1 {
        let e = ue[k]
        if elem_w[e] > 0 {
          ext_elem_sum = ext_elem_sum + elem_w[e]
        }
        sig_hash = sig_hash ^ (e * 40503)
      }
      ue.push(piv)

      let mut d_est = direct_var_weight + (clique_weight - nv[u]) + ext_elem_sum
      let prev_bound = approx_deg[u] + (clique_weight - nv[u])
      if prev_bound < d_est {
        d_est = prev_bound
      }
      let max_possible = remaining - nv[u]
      if d_est > max_possible {
        d_est = max_possible
      }
      if d_est < 0 {
        d_est = 0
      }

      approx_deg[u] = d_est

      let key = sig_hash & 0x7fffffff
      match hash_buckets.get(key) {
        Some(bucket) => bucket.push(u)
        None => hash_buckets.set(key, [u])
      }
    }

    // Supervariable detection (indistinguishable variables sharing identical var+elem adjacency)
    for idx = 0; idx < new_clique.length(); idx = idx + 1 {
      let u = new_clique[idx]
      if nv[u] == 0 {
        continue
      }
      // Compute same key
      let mut sig_hash = piv * 1315423911
      let uv = vars[u]
      for k = 0; k < uv.length(); k = k + 1 {
        sig_hash = sig_hash ^ (uv[k] * 1640531527)
      }
      let ue = elems[u]
      for k = 0; k < ue.length() - 1; k = k + 1 {
        sig_hash = sig_hash ^ (ue[k] * 40503)
      }
      let key = sig_hash & 0x7fffffff
      match hash_buckets.get(key) {
        Some(bucket) =>
          if bucket.length() > 1 {
            // Mark u's exact adjacency set
            epoch = epoch + 1
            let cmp_ep = epoch
            for k = 0; k < uv.length(); k = k + 1 {
              mark[uv[k]] = cmp_ep
            }
            for k = 0; k < ue.length(); k = k + 1 {
              mark[ue[k]] = cmp_ep
            }
            for b = 0; b < bucket.length(); b = b + 1 {
              let v = bucket[b]
              if v <= u || nv[v] == 0 {
                continue
              }
              if vars[v].length() == uv.length() && elems[v].length() == ue.length() {
                let mut same = true
                for k = 0; k < vars[v].length(); k = k + 1 {
                  if mark[vars[v][k]] != cmp_ep {
                    same = false
                    break
                  }
                }
                if same {
                  for k = 0; k < elems[v].length(); k = k + 1 {
                    if mark[elems[v][k]] != cmp_ep {
                      same = false
                      break
                    }
                  }
                }
                if same {
                  // Merge supervariable v into principal u
                  nv[u] = nv[u] + nv[v]
                  nv[v] = 0
                  parent[v] = u
                  vars[v] = []
                  elems[v] = []
                  supervars_merged = supervars_merged + 1
                  approx_deg[u] = if approx_deg[u] > 1 {
                    approx_deg[u] - 1
                  } else {
                    0
                  }
                }
              }
            }
          }
        None => ()
      }
    }

    // Re-push surviving principal variables in new_clique onto degree heap
    for idx = 0; idx < new_clique.length(); idx = idx + 1 {
      let u = new_clique[idx]
      if nv[u] > 0 {
        pq.push({ deg: approx_deg[u], node: u })
      }
    }
  }

  // Post-order the assembly tree (using children lists + iterative DFS)
  let children : Array[Array[Int]] = Array::makei(n, fn(_i) { [] })
  let roots : Array[Int] = []
  for i = 0; i < n; i = i + 1 {
    if is_dense[i] {
      continue
    }
    if parent[i] == -1 {
      roots.push(i)
    } else {
      children[parent[i]].push(i)
    }
  }

  // Compute elimination tree height and post-order permutation
  let perm : Array[Int] = []
  let depth_arr = Array::make(n, 0)
  let mut max_height = 0
  let stack_node : Array[Int] = []
  let stack_state : Array[Int] = []

  for r_idx = 0; r_idx < roots.length(); r_idx = r_idx + 1 {
    let root = roots[r_idx]
    stack_node.push(root)
    stack_state.push(0)
    depth_arr[root] = 1
    while stack_node.length() > 0 {
      let u = stack_node.pop().unwrap()
      let st = stack_state.pop().unwrap()
      if st == 0 {
        if depth_arr[u] > max_height {
          max_height = depth_arr[u]
        }
        stack_node.push(u)
        stack_state.push(1)
        let ch = children[u]
        for k = ch.length() - 1; k >= 0; k = k - 1 {
          let c = ch[k]
          depth_arr[c] = depth_arr[u] + 1
          stack_node.push(c)
          stack_state.push(0)
        }
      } else {
        perm.push(u)
      }
    }
  }

  // Append dense columns at the very end to avoid catastrophic early fill-in
  for idx = 0; idx < dense_vars.length(); idx = idx + 1 {
    perm.push(dense_vars[idx])
  }

  // Build inverse permutation
  let inv_perm = Array::make(n, 0)
  for k = 0; k < n; k = k + 1 {
    inv_perm[perm[k]] = k
  }

  {
    perm,
    inv_perm,
    supervars_merged,
    elements_absorbed,
    max_clique_size,
    etree_height: max_height,
  }
}
